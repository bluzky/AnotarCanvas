//
//  LineRendering.swift
//  AnotarCanvas
//
//  Drawing shared by the on-canvas and export views of LineObject:
//  the routed stroke and the arrowheads.
//

import SwiftUI

@MainActor
enum LineRendering {
    static let arrowHeadLength: CGFloat = 14

    /// The routed stroke, pulled back at each end so it doesn't poke through solid arrowheads.
    static func strokePath(for line: LineObject) -> Path {
        var segments = line.segments
        let startShift = shortening(for: line.startArrowHead)
        let endShift = shortening(for: line.endArrowHead)

        if startShift > 0, let first = segments.first {
            // startTangent points out of the line, so step the other way
            let d = CGVector(dx: -cos(line.startTangent) * startShift, dy: -sin(line.startTangent) * startShift)
            segments[0] = shifted(first, start: d, end: .zero)
        }
        if endShift > 0, let last = segments.last {
            let d = CGVector(dx: -cos(line.endTangent) * endShift, dy: -sin(line.endTangent) * endShift)
            segments[segments.count - 1] = shifted(last, start: .zero, end: d)
        }

        if line.routing == .elbow {
            return roundedPolyline(segments)
        }

        var path = Path()
        for (i, seg) in segments.enumerated() {
            switch seg {
            case let .line(a, b):
                if i == 0 { path.move(to: a) }
                path.addLine(to: b)
            case let .cubic(p0, p1, p2, p3):
                if i == 0 { path.move(to: p0) }
                path.addCurve(to: p3, control1: p1, control2: p2)
            }
        }
        return path
    }

    /// Elbow corner radius; shrinks on short segments so arcs never overlap
    static let elbowCornerRadius: CGFloat = 12

    /// Straight segments joined by rounded corners
    private static func roundedPolyline(_ segments: [RouteSegment]) -> Path {
        var pts: [CGPoint] = []
        for case let .line(a, b) in segments {
            if pts.isEmpty { pts.append(a) }
            pts.append(b)
        }
        var path = Path()
        guard let first = pts.first else { return path }
        path.move(to: first)
        func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }
        if pts.count > 2 {
            for i in 1..<(pts.count - 1) {
                let radius = min(elbowCornerRadius, dist(pts[i - 1], pts[i]) / 2, dist(pts[i], pts[i + 1]) / 2)
                if radius > 0.5 {
                    path.addArc(tangent1End: pts[i], tangent2End: pts[i + 1], radius: radius)
                } else {
                    path.addLine(to: pts[i])
                }
            }
        }
        if pts.count > 1 { path.addLine(to: pts[pts.count - 1]) }
        return path
    }

    /// Move a segment's start or end (and the control point next to it) by a vector.
    private static func shifted(_ seg: RouteSegment, start: CGVector, end: CGVector) -> RouteSegment {
        func add(_ p: CGPoint, _ v: CGVector) -> CGPoint { CGPoint(x: p.x + v.dx, y: p.y + v.dy) }
        switch seg {
        case let .line(a, b):
            return .line(add(a, start), add(b, end))
        case let .cubic(p0, p1, p2, p3):
            return .cubic(add(p0, start), add(p1, start), add(p2, end), add(p3, end))
        }
    }

    /// How far to pull the stroke back for an arrowhead style
    static func shortening(for style: ArrowHead) -> CGFloat {
        switch style {
        case .filled: return arrowHeadLength * 0.866   // triangle height
        case .circle, .diamond: return arrowHeadLength / 2
        case .none, .open: return 0
        }
    }
}

/// One arrowhead with its tip at `tip`, pointing along `angle`.
struct ArrowHeadView: View {
    let tip: CGPoint
    let angle: CGFloat
    let style: ArrowHead
    let color: Color
    let lineWidth: CGFloat
    private let length = LineRendering.arrowHeadLength

    var body: some View {
        switch style {
        case .none:
            EmptyView()

        case .open:
            Path { path in
                path.move(to: point(back: length, turn: -.pi / 6))
                path.addLine(to: tip)
                path.addLine(to: point(back: length, turn: .pi / 6))
            }
            .stroke(color, lineWidth: lineWidth)

        case .filled:
            Path { path in
                path.move(to: tip)
                path.addLine(to: point(back: length, turn: -.pi / 6))
                path.addLine(to: point(back: length, turn: .pi / 6))
                path.closeSubpath()
            }
            .fill(color)

        case .circle:
            // Centered one radius behind the tip so the line doesn't poke through
            let radius = length / 2
            Circle()
                .fill(color)
                .frame(width: radius * 2, height: radius * 2)
                .position(point(back: radius, turn: 0))

        case .diamond:
            let half = length / 2
            let center = point(back: half, turn: 0)
            Path { path in
                path.move(to: tip)
                path.addLine(to: CGPoint(x: center.x - half * cos(angle - .pi / 2),
                                         y: center.y - half * sin(angle - .pi / 2)))
                path.addLine(to: point(back: length, turn: 0))
                path.addLine(to: CGPoint(x: center.x - half * cos(angle + .pi / 2),
                                         y: center.y - half * sin(angle + .pi / 2)))
                path.closeSubpath()
            }
            .fill(color)
        }
    }

    /// A point `distance` behind the tip, rotated by `turn` off the arrow's axis
    private func point(back distance: CGFloat, turn: CGFloat) -> CGPoint {
        CGPoint(x: tip.x - distance * cos(angle + turn), y: tip.y - distance * sin(angle + turn))
    }
}

/// Outline of the object a line end is about to attach to, with its side midpoints
/// and the anchor the end will sit at. Drawn in canvas coordinates.
struct ConnectorHighlightView: View {
    let highlight: ConnectorHighlight
    let scale: CGFloat

    var body: some View {
        let frame = highlight.frame
        let dot = 7 / scale
        ZStack {
            Rectangle()
                .stroke(Color.accentColor, lineWidth: 1.5 / scale)
                .frame(width: frame.width, height: frame.height)
                .overlay {
                    ForEach(Array(CanvasViewModel.sideMidpoints(CGRect(origin: .zero, size: frame.size)).enumerated()), id: \.offset) { _, p in
                        Circle()
                            .fill(Color.white)
                            .stroke(Color.accentColor, lineWidth: 1 / scale)
                            .frame(width: dot, height: dot)
                            .position(p)
                    }
                }
                .rotationEffect(.radians(highlight.rotation))
                .position(x: frame.midX, y: frame.midY)

            Circle()
                .fill(Color.accentColor)
                .frame(width: dot * 1.3, height: dot * 1.3)
                .position(highlight.anchor)
        }
        .allowsHitTesting(false)
    }
}
