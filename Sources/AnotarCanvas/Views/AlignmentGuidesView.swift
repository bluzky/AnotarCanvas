//
//  AlignmentGuidesView.swift
//  AnotarCanvas
//
//  Draws smart alignment guides in screen space, so lines stay 1pt at any zoom.
//

import SwiftUI

struct AlignmentGuidesView: View {
    let guides: [AlignmentGuide]
    let viewport: ViewportState

    static let color = Color(red: 1.0, green: 0.2, blue: 0.55)

    var body: some View {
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
        }
        .stroke(Self.color, lineWidth: 1)
        .allowsHitTesting(false)
    }
}
