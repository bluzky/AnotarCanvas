//
//  PathObject.swift
//  AnotarCanvas
//
//  A path drawn point by point with the Path tool: straight segments between
//  corner nodes, curves where a node has control handles. Open paths are
//  stroked; closed paths can also be filled.
//

import SwiftUI

/// One point of a path, in canvas coordinates. `controlIn` / `controlOut` are
/// the Bézier handles for the segments arriving at and leaving this point;
/// nil means a sharp corner on that side.
public struct PathNode: Codable, Hashable, Sendable {
    public var point: CGPoint
    public var controlIn: CGPoint?
    public var controlOut: CGPoint?

    public init(point: CGPoint, controlIn: CGPoint? = nil, controlOut: CGPoint? = nil) {
        self.point = point
        self.controlIn = controlIn
        self.controlOut = controlOut
    }

    /// The node moved by an offset, handles included.
    func offsetBy(dx: CGFloat, dy: CGFloat) -> PathNode {
        func move(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }
        return PathNode(point: move(point), controlIn: controlIn.map(move), controlOut: controlOut.map(move))
    }

    /// The node with every point passed through `transform`, handles included.
    func mapped(_ transform: (CGPoint) -> CGPoint) -> PathNode {
        PathNode(point: transform(point), controlIn: controlIn.map(transform), controlOut: controlOut.map(transform))
    }
}

@MainActor
public struct PathObject: CanvasObject, StrokableObject, FillableObject, CopyableCanvasObject, @preconcurrency Codable {

    // MARK: - CanvasObject Properties

    public let id: UUID
    public var rotation: CGFloat = 0
    public var isLocked: Bool = false
    public var zIndex: Int = 0

    // MARK: - Geometry

    /// Nodes in drawing order, in canvas coordinates.
    public var nodes: [PathNode]

    /// Closed paths join the last node back to the first and can be filled.
    public var isClosed: Bool

    // MARK: - Stroke / Fill

    public var strokeColor: Color = .black
    public var strokeWidth: CGFloat = 2
    public var strokeStyle: StrokeStyleType = .solid
    public var fillColor: Color = .white
    public var fillOpacity: CGFloat = 0

    // MARK: - Init

    public init(
        id: UUID = UUID(),
        nodes: [PathNode],
        isClosed: Bool = false,
        strokeColor: Color = .black,
        strokeWidth: CGFloat = 2,
        strokeStyle: StrokeStyleType = .solid,
        fillColor: Color = .white,
        fillOpacity: CGFloat = 0,
        rotation: CGFloat = 0,
        isLocked: Bool = false,
        zIndex: Int = 0
    ) {
        self.id = id
        self.nodes = nodes
        self.isClosed = isClosed
        self.strokeColor = strokeColor
        self.strokeWidth = strokeWidth
        self.strokeStyle = strokeStyle
        self.fillColor = fillColor
        self.fillOpacity = fillOpacity
        self.rotation = rotation
        self.isLocked = isLocked
        self.zIndex = zIndex
    }

    // MARK: - Path

    /// The path in canvas coordinates.
    public func path() -> Path {
        Self.buildPath(nodes: nodes, closed: isClosed)
    }

    /// The path relative to the bounds origin, for rendering inside a frame
    /// so rotation pivots around the visual center.
    public func localPath() -> Path {
        let origin = pathBounds.origin
        return Self.buildPath(nodes: nodes.map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }, closed: isClosed)
    }

    /// Build a path through nodes: lines between corners, cubic curves where
    /// either end of a segment has a handle.
    public static func buildPath(nodes: [PathNode], closed: Bool) -> Path {
        var path = Path()
        guard let first = nodes.first else { return path }
        path.move(to: first.point)
        for i in nodes.indices.dropFirst() {
            addSegment(to: &path, from: nodes[i - 1], to: nodes[i])
        }
        if closed, nodes.count > 1 {
            addSegment(to: &path, from: nodes[nodes.count - 1], to: first)
            path.closeSubpath()
        }
        return path
    }

    static func addSegment(to path: inout Path, from a: PathNode, to b: PathNode) {
        if a.controlOut == nil && b.controlIn == nil {
            path.addLine(to: b.point)
        } else {
            path.addCurve(to: b.point, control1: a.controlOut ?? a.point, control2: b.controlIn ?? b.point)
        }
    }

    /// Bounds of the drawn path (curves included, handles excluded).
    private var pathBounds: CGRect {
        let bounds = path().cgPath.boundingBoxOfPath
        return bounds.isNull ? .zero : bounds
    }

    // MARK: - Position / Size

    /// Top-left of the path's bounds; setting it moves every node.
    public var position: CGPoint {
        get { pathBounds.origin }
        set {
            let current = pathBounds.origin
            let dx = newValue.x - current.x
            let dy = newValue.y - current.y
            nodes = nodes.map { $0.offsetBy(dx: dx, dy: dy) }
        }
    }

    /// Size of the path's bounds; setting it scales every node from the top-left.
    public var size: CGSize {
        get { pathBounds.size }
        set {
            let current = pathBounds
            let scaleX = current.width > 0 ? newValue.width / current.width : 1
            let scaleY = current.height > 0 ? newValue.height / current.height : 1
            let origin = current.origin
            nodes = nodes.map { node in
                node.mapped { p in
                    CGPoint(x: origin.x + (p.x - origin.x) * scaleX, y: origin.y + (p.y - origin.y) * scaleY)
                }
            }
        }
    }

    // MARK: - Hit Testing

    public func boundingBox() -> CGRect {
        let pad = strokeWidth / 2
        return pathBounds.insetBy(dx: -pad, dy: -pad)
    }

    public func contains(_ point: CGPoint) -> Bool {
        hitTest(point, threshold: 4) != nil
    }

    public func hitTest(_ point: CGPoint, threshold: CGFloat) -> HitTestResult? {
        let local = rotation != 0 ? transformToLocal(point) : point
        let cgPath = path().cgPath
        // Filled closed paths are clickable inside, everything else on the outline
        if isClosed, hasFill, cgPath.contains(local) {
            return .body
        }
        let outline = cgPath.copy(
            strokingWithWidth: max(strokeWidth, 1) + threshold * 2,
            lineCap: .round,
            lineJoin: .round,
            miterLimit: 10
        )
        return outline.contains(local) ? .body : nil
    }

    public func intersectsRect(_ rect: CGRect) -> Bool {
        guard rect.intersects(boundingBox()) else { return false }
        let cgPath = path().cgPath
        let marquee = CGPath(rect: rect, transform: nil)
        if cgPath.intersects(marquee) { return true }
        // Marquee fully inside a filled shape, or path fully inside the marquee
        if isClosed, hasFill, cgPath.contains(CGPoint(x: rect.midX, y: rect.midY)) { return true }
        return rect.contains(pathBounds)
    }

    // MARK: - Codable

    private enum CodingKeys: String, CodingKey {
        case id, nodes, isClosed, rotation, isLocked, zIndex
        case strokeColor, strokeWidth, strokeStyle
        case fillColor, fillOpacity
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        nodes = try container.decode([PathNode].self, forKey: .nodes)
        isClosed = try container.decodeIfPresent(Bool.self, forKey: .isClosed) ?? false
        rotation = try container.decodeIfPresent(CGFloat.self, forKey: .rotation) ?? 0
        isLocked = try container.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        zIndex = try container.decodeIfPresent(Int.self, forKey: .zIndex) ?? 0
        strokeColor = try container.decode(CodableColor.self, forKey: .strokeColor).color
        strokeWidth = try container.decodeIfPresent(CGFloat.self, forKey: .strokeWidth) ?? 2
        strokeStyle = try container.decodeIfPresent(StrokeStyleType.self, forKey: .strokeStyle) ?? .solid
        fillColor = try container.decodeIfPresent(CodableColor.self, forKey: .fillColor)?.color ?? .white
        fillOpacity = try container.decodeIfPresent(CGFloat.self, forKey: .fillOpacity) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(nodes, forKey: .nodes)
        try container.encode(isClosed, forKey: .isClosed)
        try container.encode(rotation, forKey: .rotation)
        try container.encode(isLocked, forKey: .isLocked)
        try container.encode(zIndex, forKey: .zIndex)
        try container.encode(CodableColor(strokeColor), forKey: .strokeColor)
        try container.encode(strokeWidth, forKey: .strokeWidth)
        try container.encode(strokeStyle, forKey: .strokeStyle)
        try container.encode(CodableColor(fillColor), forKey: .fillColor)
        try container.encode(fillOpacity, forKey: .fillOpacity)
    }

    // MARK: - Copy

    public func copied(newId: UUID, zIndex: Int, offset: CGPoint) -> PathObject {
        PathObject(
            id: newId,
            nodes: nodes.map { $0.offsetBy(dx: offset.x, dy: offset.y) },
            isClosed: isClosed,
            strokeColor: strokeColor,
            strokeWidth: strokeWidth,
            strokeStyle: strokeStyle,
            fillColor: fillColor,
            fillOpacity: fillOpacity,
            rotation: rotation,
            isLocked: false,
            zIndex: zIndex
        )
    }
}
