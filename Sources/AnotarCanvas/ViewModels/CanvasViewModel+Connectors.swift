//
//  CanvasViewModel+Connectors.swift
//  AnotarCanvas
//
//  Lines whose ends stick to other objects: finding a target under the pointer,
//  and keeping bound ends on their targets whenever objects change.
//

import SwiftUI

/// A place a line end can attach to.
public struct ConnectorTarget: Equatable {
    public var binding: ConnectorBinding
    /// Canvas point of the anchor
    public var point: CGPoint
    /// Target's unrotated frame and rotation, for the hover outline
    public var frame: CGRect
    public var rotation: CGFloat
}

/// Hover feedback while attaching: the target outline and the anchor dot.
public struct ConnectorHighlight: Equatable {
    public var frame: CGRect
    public var rotation: CGFloat
    public var anchor: CGPoint
}

public enum ConnectorConstants {
    /// Screen distance from a target's edge that still counts as "on the edge"
    public static let edgeThreshold: CGFloat = 14
    /// Screen distance within which an anchor snaps to a side's midpoint
    public static let midpointSnap: CGFloat = 10
}

extension CanvasViewModel {

    // MARK: - Finding Targets

    /// Whether an object can have line ends attached, and whether only near its edge.
    /// Images bind only at the edge, so an arrow pointing into a screenshot stays put.
    private func connectability(of obj: AnyCanvasObject) -> (connectable: Bool, edgeOnly: Bool) {
        if obj.asType(ShapeObject.self) != nil
            || obj.asType(TextObject.self) != nil
            || obj.asType(StepNumberObject.self) != nil {
            return (true, false)
        }
        if obj.asType(ImageObject.self) != nil { return (true, true) }
        return (false, false)
    }

    /// The topmost object a line end at `point` would attach to.
    /// - Parameters:
    ///   - excluding: objects to skip (the line itself).
    ///   - toward: the line's other end. A point deep inside a shape attaches to the
    ///     middle of the side facing it.
    public func connectorTarget(at point: CGPoint, excluding: Set<UUID> = [], toward: CGPoint? = nil) -> ConnectorTarget? {
        let scale = max(viewport.scale, 0.01)
        let threshold = ConnectorConstants.edgeThreshold / scale
        let snap = ConnectorConstants.midpointSnap / scale

        for obj in objects.reversed() where !excluding.contains(obj.id) {
            let (connectable, edgeOnly) = connectability(of: obj)
            guard connectable else { continue }
            let frame = CGRect(origin: obj.position, size: obj.size)
            guard frame.width > 1, frame.height > 1 else { continue }
            let center = CGPoint(x: frame.midX, y: frame.midY)
            let local = obj.rotation == 0 ? point : ConnectorGeometry.rotate(point, around: center, by: -obj.rotation)
            guard frame.insetBy(dx: -threshold, dy: -threshold).contains(local) else { continue }

            let inside = frame.contains(local)
            let edgeDistance = inside
                ? min(local.x - frame.minX, frame.maxX - local.x, local.y - frame.minY, frame.maxY - local.y)
                : 0   // within the threshold band outside the frame
            let nearEdge = !inside || edgeDistance <= threshold
            if edgeOnly && !nearEdge { continue }

            var anchorPoint: CGPoint
            if nearEdge {
                anchorPoint = Self.projectOntoEdge(local, frame: frame)
                for mid in Self.sideMidpoints(frame) where hypot(mid.x - anchorPoint.x, mid.y - anchorPoint.y) <= snap {
                    anchorPoint = mid
                }
            } else {
                anchorPoint = Self.facingSideMidpoint(frame: frame, toward: toward, rotation: obj.rotation, fallback: local)
            }

            let anchor = CGPoint(x: (anchorPoint.x - frame.minX) / frame.width,
                                 y: (anchorPoint.y - frame.minY) / frame.height)
            let binding = ConnectorBinding(objectId: obj.id, anchor: anchor)
            return ConnectorTarget(
                binding: binding,
                point: binding.resolve(in: frame, rotation: obj.rotation),
                frame: frame,
                rotation: obj.rotation
            )
        }
        return nil
    }

    static func sideMidpoints(_ r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.midY),
         CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)]
    }

    /// Closest point on the rectangle's outline
    static func projectOntoEdge(_ p: CGPoint, frame r: CGRect) -> CGPoint {
        let clamped = CGPoint(x: min(max(p.x, r.minX), r.maxX), y: min(max(p.y, r.minY), r.maxY))
        guard r.contains(p) else { return clamped }
        let options: [(CGFloat, CGPoint)] = [
            (p.x - r.minX, CGPoint(x: r.minX, y: p.y)),
            (r.maxX - p.x, CGPoint(x: r.maxX, y: p.y)),
            (p.y - r.minY, CGPoint(x: p.x, y: r.minY)),
            (r.maxY - p.y, CGPoint(x: p.x, y: r.maxY))
        ]
        return options.min { $0.0 < $1.0 }!.1
    }

    /// Middle of the side that faces `toward` (or is nearest `fallback` without one)
    static func facingSideMidpoint(frame r: CGRect, toward: CGPoint?, rotation: CGFloat, fallback: CGPoint) -> CGPoint {
        let center = CGPoint(x: r.midX, y: r.midY)
        guard let toward else { return projectOntoEdge(fallback, frame: r).nearest(in: sideMidpoints(r)) }
        let t = rotation == 0 ? toward : ConnectorGeometry.rotate(toward, around: center, by: -rotation)
        // Compare in the frame's proportions so wide shapes don't always pick left/right
        let dx = (t.x - center.x) / max(r.width, 1)
        let dy = (t.y - center.y) / max(r.height, 1)
        if abs(dx) >= abs(dy) {
            return CGPoint(x: dx >= 0 ? r.maxX : r.minX, y: r.midY)
        }
        return CGPoint(x: r.midX, y: dy >= 0 ? r.maxY : r.minY)
    }

    // MARK: - Hover Feedback

    public func setConnectorHighlight(_ target: ConnectorTarget?) {
        let highlight = target.map { ConnectorHighlight(frame: $0.frame, rotation: $0.rotation, anchor: $0.point) }
        if connectorHighlight != highlight { connectorHighlight = highlight }
    }

    // MARK: - Creating Connected Lines

    /// Attach a new line's ends to whatever is under them, unless ⌘ is held.
    /// Returns the line with snapped points, bindings and directions set, plus the
    /// target under the end point for hover feedback.
    public func connect(_ line: LineObject, allowBinding: Bool) -> (LineObject, endTarget: ConnectorTarget?) {
        guard allowBinding else { return (line, nil) }
        var line = line
        let startTarget = connectorTarget(at: line.startPoint, toward: line.endPoint)
        var excluding: Set<UUID> = []
        if let startTarget { excluding.insert(startTarget.binding.objectId) }
        let endTarget = connectorTarget(at: line.endPoint, excluding: excluding, toward: startTarget?.point ?? line.startPoint)

        if let t = startTarget {
            line.startBinding = t.binding
            line.startPoint = t.point
            line.startDirection = t.binding.direction(rotation: t.rotation)
        }
        if let t = endTarget {
            line.endBinding = t.binding
            line.endPoint = t.point
            line.endDirection = t.binding.direction(rotation: t.rotation)
        }
        return (line, endTarget)
    }

    // MARK: - Keeping Bound Ends on Their Targets

    /// Change several objects as one step. Bound ends are re-applied once at the end,
    /// so moving a line together with its target (in any order) keeps it attached.
    public func batchObjectChanges(_ body: () -> Void) {
        if connectorBatchDepth == 0 { connectorBatchStart = objects }
        connectorBatchDepth += 1
        body()
        connectorBatchDepth -= 1
        if connectorBatchDepth == 0, let start = connectorBatchStart {
            connectorBatchStart = nil
            reapplyConnectorBindings(previous: start)
        }
    }

    /// Called after every change to `objects`. Moves bound line ends onto their targets,
    /// and detaches an end the user moved away while its target stayed put.
    func reapplyConnectorBindings(previous: [AnyCanvasObject]) {
        guard !isReapplyingConnectorBindings, connectorBatchDepth == 0 else { return }

        // Cheap exit for canvases without bound lines
        let boundLineIndices = objects.indices.filter { objects[$0].asType(LineObject.self)?.isBound == true }
        guard !boundLineIndices.isEmpty else { return }

        var currentById: [UUID: AnyCanvasObject] = [:]
        for obj in objects { currentById[obj.id] = obj }
        var previousById: [UUID: AnyCanvasObject] = [:]
        for obj in previous { previousById[obj.id] = obj }

        var updated = objects
        var changed = false

        for index in boundLineIndices {
            guard let original = objects[index].asType(LineObject.self) else { continue }
            let old = previousById[original.id]?.asType(LineObject.self)
            var line = original

            func apply(_ binding: ConnectorBinding?, oldBinding: ConnectorBinding?, point: CGPoint, oldPoint: CGPoint?)
                -> (binding: ConnectorBinding?, point: CGPoint, direction: CGVector?)? {
                guard let binding else { return nil }
                // Target gone (deleted, or not loaded yet): keep the end where it is,
                // and keep the binding so undoing the delete reattaches it
                guard let target = currentById[binding.objectId], target.asType(LineObject.self) == nil else { return nil }
                let frame = CGRect(origin: target.position, size: target.size)
                let targetMoved: Bool = {
                    guard let before = previousById[binding.objectId] else { return true }
                    return before.position != target.position || before.size != target.size || before.rotation != target.rotation
                }()
                let endMoved = oldPoint.map { $0 != point } ?? false
                if oldBinding == binding && endMoved && !targetMoved {
                    // The user dragged this end (or the whole line) off its target
                    return (nil, point, nil)
                }
                return (binding, binding.resolve(in: frame, rotation: target.rotation), binding.direction(rotation: target.rotation))
            }

            if let r = apply(line.startBinding, oldBinding: old?.startBinding, point: line.startPoint, oldPoint: old?.startPoint) {
                line.startBinding = r.binding
                line.startPoint = r.point
                line.startDirection = r.direction
            }
            if let r = apply(line.endBinding, oldBinding: old?.endBinding, point: line.endPoint, oldPoint: old?.endPoint) {
                line.endBinding = r.binding
                line.endPoint = r.point
                line.endDirection = r.direction
            }

            if line.startPoint != original.startPoint || line.endPoint != original.endPoint
                || line.startBinding != original.startBinding || line.endBinding != original.endBinding
                || line.startDirection != original.startDirection || line.endDirection != original.endDirection {
                updated[index] = AnyCanvasObject(line)
                changed = true
            }
        }

        guard changed else { return }
        isReapplyingConnectorBindings = true
        _writeReappliedConnectors(updated)
        isReapplyingConnectorBindings = false
    }
}

private extension CGPoint {
    func nearest(in points: [CGPoint]) -> CGPoint {
        points.min { hypot($0.x - x, $0.y - y) < hypot($1.x - x, $1.y - y) } ?? self
    }
}
