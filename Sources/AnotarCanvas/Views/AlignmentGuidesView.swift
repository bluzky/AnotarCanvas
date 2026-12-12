//
//  AlignmentGuidesView.swift
//  AnotarCanvas
//
//  Draws smart alignment guides and equal-spacing markers in screen space,
//  so lines stay 1pt at any zoom.
//

import SwiftUI

struct AlignmentGuidesView: View {
    let guides: [AlignmentGuide]
    let spacings: [SpacingGuide]
    let viewport: ViewportState

    static let color = Color(red: 1.0, green: 0.2, blue: 0.55)
    /// Half-length of the end ticks on spacing markers, in screen points.
    private static let tickSize: CGFloat = 4

    var body: some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                for guide in guides {
                    let (a, b): (CGPoint, CGPoint) = switch guide.axis {
                    case .vertical:
                        (CGPoint(x: guide.position, y: guide.start), CGPoint(x: guide.position, y: guide.end))
                    case .horizontal:
                        (CGPoint(x: guide.start, y: guide.position), CGPoint(x: guide.end, y: guide.position))
                    }
                    path.move(to: viewport.canvasToScreen(a))
                    path.addLine(to: viewport.canvasToScreen(b))
                }
                for spacing in spacings {
                    addMarker(spacing, to: &path)
                }
            }
            .stroke(Self.color, lineWidth: 1)

            ForEach(Array(spacings.enumerated()), id: \.offset) { _, spacing in
                label(for: spacing)
            }
        }
        .allowsHitTesting(false)
    }

    private func endpoints(_ spacing: SpacingGuide) -> (CGPoint, CGPoint) {
        let (a, b): (CGPoint, CGPoint) = switch spacing.direction {
        case .horizontal:
            (CGPoint(x: spacing.start, y: spacing.position), CGPoint(x: spacing.end, y: spacing.position))
        case .vertical:
            (CGPoint(x: spacing.position, y: spacing.start), CGPoint(x: spacing.position, y: spacing.end))
        }
        return (viewport.canvasToScreen(a), viewport.canvasToScreen(b))
    }

    /// A line across the gap with a tick at each end.
    private func addMarker(_ spacing: SpacingGuide, to path: inout Path) {
        let (a, b) = endpoints(spacing)
        path.move(to: a)
        path.addLine(to: b)
        let tick = Self.tickSize
        for point in [a, b] {
            switch spacing.direction {
            case .horizontal:
                path.move(to: CGPoint(x: point.x, y: point.y - tick))
                path.addLine(to: CGPoint(x: point.x, y: point.y + tick))
            case .vertical:
                path.move(to: CGPoint(x: point.x - tick, y: point.y))
                path.addLine(to: CGPoint(x: point.x + tick, y: point.y))
            }
        }
    }

    /// The gap's size in canvas units, in a pill at the middle of the marker.
    private func label(for spacing: SpacingGuide) -> some View {
        let (a, b) = endpoints(spacing)
        return Text("\(Int(spacing.distance.rounded()))")
            .font(.system(size: 10, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(Capsule().fill(Self.color))
            .fixedSize()
            .position(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }
}
