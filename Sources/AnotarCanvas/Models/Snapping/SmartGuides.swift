//
//  SmartGuides.swift
//  AnotarCanvas
//
//  Alignment snapping for moving objects: edges and centers of the moving
//  bounds snap to edges and centers of other objects, producing guide lines.
//

import CoreGraphics

/// A guide line to draw while snapping, in canvas coordinates.
public struct AlignmentGuide: Equatable, Sendable {
    public enum Axis: Sendable {
        /// A vertical line at a fixed x (from aligning left/center/right).
        case vertical
        /// A horizontal line at a fixed y (from aligning top/middle/bottom).
        case horizontal
    }

    public let axis: Axis
    /// x for a vertical guide, y for a horizontal guide.
    public let position: CGFloat
    /// Extent along the other axis.
    public let start: CGFloat
    public let end: CGFloat

    public init(axis: Axis, position: CGFloat, start: CGFloat, end: CGFloat) {
        self.axis = axis
        self.position = position
        self.start = start
        self.end = end
    }
}

/// The adjustment to apply to a proposed move, and the guides to show.
public struct SnapResult: Equatable, Sendable {
    /// Add this to the proposed translation.
    public var offset: CGSize = .zero
    public var guides: [AlignmentGuide] = []

    public init(offset: CGSize = .zero, guides: [AlignmentGuide] = []) {
        self.offset = offset
        self.guides = guides
    }
}

public enum SmartGuides {
    /// Lines closer than this are treated as aligned when collecting guides.
    static let matchTolerance: CGFloat = 0.5

    /// Snap `moving` to the edges and centers of `targets`.
    ///
    /// Each axis snaps independently to the closest line within `threshold`.
    /// - Parameter threshold: maximum snap distance, in canvas units
    ///   (pass screen points divided by the viewport scale).
    public static func snap(moving: CGRect, against targets: [CGRect], threshold: CGFloat) -> SnapResult {
        var result = SnapResult()
        guard !targets.isEmpty, threshold > 0 else { return result }

        for axis in [AlignmentGuide.Axis.vertical, .horizontal] {
            guard let delta = closestDelta(moving: moving, targets: targets, axis: axis, threshold: threshold) else {
                continue
            }
            let snapped = axis == .vertical
                ? moving.offsetBy(dx: delta, dy: 0)
                : moving.offsetBy(dx: 0, dy: delta)
            result.guides += guides(for: snapped, targets: targets, axis: axis)
            if axis == .vertical {
                result.offset.width = delta
            } else {
                result.offset.height = delta
            }
        }
        return result
    }

    /// Snap a single coordinate (such as a dragged resize edge) to the closest
    /// target line within `threshold`.
    /// - Returns: the target line to snap to, or nil if none is close enough.
    public static func snapValue(
        _ value: CGFloat,
        axis: AlignmentGuide.Axis,
        against targets: [CGRect],
        threshold: CGFloat
    ) -> CGFloat? {
        var best: CGFloat?
        for target in targets {
            for line in lines(of: target, axis: axis) {
                let distance = abs(line - value)
                if distance <= threshold, distance < abs((best ?? .infinity) - value) {
                    best = line
                }
            }
        }
        return best
    }

    /// The guide for `line`, spanning `rect` and every target aligned to that line,
    /// or nil if no target is aligned to it.
    public static func guide(
        at line: CGFloat,
        axis: AlignmentGuide.Axis,
        spanning rect: CGRect,
        targets: [CGRect]
    ) -> AlignmentGuide? {
        let aligned = targets.filter { target in
            lines(of: target, axis: axis).contains { abs($0 - line) < matchTolerance }
        }
        guard !aligned.isEmpty else { return nil }
        let span = aligned.reduce(rect, { $0.union($1) })
        let (start, end) = axis == .vertical ? (span.minY, span.maxY) : (span.minX, span.maxX)
        return AlignmentGuide(axis: axis, position: line, start: start, end: end)
    }

    /// Left/center/right for vertical guides, top/middle/bottom for horizontal ones.
    static func lines(of rect: CGRect, axis: AlignmentGuide.Axis) -> [CGFloat] {
        switch axis {
        case .vertical: [rect.minX, rect.midX, rect.maxX]
        case .horizontal: [rect.minY, rect.midY, rect.maxY]
        }
    }

    private static func closestDelta(
        moving: CGRect,
        targets: [CGRect],
        axis: AlignmentGuide.Axis,
        threshold: CGFloat
    ) -> CGFloat? {
        let movingLines = lines(of: moving, axis: axis)
        var best: CGFloat?
        for target in targets {
            for value in lines(of: target, axis: axis) {
                for line in movingLines {
                    let delta = value - line
                    if abs(delta) <= threshold, abs(delta) < abs(best ?? .infinity) {
                        best = delta
                    }
                }
            }
        }
        return best
    }

    /// One guide per aligned line, spanning the snapped rect and every target on that line.
    private static func guides(
        for snapped: CGRect,
        targets: [CGRect],
        axis: AlignmentGuide.Axis
    ) -> [AlignmentGuide] {
        lines(of: snapped, axis: axis).compactMap { line in
            guide(at: line, axis: axis, spanning: snapped, targets: targets)
        }
    }
}
