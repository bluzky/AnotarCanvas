//
//  LineObject.swift
//  AnotarCanvas
//

import SwiftUI

// MARK: - Label Layout Constants

enum LabelConstants {
    static let defaultEditingWidth: CGFloat = 150
    static let minEditingWidth: CGFloat = 80
    static let maxEditingWidth: CGFloat = 250
    static let estimationMaxWidth: CGFloat = 250
    static let horizontalPadding: CGFloat = 12
    static let verticalPadding: CGFloat = 8
    static let backgroundOpacity: Double = 0.9
    static let cornerRadius: CGFloat = 4
}

/// Arrowhead styles for line endpoints
public enum ArrowHead: String, Codable, Hashable, CaseIterable {
    case none
    case open       // V shape
    case filled     // Filled triangle
    case circle     // Circle endpoint
    case diamond    // Diamond shape
}

/// A single struct for both lines and arrows.
/// A plain line has `.none` arrowheads; an arrow typically has `endArrowHead = .filled`.
///
/// Conforms to TextContentObject to expose label as text content for unified text formatting.
@MainActor
public struct LineObject: CanvasObject, StrokableObject, TextContentObject, CopyableCanvasObject, @preconcurrency Codable {
    // MARK: - CanvasObject Properties
    public let id: UUID
    public var rotation: CGFloat = 0
    public var isLocked: Bool = false
    public var zIndex: Int = 0

    // MARK: - Control Points
    public var startPoint: CGPoint
    public var endPoint: CGPoint

    // MARK: - StrokableObject Properties
    public var strokeColor: Color = .black
    public var strokeWidth: CGFloat = 2
    public var strokeStyle: StrokeStyleType = .solid

    // MARK: - Arrowhead Properties
    public var startArrowHead: ArrowHead = .none
    public var endArrowHead: ArrowHead = .none

    // MARK: - Routing & Bindings

    /// Straight, curved or elbow (orthogonal)
    public var routing: LineRouting = .straight

    /// Object the start point is attached to; the start follows it when it moves
    public var startBinding: ConnectorBinding?

    /// Object the end point is attached to
    public var endBinding: ConnectorBinding?

    /// Offset of the user-dragged bend handle from the start–end midpoint.
    /// Curved: where the curve passes. Elbow: shifts the middle segment. Nil = automatic.
    public var bendOffset: CGPoint?

    /// Outward direction of the bound target side at each end, kept up to date
    /// by the canvas when it re-applies bindings (transient, not persisted).
    public var startDirection: CGVector?
    public var endDirection: CGVector?

    // MARK: - Optional Label

    /// Text label displayed at the line's midpoint
    public var label: String = ""

    /// Visual styling for the label text
    public var labelAttributes: TextAttributes = .default

    /// Whether the user is currently editing this line's label (transient state, not persisted)
    public var isEditing: Bool = false

    // MARK: - Computed Properties

    public var usesControlPoints: Bool { true }

    /// LineObject's label is always centered at the midpoint — alignment controls don't apply
    public var supportsTextAlignment: Bool { false }

    /// Whether this line object acts as an arrow (has at least one arrowhead)
    public var isArrow: Bool {
        startArrowHead != .none || endArrowHead != .none
    }

    /// Position is the top-left corner of the bounding box
    public var position: CGPoint {
        get {
            CGPoint(
                x: min(startPoint.x, endPoint.x),
                y: min(startPoint.y, endPoint.y)
            )
        }
        set {
            let dx = newValue.x - position.x
            let dy = newValue.y - position.y
            startPoint.x += dx
            startPoint.y += dy
            endPoint.x += dx
            endPoint.y += dy
        }
    }

    /// Size is the bounding box of the two control points
    public var size: CGSize {
        get {
            CGSize(
                width: abs(endPoint.x - startPoint.x),
                height: abs(endPoint.y - startPoint.y)
            )
        }
        set {
            let currentSize = size
            let origin = position

            // For axis-aligned lines (horizontal or vertical), only scale the non-degenerate axis.
            // Scaling a zero-width or zero-height axis would divide by zero and leave the line unchanged.
            if currentSize.width == 0 {
                // Vertical line: only scale height
                guard currentSize.height > 0 else { return }
                let scaleY = newValue.height / currentSize.height
                startPoint = CGPoint(x: origin.x, y: origin.y + (startPoint.y - origin.y) * scaleY)
                endPoint   = CGPoint(x: origin.x, y: origin.y + (endPoint.y   - origin.y) * scaleY)
                return
            }
            if currentSize.height == 0 {
                // Horizontal line: only scale width
                guard currentSize.width > 0 else { return }
                let scaleX = newValue.width / currentSize.width
                startPoint = CGPoint(x: origin.x + (startPoint.x - origin.x) * scaleX, y: origin.y)
                endPoint   = CGPoint(x: origin.x + (endPoint.x   - origin.x) * scaleX, y: origin.y)
                return
            }

            let scaleX = newValue.width / currentSize.width
            let scaleY = newValue.height / currentSize.height
            startPoint = CGPoint(
                x: origin.x + (startPoint.x - origin.x) * scaleX,
                y: origin.y + (startPoint.y - origin.y) * scaleY
            )
            endPoint = CGPoint(
                x: origin.x + (endPoint.x - origin.x) * scaleX,
                y: origin.y + (endPoint.y - origin.y) * scaleY
            )
        }
    }

    /// The midpoint of the line segment
    public var midPoint: CGPoint {
        CGPoint(
            x: (startPoint.x + endPoint.x) / 2,
            y: (startPoint.y + endPoint.y) / 2
        )
    }

    /// The length of the line segment
    public var length: CGFloat {
        hypot(endPoint.x - startPoint.x, endPoint.y - startPoint.y)
    }

    /// The angle of the line in radians
    public var angle: CGFloat {
        atan2(endPoint.y - startPoint.y, endPoint.x - startPoint.x)
    }

    // MARK: - Route Geometry

    /// Whether either end is attached to another object
    public var isBound: Bool { startBinding != nil || endBinding != nil }

    /// Outward directions used for routing: the resolved one, else the binding's side
    var routeStartDirection: CGVector? { startBinding.map { startDirection ?? $0.side.outward } }
    var routeEndDirection: CGVector? { endBinding.map { endDirection ?? $0.side.outward } }

    /// The segments this line is drawn with
    public var segments: [RouteSegment] {
        ConnectorGeometry.route(
            routing, from: startPoint, to: endPoint,
            startDir: routeStartDirection, endDir: routeEndDirection,
            bendOffset: bendOffset
        )
    }

    /// The route flattened into points (curves sampled)
    public var polyline: [CGPoint] { ConnectorGeometry.polyline(segments) }

    /// Bounds of the drawn route. Unlike `boundingBox()`, includes a curve's bulge
    /// and an elbow's detours.
    public var routeBounds: CGRect {
        let pts = polyline
        let xs = pts.map(\.x), ys = pts.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    /// Where the label sits. On curves and elbows it rides the bend handle (the middle
    /// segment of an elbow), which stays put as the ends move instead of sliding round
    /// corners. An elbow with no middle segment (an L) falls back to halfway along it.
    public var labelCenter: CGPoint {
        guard routing != .straight else { return midPoint }
        return bendHandlePoint ?? ConnectorGeometry.midpoint(of: polyline)
    }

    /// Angle the end arrowhead points, following the route's last direction
    public var endTangent: CGFloat {
        switch segments.last! {
        case let .line(a, b):
            return atan2(b.y - a.y, b.x - a.x)
        case let .cubic(p0, p1, p2, p3):
            let from = p2 != p3 ? p2 : (p1 != p3 ? p1 : p0)
            return atan2(p3.y - from.y, p3.x - from.x)
        }
    }

    /// Angle the start arrowhead points, away from the route's first direction
    public var startTangent: CGFloat {
        switch segments.first! {
        case let .line(a, b):
            return atan2(a.y - b.y, a.x - b.x)
        case let .cubic(p0, p1, p2, p3):
            let from = p1 != p0 ? p1 : (p2 != p0 ? p2 : p3)
            return atan2(p0.y - from.y, p0.x - from.x)
        }
    }

    /// The draggable bend handle, for curved lines and elbows with a middle segment
    public var bendHandlePoint: CGPoint? {
        switch routing {
        case .straight:
            return nil
        case .curved:
            return segments.first?.point(at: 0.5)
        case .elbow:
            guard let (a, b) = elbowMiddleSegment() else { return nil }
            return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        }
    }

    /// The elbow segment `bendOffset` slides, found by nudging the offset and seeing
    /// which segment moves. Nil when the route has no such segment (an L).
    func elbowMiddleSegment() -> (CGPoint, CGPoint)? {
        let pts = polyline
        var probe = self
        let off = bendOffset ?? .zero
        probe.bendOffset = CGPoint(x: off.x + 1, y: off.y + 1)
        let moved = probe.polyline
        guard moved.count == pts.count, pts.count >= 2 else { return nil }
        for i in 0..<(pts.count - 1) where pts[i] != moved[i] && pts[i + 1] != moved[i + 1] {
            return (pts[i], pts[i + 1])
        }
        return nil
    }

    /// Store the bend handle at a canvas point
    public mutating func setBendHandle(to point: CGPoint) {
        switch routing {
        case .straight:
            bendOffset = nil
        case .curved:
            let mid = midPoint
            // A quadratic passes through mid + offset at t = 0.5
            bendOffset = CGPoint(x: point.x - mid.x, y: point.y - mid.y)
        case .elbow:
            guard let (a, b) = elbowMiddleSegment() else { return }
            let off = bendOffset ?? .zero
            // Only the middle segment's cross axis moves
            bendOffset = abs(a.x - b.x) < 0.5
                ? CGPoint(x: off.x + point.x - a.x, y: off.y)
                : CGPoint(x: off.x, y: off.y + point.y - a.y)
        }
    }

    /// Re-map bindings after a copy. Bindings whose target isn't in `idMap` are dropped.
    public mutating func remapBindings(_ idMap: [UUID: UUID]) {
        startBinding = startBinding.flatMap { b in idMap[b.objectId].map { ConnectorBinding(objectId: $0, anchor: b.anchor) } }
        endBinding = endBinding.flatMap { b in idMap[b.objectId].map { ConnectorBinding(objectId: $0, anchor: b.anchor) } }
        if startBinding == nil { startDirection = nil }
        if endBinding == nil { endDirection = nil }
    }

    // MARK: - Initialization

    public init(
        id: UUID = UUID(),
        startPoint: CGPoint,
        endPoint: CGPoint,
        strokeColor: Color = .black,
        strokeWidth: CGFloat = 2,
        strokeStyle: StrokeStyleType = .solid,
        startArrowHead: ArrowHead = .none,
        endArrowHead: ArrowHead = .none,
        label: String = "",
        rotation: CGFloat = 0,
        isLocked: Bool = false,
        zIndex: Int = 0,
        routing: LineRouting = .straight,
        startBinding: ConnectorBinding? = nil,
        endBinding: ConnectorBinding? = nil
    ) {
        self.id = id
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.strokeColor = strokeColor
        self.strokeWidth = strokeWidth
        self.strokeStyle = strokeStyle
        self.startArrowHead = startArrowHead
        self.endArrowHead = endArrowHead
        self.label = label
        self.rotation = rotation
        self.isLocked = isLocked
        self.zIndex = zIndex
        self.routing = routing
        self.startBinding = startBinding
        self.endBinding = endBinding
    }

    // MARK: - Codable

    private enum CodingKeys: String, CodingKey {
        case id, startPoint, endPoint, rotation, isLocked, zIndex
        case strokeColor, strokeWidth, strokeStyle
        case startArrowHead, endArrowHead
        case label, labelAttributes
        case routing, startBinding, endBinding, bendOffset
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        startPoint = try container.decode(CGPoint.self, forKey: .startPoint)
        endPoint = try container.decode(CGPoint.self, forKey: .endPoint)
        rotation = try container.decodeIfPresent(CGFloat.self, forKey: .rotation) ?? 0
        isLocked = try container.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        zIndex = try container.decodeIfPresent(Int.self, forKey: .zIndex) ?? 0
        let codableStroke = try container.decode(CodableColor.self, forKey: .strokeColor)
        strokeColor = codableStroke.color
        strokeWidth = try container.decodeIfPresent(CGFloat.self, forKey: .strokeWidth) ?? 2
        strokeStyle = try container.decodeIfPresent(StrokeStyleType.self, forKey: .strokeStyle) ?? .solid
        startArrowHead = try container.decodeIfPresent(ArrowHead.self, forKey: .startArrowHead) ?? .none
        endArrowHead = try container.decodeIfPresent(ArrowHead.self, forKey: .endArrowHead) ?? .none
        label = try container.decodeIfPresent(String.self, forKey: .label) ?? ""
        labelAttributes = try container.decodeIfPresent(TextAttributes.self, forKey: .labelAttributes) ?? .default
        routing = try container.decodeIfPresent(LineRouting.self, forKey: .routing) ?? .straight
        startBinding = try container.decodeIfPresent(ConnectorBinding.self, forKey: .startBinding)
        endBinding = try container.decodeIfPresent(ConnectorBinding.self, forKey: .endBinding)
        bendOffset = try container.decodeIfPresent(CGPoint.self, forKey: .bendOffset)
        isEditing = false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(startPoint, forKey: .startPoint)
        try container.encode(endPoint, forKey: .endPoint)
        try container.encode(rotation, forKey: .rotation)
        try container.encode(isLocked, forKey: .isLocked)
        try container.encode(zIndex, forKey: .zIndex)
        try container.encode(CodableColor(strokeColor), forKey: .strokeColor)
        try container.encode(strokeWidth, forKey: .strokeWidth)
        try container.encode(strokeStyle, forKey: .strokeStyle)
        try container.encode(startArrowHead, forKey: .startArrowHead)
        try container.encode(endArrowHead, forKey: .endArrowHead)
        try container.encode(label, forKey: .label)
        try container.encode(labelAttributes, forKey: .labelAttributes)
        try container.encode(routing, forKey: .routing)
        try container.encodeIfPresent(startBinding, forKey: .startBinding)
        try container.encodeIfPresent(endBinding, forKey: .endBinding)
        try container.encodeIfPresent(bendOffset, forKey: .bendOffset)
    }

    // MARK: - Copy

    public func copied(newId: UUID, zIndex: Int, offset: CGPoint) -> LineObject {
        var copy = LineObject(
            id: newId,
            startPoint: CGPoint(x: startPoint.x + offset.x, y: startPoint.y + offset.y),
            endPoint: CGPoint(x: endPoint.x + offset.x, y: endPoint.y + offset.y),
            strokeColor: strokeColor,
            strokeWidth: strokeWidth,
            strokeStyle: strokeStyle,
            startArrowHead: startArrowHead,
            endArrowHead: endArrowHead,
            label: label,
            rotation: rotation,
            isLocked: false,
            zIndex: zIndex,
            routing: routing,
            // Kept so a paste can re-point them at copied targets (see remapBindings)
            startBinding: startBinding,
            endBinding: endBinding
        )
        copy.labelAttributes = labelAttributes
        copy.bendOffset = bendOffset
        copy.startDirection = startDirection
        copy.endDirection = endDirection
        return copy
    }

    // MARK: - CanvasObject Methods

    public func contains(_ point: CGPoint) -> Bool {
        let localPoint = rotation != 0 ? transformToLocal(point) : point

        // Check label area
        if !label.isEmpty && labelBounds().contains(localPoint) {
            return true
        }

        // Check line proximity
        return distanceToRoute(localPoint) < max(strokeWidth / 2 + 4, 8)
    }

    public func boundingBox() -> CGRect {
        CGRect(origin: position, size: size)
    }

    /// Precise marquee-selection test: returns true only when the line segment (or its label)
    /// actually intersects the marquee rectangle, not just its axis-aligned bounding box.
    public func intersectsRect(_ rect: CGRect) -> Bool {
        // Label area check
        if !label.isEmpty && rect.intersects(labelBounds()) { return true }

        // Curves and elbows: test each piece of the flattened route
        if routing != .straight {
            guard rect.intersects(routeBounds.insetBy(dx: -1, dy: -1)) else { return false }
            let pts = polyline
            return zip(pts, pts.dropFirst()).contains { a, b in
                var piece = self
                piece.routing = .straight
                piece.startPoint = a
                piece.endPoint = b
                piece.label = ""
                return piece.intersectsRect(rect)
            }
        }

        // Fast reject: if the AABB of the line doesn't overlap the rect, nothing can intersect.
        guard rect.intersects(boundingBox()) else { return false }

        // Either endpoint inside the rect
        if rect.contains(startPoint) || rect.contains(endPoint) { return true }

        // Cohen-Sutherland parametric line-segment clip against the rect edges.
        // We look for any overlap of the parameter t ∈ [0,1] after clipping.
        var tMin: CGFloat = 0
        var tMax: CGFloat = 1
        let dx = endPoint.x - startPoint.x
        let dy = endPoint.y - startPoint.y

        // Clip against each of the four half-planes.
        // Returns false (reject) if the interval becomes empty.
        func clip(p: CGFloat, q: CGFloat) -> Bool {
            if p == 0 {
                return q >= 0  // parallel; reject if outside
            }
            let t = q / p
            if p < 0 {
                if t > tMax { return false }
                if t > tMin { tMin = t }
            } else {
                if t < tMin { return false }
                if t < tMax { tMax = t }
            }
            return true
        }

        guard clip(p: -dx, q: startPoint.x - rect.minX) else { return false }
        guard clip(p:  dx, q: rect.maxX - startPoint.x) else { return false }
        guard clip(p: -dy, q: startPoint.y - rect.minY) else { return false }
        guard clip(p:  dy, q: rect.maxY - startPoint.y) else { return false }

        return tMin <= tMax
    }

    public func hitTest(_ point: CGPoint, threshold: CGFloat) -> HitTestResult? {
        let localPoint = rotation != 0 ? transformToLocal(point) : point

        // Check control points first (endpoints for reshaping)
        if hypot(localPoint.x - startPoint.x, localPoint.y - startPoint.y) <= threshold {
            return .controlPoint(index: 0)
        }
        if hypot(localPoint.x - endPoint.x, localPoint.y - endPoint.y) <= threshold {
            return .controlPoint(index: 1)
        }
        // Bend handle of curves and elbows
        if let bend = bendHandlePoint,
           hypot(localPoint.x - bend.x, localPoint.y - bend.y) <= threshold {
            return .controlPoint(index: 2)
        }

        // Check label area
        if !label.isEmpty && labelBounds().contains(localPoint) {
            return .label
        }

        // Check line proximity using point-to-route distance
        if distanceToRoute(localPoint) <= threshold {
            return .body
        }

        return nil
    }
}

// MARK: - TextContentObject Conformance

extension LineObject {
    /// TextContentObject: Map label to text for unified text formatting support
    public var text: String {
        get { label }
        set { label = newValue }
    }

    /// TextContentObject: Map labelAttributes to textAttributes
    public var textAttributes: TextAttributes {
        get { labelAttributes }
        set { labelAttributes = newValue }
    }
}

// MARK: - Geometry Helpers

private extension LineObject {
    /// Shortest distance from a point to the drawn route
    func distanceToRoute(_ point: CGPoint) -> CGFloat {
        guard routing != .straight else { return distanceToLineSegment(point) }
        let pts = polyline
        return zip(pts, pts.dropFirst())
            .map { ConnectorGeometry.distance(from: point, toSegment: $0, $1) }
            .min() ?? .infinity
    }

    /// Compute the shortest distance from a point to the line segment (startPoint, endPoint)
    func distanceToLineSegment(_ point: CGPoint) -> CGFloat {
        let dx = endPoint.x - startPoint.x
        let dy = endPoint.y - startPoint.y
        let lengthSq = dx * dx + dy * dy

        // Degenerate case: start == end
        if lengthSq == 0 {
            return hypot(point.x - startPoint.x, point.y - startPoint.y)
        }

        // Project point onto the line, clamping t to [0, 1]
        let t = max(0, min(1, ((point.x - startPoint.x) * dx + (point.y - startPoint.y) * dy) / lengthSq))

        // Closest point on the segment
        let projX = startPoint.x + t * dx
        let projY = startPoint.y + t * dy

        return hypot(point.x - projX, point.y - projY)
    }

    /// Bounding rect for the label, centered at the midpoint
    func labelBounds() -> CGRect {
        let labelSize = estimateLabelSize()
        return CGRect(
            x: labelCenter.x - labelSize.width / 2,
            y: labelCenter.y - labelSize.height / 2,
            width: labelSize.width,
            height: labelSize.height
        )
    }

    /// Estimate label size based on text and attributes, constrained to line length
    func estimateLabelSize() -> CGSize {
        guard !label.isEmpty else { return .zero }
        let maxW = max(40, length - 20)
        let font = labelAttributes.nsFont
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let textSize = (label as NSString).boundingRect(
            with: CGSize(width: maxW, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin],
            attributes: attrs
        ).size
        return CGSize(
            width: textSize.width + LabelConstants.horizontalPadding,
            height: textSize.height + LabelConstants.verticalPadding
        )
    }
}

// MARK: - CustomizableObject

extension LineObject: CustomizableObject {
    public mutating func applyCustomAttributes(_ attributes: [String: Any]) {
        // Handle arrowhead attributes (stored as strings for extensibility)
        if let startRaw = attributes["startArrowHead"] as? String,
           let start = ArrowHead(rawValue: startRaw) {
            self.startArrowHead = start
        }
        if let endRaw = attributes["endArrowHead"] as? String,
           let end = ArrowHead(rawValue: endRaw) {
            self.endArrowHead = end
        }
        if let routingRaw = attributes["routing"] as? String,
           let newRouting = LineRouting(rawValue: routingRaw),
           newRouting != routing {
            self.routing = newRouting
            self.bendOffset = nil   // an old bend means something else in the new routing
        }
    }

    public func getCustomAttributes() -> [String: Any] {
        var attrs: [String: Any] = [:]

        // Always include arrowhead attributes
        attrs["startArrowHead"] = startArrowHead.rawValue
        attrs["endArrowHead"] = endArrowHead.rawValue
        attrs["routing"] = routing.rawValue

        return attrs
    }
}

