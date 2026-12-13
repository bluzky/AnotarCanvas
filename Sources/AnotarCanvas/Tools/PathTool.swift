//
//  PathTool.swift
//  AnotarCanvas
//
//  Draws a PathObject point by point:
//  - click: add a corner point
//  - click and drag: add a curved point (the drag pulls out its handles)
//  - click the first point: close the path
//  - double-click / Return / Esc: finish as an open path (Esc with one point cancels)
//  - Backspace: remove the last point
//  - Shift: snap the next segment to 45° steps
//

import SwiftUI

public extension DrawingTool {
    static let path = DrawingTool(id: "path")
}

/// A class (not a struct) because it keeps the in-progress path between
/// gestures; the registry holds a single instance.
@MainActor
public final class PathTool: CanvasTool {
    public let toolType: DrawingTool = .path
    public let name: String = "Path"
    public let category: ToolCategory = .drawing
    public let cursor: NSCursor = .crosshair

    public var capabilities: Set<ToolCapability> {
        [.stroke, .fill]
    }

    // MARK: - Session state

    /// Points placed so far
    private var nodes: [PathNode] = []
    /// Point being placed by a drag, with its handles (not yet committed)
    private var draggingNode: PathNode?
    /// Whether the current drag started on the first point (closing with a curve)
    private var dragClosesPath = false
    /// Pointer position, for the segment that follows the cursor
    private var pointer: CGPoint?

    public init() {}

    // MARK: - Manifest

    public static let manifest = ToolManifest(
        tool: PathTool(),
        discriminator: "path",
        interactiveView: { obj, isSelected, vm in
            AnyView(PathObjectView(object: obj, isSelected: isSelected, viewModel: vm))
        },
        exportView: { obj in
            AnyView(ExportPathObjectView(object: obj))
        }
    )

    // MARK: - Clicks

    public func handleClick(at point: CGPoint, viewModel: CanvasViewModel, shiftHeld: Bool) {
        // A short drag ends as a click: drop the pending curved point
        draggingNode = nil
        dragClosesPath = false

        if canClose(at: point, viewModel: viewModel) {
            finish(closed: true, viewModel: viewModel)
            return
        }
        nodes.append(PathNode(point: snapped(point, shiftHeld: shiftHeld)))
        refresh(viewModel)
    }

    public func handleDoubleClick(at point: CGPoint, viewModel: CanvasViewModel, shiftHeld: Bool) {
        // The first click of the double-click already placed the last point
        draggingNode = nil
        if canClose(at: point, viewModel: viewModel) {
            finish(closed: true, viewModel: viewModel)
        } else {
            finish(closed: false, viewModel: viewModel)
        }
    }

    // MARK: - Drags (curved points)

    public func handleDragChanged(start: CGPoint, current: CGPoint, viewModel: CanvasViewModel) {
        if draggingNode == nil {
            dragClosesPath = canClose(at: start, viewModel: viewModel)
        }
        let anchor = dragClosesPath ? nodes[0].point : snapped(start, shiftHeld: NSEvent.modifierFlags.contains(.shift))
        draggingNode = Self.curvedNode(at: anchor, dragTo: current)
        pointer = current
        refresh(viewModel)
    }

    public func handleDragEnded(start: CGPoint, end: CGPoint, viewModel: CanvasViewModel, shiftHeld: Bool) {
        guard let node = draggingNode else { return }
        draggingNode = nil
        if dragClosesPath {
            // Dragging out of the first point closes the path with a curve there
            dragClosesPath = false
            nodes[0].controlIn = node.controlIn
            nodes[0].controlOut = node.controlOut
            finish(closed: true, viewModel: viewModel)
            return
        }
        nodes.append(node)
        refresh(viewModel)
    }

    /// Symmetric handles: the drag direction leaves the point, the mirror arrives.
    private static func curvedNode(at anchor: CGPoint, dragTo handle: CGPoint) -> PathNode {
        let mirror = CGPoint(x: 2 * anchor.x - handle.x, y: 2 * anchor.y - handle.y)
        return PathNode(point: anchor, controlIn: mirror, controlOut: handle)
    }

    // MARK: - Pointer

    public func handlePointerMoved(to point: CGPoint, viewModel: CanvasViewModel) {
        guard !nodes.isEmpty else { return }
        pointer = snapped(point, shiftHeld: NSEvent.modifierFlags.contains(.shift))
        refresh(viewModel)
    }

    // MARK: - Session

    public func isInProgress(viewModel: CanvasViewModel) -> Bool {
        !nodes.isEmpty || draggingNode != nil
    }

    public func handleKey(_ key: CanvasToolKey, viewModel: CanvasViewModel) -> Bool {
        guard isInProgress(viewModel: viewModel) else { return false }
        switch key {
        case .returnKey:
            finish(closed: false, viewModel: viewModel)
        case .escape:
            if nodes.count >= 2 {
                finish(closed: false, viewModel: viewModel)
            } else {
                reset(viewModel)
            }
        case .deleteBackward:
            nodes.removeLast()
            if nodes.isEmpty { reset(viewModel) } else { refresh(viewModel) }
        }
        return true
    }

    public func finishInProgress(viewModel: CanvasViewModel) {
        finish(closed: false, viewModel: viewModel)
    }

    /// Add the path to the canvas (needs at least 2 points) and start over.
    private func finish(closed: Bool, viewModel: CanvasViewModel) {
        let points = nodes
        reset(viewModel)
        guard points.count >= 2 else { return }

        let attrs = viewModel.currentToolAttributes
        let custom = attrs[ObjectAttributes.customAttributes] as? [String: Any] ?? [:]
        let head = { (key: String) in (custom[key] as? String).flatMap(ArrowHead.init(rawValue:)) ?? .none }
        let path = PathObject(
            nodes: points,
            isClosed: closed && points.count >= 2,
            strokeColor: attrs[ObjectAttributes.strokeColor] as? Color ?? .black,
            strokeWidth: attrs[ObjectAttributes.strokeWidth] as? CGFloat ?? 2,
            strokeStyle: attrs[ObjectAttributes.strokeStyle] as? StrokeStyleType ?? .solid,
            fillColor: attrs[ObjectAttributes.fillColor] as? Color ?? .white,
            fillOpacity: attrs[ObjectAttributes.fillOpacity] as? CGFloat ?? 0,
            startArrowHead: head("startArrowHead"),
            endArrowHead: head("endArrowHead")
        )
        viewModel.addObject(path)
    }

    private func reset(_ viewModel: CanvasViewModel) {
        nodes = []
        draggingNode = nil
        dragClosesPath = false
        pointer = nil
        refresh(viewModel)
    }

    /// The tool's state isn't published, so tell the canvas to redraw the preview.
    private func refresh(_ viewModel: CanvasViewModel) {
        viewModel.objectWillChange.send()
    }

    // MARK: - Geometry helpers

    /// Close when clicking near the first point of a path with 3+ points
    /// (or 2+ when one of them is curved).
    private func canClose(at point: CGPoint, viewModel: CanvasViewModel) -> Bool {
        guard let first = nodes.first else { return false }
        let hasCurve = nodes.contains { $0.controlIn != nil || $0.controlOut != nil }
        guard nodes.count >= 3 || (nodes.count >= 2 && hasCurve) else { return false }
        return hypot(point.x - first.point.x, point.y - first.point.y) <= closeRadius(viewModel)
    }

    /// 10 screen points, whatever the zoom
    private func closeRadius(_ viewModel: CanvasViewModel) -> CGFloat {
        10 / max(viewModel.viewport.scale, 0.01)
    }

    /// With Shift, snap the segment from the last point to 45° steps.
    private func snapped(_ point: CGPoint, shiftHeld: Bool) -> CGPoint {
        guard shiftHeld, let last = nodes.last?.point else { return point }
        let dx = point.x - last.x
        let dy = point.y - last.y
        let length = hypot(dx, dy)
        let step = CGFloat.pi / 4
        let angle = (atan2(dy, dx) / step).rounded() * step
        return CGPoint(x: last.x + cos(angle) * length, y: last.y + sin(angle) * length)
    }

    // MARK: - Preview

    public func renderInProgressPreview(viewModel: CanvasViewModel) -> AnyView {
        let attrs = viewModel.currentToolAttributes
        let strokeColor = attrs[ObjectAttributes.strokeColor] as? Color ?? .black
        let strokeWidth = attrs[ObjectAttributes.strokeWidth] as? CGFloat ?? 2
        let strokeStyle = attrs[ObjectAttributes.strokeStyle] as? StrokeStyleType ?? .solid
        let scale = max(viewModel.viewport.scale, 0.01)

        var placed = nodes
        if let draggingNode, !dragClosesPath { placed.append(draggingNode) }
        let path = PathObject.buildPath(nodes: placed, closed: false)

        // Segment following the pointer, curved if the last point has a handle
        var rubberBand = Path()
        if let last = placed.last, let pointer, draggingNode == nil {
            rubberBand.move(to: last.point)
            if let out = last.controlOut {
                rubberBand.addCurve(to: pointer, control1: out, control2: pointer)
            } else {
                rubberBand.addLine(to: pointer)
            }
        }

        let closeTarget = pointer.map { canClose(at: $0, viewModel: viewModel) } ?? false
        let dotRadius = 3.5 / scale
        let handleNode = draggingNode

        return AnyView(
            ZStack {
                path.stroke(strokeColor, style: strokeStyle.swiftUIStrokeStyle(lineWidth: strokeWidth))
                rubberBand.stroke(
                    strokeColor.opacity(0.5),
                    style: StrokeStyle(lineWidth: max(strokeWidth, 1), lineCap: .round, dash: [6 / scale, 4 / scale])
                )

                // Placed points
                ForEach(Array(placed.enumerated()), id: \.offset) { index, node in
                    Circle()
                        .fill(Color.white)
                        .overlay(Circle().stroke(Color.accentColor, lineWidth: 1.5 / scale))
                        .frame(width: dotRadius * 2, height: dotRadius * 2)
                        .position(node.point)
                }

                // First point grows when the next click would close the path
                if closeTarget, let first = nodes.first {
                    Circle()
                        .stroke(Color.accentColor, lineWidth: 2 / scale)
                        .frame(width: 18 / scale, height: 18 / scale)
                        .position(first.point)
                }

                // Handles of the point being dragged out
                if let node = handleNode, let handleIn = node.controlIn, let handleOut = node.controlOut {
                    Path { p in
                        p.move(to: handleIn)
                        p.addLine(to: handleOut)
                    }
                    .stroke(Color.accentColor.opacity(0.7), lineWidth: 1 / scale)
                    ForEach(0..<2, id: \.self) { index in
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 6 / scale, height: 6 / scale)
                            .position(index == 0 ? handleIn : handleOut)
                    }
                }
            }
            .allowsHitTesting(false)
        )
    }
}
