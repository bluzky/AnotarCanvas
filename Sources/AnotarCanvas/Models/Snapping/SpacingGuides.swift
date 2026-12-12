//
//  SpacingGuides.swift
//  AnotarCanvas
//
//  Equal-spacing snapping: a moving object snaps so its gap to a neighbor
//  matches a gap between other objects in the same row (or column), or so
//  it sits exactly halfway between two neighbors.
//

import CoreGraphics

/// A measurement marker for a gap between two objects, in canvas coordinates.
public struct SpacingGuide: Equatable, Sendable {
    public enum Direction: Sendable {
        /// A gap measured along x (objects side by side in a row).
        case horizontal
        /// A gap measured along y (objects stacked in a column).
        case vertical
    }

    public let direction: Direction
    /// Where the gap starts and ends along `direction`.
    public let start: CGFloat
    public let end: CGFloat
    /// Where the marker sits across `direction` (y for horizontal, x for vertical).
    public let position: CGFloat

    public var distance: CGFloat { end - start }

    public init(direction: Direction, start: CGFloat, end: CGFloat, position: CGFloat) {
        self.direction = direction
        self.start = start
        self.end = end
        self.position = position
    }
}

extension SmartGuides {
    // All spacing math is written for a horizontal row. A vertical column is
    // handled by swapping x and y on the way in; guide fields are relative to
    // the direction, so nothing needs swapping on the way out.

    private struct Gap {
        let a: CGRect
        let b: CGRect
        var size: CGFloat { b.minX - a.maxX }
    }

    private static func rowSpace(_ rect: CGRect, _ direction: SpacingGuide.Direction) -> CGRect {
        direction == .horizontal ? rect : CGRect(x: rect.minY, y: rect.minX, width: rect.height, height: rect.width)
    }

    /// The range two rects share across the row, if any.
    private static func crossOverlap(_ a: CGRect, _ b: CGRect) -> ClosedRange<CGFloat>? {
        let lo = max(a.minY, b.minY), hi = min(a.maxY, b.maxY)
        return hi > lo ? lo...hi : nil
    }

    /// Gaps between each target and its nearest neighbor to the right, leaving
    /// out any gap that `moving` sits inside.
    private static func gaps(in row: [CGRect], around moving: CGRect) -> [Gap] {
        row.compactMap { a in
            let nearest = row
                .filter { $0.minX >= a.maxX && crossOverlap(a, $0) != nil }
                .min { $0.minX < $1.minX }
            guard let b = nearest, b.minX > a.maxX else { return nil }
            let straddlesMoving = a.maxX <= moving.midX && moving.midX <= b.minX
            return straddlesMoving ? nil : Gap(a: a, b: b)
        }
    }

    /// The closest targets left and right of `moving`, allowing `slack` of overlap.
    private static func neighbors(of moving: CGRect, in row: [CGRect], slack: CGFloat) -> (left: CGRect?, right: CGRect?) {
        let left = row
            .filter { $0.maxX <= moving.minX + slack && $0.maxX < moving.midX }
            .max { $0.maxX < $1.maxX }
        let right = row
            .filter { $0.minX >= moving.maxX - slack && $0.minX > moving.midX }
            .min { $0.minX < $1.minX }
        return (left, right)
    }

    private static func row(for moving: CGRect, in targets: [CGRect]) -> [CGRect] {
        targets.filter { crossOverlap($0, moving) != nil }
    }

    /// The smallest move along `direction` that gives `moving` equal spacing, if within `threshold`.
    static func closestSpacingDelta(
        moving original: CGRect,
        targets originals: [CGRect],
        direction: SpacingGuide.Direction,
        threshold: CGFloat
    ) -> CGFloat? {
        let moving = rowSpace(original, direction)
        let row = row(for: moving, in: originals.map { rowSpace($0, direction) })
        guard !row.isEmpty else { return nil }

        let (left, right) = neighbors(of: moving, in: row, slack: threshold)
        let existing = gaps(in: row, around: moving).map(\.size)

        var best: CGFloat?
        func consider(minX: CGFloat) {
            let delta = minX - moving.minX
            if abs(delta) <= threshold, abs(delta) < abs(best ?? .infinity) { best = delta }
        }
        if let left {
            for gap in existing { consider(minX: left.maxX + gap) }
        }
        if let right {
            for gap in existing { consider(minX: right.minX - gap - moving.width) }
        }
        if let left, let right {
            let centered = (left.maxX + right.minX - moving.width) / 2
            if centered > left.maxX { consider(minX: centered) }
        }
        return best
    }

    /// Markers for every equal gap involving `moving` (already snapped).
    static func spacingGuides(
        for original: CGRect,
        targets originals: [CGRect],
        direction: SpacingGuide.Direction
    ) -> [SpacingGuide] {
        let moving = rowSpace(original, direction)
        let row = row(for: moving, in: originals.map { rowSpace($0, direction) })
        let (left, right) = neighbors(of: moving, in: row, slack: matchTolerance)
        let existing = gaps(in: row, around: moving)

        func equal(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < matchTolerance }
        let leftGap = left.map { moving.minX - $0.maxX }.flatMap { $0 > 0 ? $0 : nil }
        let rightGap = right.map { $0.minX - moving.maxX }.flatMap { $0 > 0 ? $0 : nil }
        func isMatched(_ gap: CGFloat, other: CGFloat?) -> Bool {
            existing.contains { equal($0.size, gap) } || other.map { equal($0, gap) } == true
        }

        var matched: [CGFloat] = []
        var markers: [(CGRect, CGRect)] = []
        if let leftGap, let left, isMatched(leftGap, other: rightGap) {
            matched.append(leftGap)
            markers.append((left, moving))
        }
        if let rightGap, let right, isMatched(rightGap, other: leftGap) {
            matched.append(rightGap)
            markers.append((moving, right))
        }
        for gap in existing where matched.contains(where: { equal($0, gap.size) }) {
            markers.append((gap.a, gap.b))
        }

        return markers.map { a, b in
            let shared = crossOverlap(a, b) ?? (a.midY...a.midY)
            return SpacingGuide(
                direction: direction,
                start: a.maxX,
                end: b.minX,
                position: (shared.lowerBound + shared.upperBound) / 2
            )
        }
    }
}
