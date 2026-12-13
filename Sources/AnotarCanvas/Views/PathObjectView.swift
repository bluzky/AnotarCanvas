//
//  PathObjectView.swift
//  AnotarCanvas
//

import SwiftUI

/// Path drawn in local coordinates inside a frame that includes the stroke
/// overhang, so rotation pivots around the visual center (as PencilObjectView).
private struct PathShapeContent: View {
    let object: PathObject

    var body: some View {
        let pad = object.strokeWidth / 2
        let frameSize = CGSize(
            width: max(object.size.width + object.strokeWidth, object.strokeWidth),
            height: max(object.size.height + object.strokeWidth, object.strokeWidth)
        )
        let local = object.localPath().offsetBy(dx: pad, dy: pad)
        // Where canvas points land inside this frame (boundingBox already includes the pad)
        let origin = object.boundingBox().origin
        let toLocal = { (p: CGPoint) in CGPoint(x: p.x - origin.x, y: p.y - origin.y) }
        ZStack {
            if object.isClosed {
                local.fill(object.fillColor.opacity(object.fillOpacity))
            }
            if object.hasStroke {
                if object.showsArrowHeads {
                    // Stroke pulled back under solid heads, then the heads
                    let nodes = object.nodesShortenedForArrowHeads(
                        start: LineRendering.shortening(for: object.startArrowHead),
                        end: LineRendering.shortening(for: object.endArrowHead)
                    )
                    PathObject.buildPath(nodes: nodes.map { $0.mapped(toLocal) }, closed: false)
                        .stroke(object.strokeColor, style: object.swiftUIStrokeStyle)
                    ArrowHeadView(tip: toLocal(object.nodes[0].point), angle: object.startTangent,
                                  style: object.startArrowHead, color: object.strokeColor, lineWidth: object.strokeWidth)
                    ArrowHeadView(tip: toLocal(object.nodes[object.nodes.count - 1].point), angle: object.endTangent,
                                  style: object.endArrowHead, color: object.strokeColor, lineWidth: object.strokeWidth)
                } else {
                    local.stroke(object.strokeColor, style: object.swiftUIStrokeStyle)
                }
            }
        }
        .frame(width: frameSize.width, height: frameSize.height)
    }
}

struct PathObjectView: View {
    let object: PathObject
    let isSelected: Bool
    @ObservedObject var viewModel: CanvasViewModel

    var body: some View {
        let bbox = object.boundingBox()
        PathShapeContent(object: object)
            .rotationEffect(.radians(object.rotation))
            .position(x: bbox.midX, y: bbox.midY)
    }
}

// MARK: - Export View

struct ExportPathObjectView: View {
    let object: PathObject

    var body: some View {
        let bbox = object.boundingBox()
        PathShapeContent(object: object)
            .rotationEffect(.radians(object.rotation))
            .position(x: bbox.midX, y: bbox.midY)
    }
}
