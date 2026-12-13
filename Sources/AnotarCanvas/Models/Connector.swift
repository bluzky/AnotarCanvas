//
//  Connector.swift
//  AnotarCanvas
//
//  Routing (straight, curved, elbow) and target bindings for LineObject.
//

import Foundation

// MARK: - Routing

/// How a line travels from its start point to its end point.
public enum LineRouting: String, Codable, Hashable, CaseIterable, Sendable {
    case straight
    case curved
    /// Orthogonal segments only (the "Z" arrow)
    case elbow
}

/// One piece of a routed line.
public enum RouteSegment: Equatable, Sendable {
    case line(CGPoint, CGPoint)
    case cubic(CGPoint, CGPoint, CGPoint, CGPoint)

    /// Point at parameter t in 0...1
    public func point(at t: CGFloat) -> CGPoint {
        switch self {
        case let .line(a, b):
            return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        case let .cubic(p0, p1, p2, p3):
            let mt = 1 - t
            let a = mt * mt * mt, b = 3 * mt * mt * t, c = 3 * mt * t * t, d = t * t * t
            return CGPoint(
                x: a * p0.x + b * p1.x + c * p2.x + d * p3.x,
                y: a * p0.y + b * p1.y + c * p2.y + d * p3.y
            )
        }
    }
}

// MARK: - Binding

/// The side of a target's bounding box a connector leaves or enters from.
public enum AnchorSide: String, Codable, Hashable, Sendable {
    case top, right, bottom, left

    /// Unit vector pointing out of the target
    public var outward: CGVector {
        switch self {
        case .top: return CGVector(dx: 0, dy: -1)
        case .right: return CGVector(dx: 1, dy: 0)
        case .bottom: return CGVector(dx: 0, dy: 1)
        case .left: return CGVector(dx: -1, dy: 0)
        }
    }

    /// The side nearest to a normalized anchor (0...1 on each axis)
    public static func nearest(to anchor: CGPoint) -> AnchorSide {
        let distances: [(AnchorSide, CGFloat)] = [
            (.top, anchor.y), (.bottom, 1 - anchor.y),
            (.left, anchor.x), (.right, 1 - anchor.x)
        ]
        return distances.min { $0.1 < $1.1 }!.0
    }
}

/// Attaches one end of a line to another object, so the end follows it.
public struct ConnectorBinding: Codable, Equatable, Sendable {
    public var objectId: UUID
    /// Where on the target's unrotated bounding box, 0...1 on each axis
    /// (0.5, 0 is the middle of the top edge).
    public var anchor: CGPoint

    public init(objectId: UUID, anchor: CGPoint) {
        self.objectId = objectId
        self.anchor = anchor
    }

    public var side: AnchorSide { AnchorSide.nearest(to: anchor) }

    /// The canvas point this binding sits at on a target with the given frame and rotation.
    public func resolve(in frame: CGRect, rotation: CGFloat) -> CGPoint {
        let local = CGPoint(x: frame.minX + anchor.x * frame.width, y: frame.minY + anchor.y * frame.height)
        guard rotation != 0 else { return local }
        return ConnectorGeometry.rotate(local, around: CGPoint(x: frame.midX, y: frame.midY), by: rotation)
    }

    /// Outward direction on a target with the given rotation.
    public func direction(rotation: CGFloat) -> CGVector {
        let v = side.outward
        guard rotation != 0 else { return v }
        return CGVector(dx: v.dx * cos(rotation) - v.dy * sin(rotation),
                        dy: v.dx * sin(rotation) + v.dy * cos(rotation))
    }
}

// MARK: - Geometry

public enum ConnectorGeometry {
    /// Distance a bound elbow leaves its target before turning
    public static let elbowStub: CGFloat = 24

    public static func rotate(_ p: CGPoint, around c: CGPoint, by angle: CGFloat) -> CGPoint {
        let dx = p.x - c.x, dy = p.y - c.y
        return CGPoint(x: c.x + dx * cos(angle) - dy * sin(angle),
                       y: c.y + dx * sin(angle) + dy * cos(angle))
    }

    /// Route a line.
    /// - Parameters:
    ///   - startDir, endDir: outward directions of bound ends; nil for a free end.
    ///   - bendOffset: user offset of the bend handle from the start–end midpoint.
    public static func route(
        _ routing: LineRouting,
        from s: CGPoint,
        to e: CGPoint,
        startDir: CGVector?,
        endDir: CGVector?,
        bendOffset: CGPoint?
    ) -> [RouteSegment] {
        switch routing {
        case .straight:
            return [.line(s, e)]
        case .curved:
            return [curve(from: s, to: e, startDir: startDir, endDir: endDir, bendOffset: bendOffset)]
        case .elbow:
            let pts = elbowPoints(from: s, to: e, startDir: startDir, endDir: endDir, bendOffset: bendOffset)
            return zip(pts, pts.dropFirst()).map { .line($0, $1) }
        }
    }

    // MARK: Curve

    static func curve(
        from s: CGPoint, to e: CGPoint,
        startDir: CGVector?, endDir: CGVector?,
        bendOffset: CGPoint?
    ) -> RouteSegment {
        let mid = CGPoint(x: (s.x + e.x) / 2, y: (s.y + e.y) / 2)
        let length = hypot(e.x - s.x, e.y - s.y)

        // A dragged bend handle, or two free ends: a quadratic arc through mid + offset
        if bendOffset != nil || (startDir == nil && endDir == nil) {
            let offset = bendOffset ?? defaultBulge(from: s, to: e)
            let q = CGPoint(x: mid.x + 2 * offset.x, y: mid.y + 2 * offset.y)
            return .cubic(
                s,
                CGPoint(x: s.x + (q.x - s.x) * 2 / 3, y: s.y + (q.y - s.y) * 2 / 3),
                CGPoint(x: e.x + (q.x - e.x) * 2 / 3, y: e.y + (q.y - e.y) * 2 / 3),
                e
            )
        }

        // At least one bound end: leave each bound side along its normal
        let k = max(40, length * 0.4)
        let c1: CGPoint
        let c2: CGPoint
        if let d = startDir {
            c1 = CGPoint(x: s.x + d.dx * k, y: s.y + d.dy * k)
        } else {
            c1 = CGPoint(x: s.x + (mid.x - s.x) * 0.5, y: s.y + (mid.y - s.y) * 0.5)
        }
        if let d = endDir {
            c2 = CGPoint(x: e.x + d.dx * k, y: e.y + d.dy * k)
        } else {
            // Free end: aim back at the start's control point so the curve still bends
            c2 = CGPoint(x: e.x + (c1.x - e.x) * 0.5, y: e.y + (c1.y - e.y) * 0.5)
        }
        return .cubic(s, c1, c2, e)
    }

    /// Default sideways bulge for a free curve: a quarter of its length, to the left of travel.
    static func defaultBulge(from s: CGPoint, to e: CGPoint) -> CGPoint {
        let dx = e.x - s.x, dy = e.y - s.y
        let length = hypot(dx, dy)
        guard length > 0 else { return .zero }
        let amount = length * 0.25
        return CGPoint(x: dy / length * amount, y: -dx / length * amount)
    }

    // MARK: Elbow

    /// Corner points of an orthogonal route, start and end included.
    static func elbowPoints(
        from s: CGPoint, to e: CGPoint,
        startDir: CGVector?, endDir: CGVector?,
        bendOffset: CGPoint?
    ) -> [CGPoint] {
        let dx = e.x - s.x, dy = e.y - s.y
        let horizontalFirst = abs(dx) >= abs(dy)

        // Free ends: travel along the dominant axis, arriving head-on
        let dS = axis(startDir) ?? (horizontalFirst
            ? CGVector(dx: dx >= 0 ? 1 : -1, dy: 0)
            : CGVector(dx: 0, dy: dy >= 0 ? 1 : -1))
        let dE = axis(endDir) ?? (dS.dx != 0
            ? CGVector(dx: dx >= 0 ? -1 : 1, dy: 0)
            : CGVector(dx: 0, dy: dy >= 0 ? -1 : 1))

        let stubS = startDir == nil ? 0 : elbowStub
        let stubE = endDir == nil ? 0 : elbowStub
        let p1 = CGPoint(x: s.x + dS.dx * stubS, y: s.y + dS.dy * stubS)
        let p2 = CGPoint(x: e.x + dE.dx * stubE, y: e.y + dE.dy * stubE)
        let offset = bendOffset ?? .zero
        let mid = CGPoint(x: (s.x + e.x) / 2, y: (s.y + e.y) / 2)

        var pts: [CGPoint] = [s, p1]
        let startHorizontal = dS.dx != 0
        let endHorizontal = dE.dx != 0

        switch (startHorizontal, endHorizontal) {
        case (true, true):
            let facing = dS.dx != dE.dx
            let ahead = (p2.x - p1.x) * dS.dx >= 0
            if facing && ahead {
                // Z: across, down, across
                let x = mid.x + offset.x
                pts += [CGPoint(x: x, y: p1.y), CGPoint(x: x, y: p2.y)]
            } else if facing {
                // Ends point past each other: S through a horizontal middle
                let y = (p1.y + p2.y) / 2 + offset.y
                pts += [CGPoint(x: p1.x, y: y), CGPoint(x: p2.x, y: y)]
            } else {
                // Same direction: U around the further one
                let x = (dS.dx > 0 ? max(p1.x, p2.x) : min(p1.x, p2.x)) + offset.x
                pts += [CGPoint(x: x, y: p1.y), CGPoint(x: x, y: p2.y)]
            }
        case (false, false):
            let facing = dS.dy != dE.dy
            let ahead = (p2.y - p1.y) * dS.dy >= 0
            if facing && ahead {
                let y = mid.y + offset.y
                pts += [CGPoint(x: p1.x, y: y), CGPoint(x: p2.x, y: y)]
            } else if facing {
                let x = (p1.x + p2.x) / 2 + offset.x
                pts += [CGPoint(x: x, y: p1.y), CGPoint(x: x, y: p2.y)]
            } else {
                let y = (dS.dy > 0 ? max(p1.y, p2.y) : min(p1.y, p2.y)) + offset.y
                pts += [CGPoint(x: p1.x, y: y), CGPoint(x: p2.x, y: y)]
            }
        case (true, false):
            // L: one corner, preferring the one both ends can reach going forward
            let corner = CGPoint(x: p2.x, y: p1.y)
            let ok = (corner.x - p1.x) * dS.dx >= 0 && (corner.y - p2.y) * dE.dy >= 0
            pts.append(ok ? corner : CGPoint(x: p1.x, y: p2.y))
        case (false, true):
            let corner = CGPoint(x: p1.x, y: p2.y)
            let ok = (corner.y - p1.y) * dS.dy >= 0 && (corner.x - p2.x) * dE.dx >= 0
            pts.append(ok ? corner : CGPoint(x: p2.x, y: p1.y))
        }

        pts += [p2, e]
        return simplify(pts)
    }

    /// Snap a direction to the nearest axis.
    static func axis(_ v: CGVector?) -> CGVector? {
        guard let v else { return nil }
        if abs(v.dx) >= abs(v.dy) { return CGVector(dx: v.dx >= 0 ? 1 : -1, dy: 0) }
        return CGVector(dx: 0, dy: v.dy >= 0 ? 1 : -1)
    }

    /// Drop repeated points and middle points of straight runs.
    static func simplify(_ pts: [CGPoint]) -> [CGPoint] {
        var out: [CGPoint] = []
        for p in pts {
            if let last = out.last, hypot(p.x - last.x, p.y - last.y) < 0.5 { continue }
            if out.count >= 2 {
                let a = out[out.count - 2], b = out[out.count - 1]
                let cross = (b.x - a.x) * (p.y - b.y) - (b.y - a.y) * (p.x - b.x)
                let dot = (b.x - a.x) * (p.x - b.x) + (b.y - a.y) * (p.y - b.y)
                if abs(cross) < 0.01 && dot >= 0 { out[out.count - 1] = p; continue }
            }
            out.append(p)
        }
        if out.count == 1 { out.append(out[0]) }
        return out
    }

    // MARK: Sampling

    /// Flatten segments into a polyline.
    public static func polyline(_ segments: [RouteSegment], samplesPerCurve: Int = 24) -> [CGPoint] {
        var pts: [CGPoint] = []
        for seg in segments {
            switch seg {
            case let .line(a, b):
                if pts.last != a { pts.append(a) }
                pts.append(b)
            case .cubic:
                let start = pts.isEmpty ? 0 : 1
                for i in start...samplesPerCurve {
                    pts.append(seg.point(at: CGFloat(i) / CGFloat(samplesPerCurve)))
                }
            }
        }
        return pts
    }

    /// Point halfway along a polyline by length.
    public static func midpoint(of pts: [CGPoint]) -> CGPoint {
        guard pts.count > 1 else { return pts.first ?? .zero }
        let lengths = zip(pts, pts.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        var remaining = lengths.reduce(0, +) / 2
        for (i, len) in lengths.enumerated() {
            if remaining <= len, len > 0 {
                let t = remaining / len
                return CGPoint(x: pts[i].x + (pts[i + 1].x - pts[i].x) * t,
                               y: pts[i].y + (pts[i + 1].y - pts[i].y) * t)
            }
            remaining -= len
        }
        return pts.last!
    }

    public static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSq = dx * dx + dy * dy
        guard lengthSq > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSq))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}
