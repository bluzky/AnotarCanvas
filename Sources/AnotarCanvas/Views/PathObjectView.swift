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
        ZStack {
            if object.isClosed {
                local.fill(object.fillColor.opacity(object.fillOpacity))
            }
            if object.hasStroke {
                local.stroke(object.strokeColor, style: object.swiftUIStrokeStyle)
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
