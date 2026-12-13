//
//  CanvasExportView.swift
//  AnotarCanvas
//
//  A headless SwiftUI view used exclusively for off-screen rendering during export.
//  Renders all canvas objects without grid, selection UI, or interactive elements.
//

import SwiftUI

struct CanvasExportView: View {
    let objects: [AnyCanvasObject]
    let viewport: ViewportState

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.white

            ZStack(alignment: .topLeading) {
                ForEach(objects) { obj in
                    CanvasObjectExportView(object: obj)
                }
            }
            .scaleEffect(viewport.scale, anchor: .topLeading)
            .offset(x: viewport.offset.x, y: viewport.offset.y)
        }
    }
}

/// Dispatches export rendering for any AnyCanvasObject via the ObjectViewRegistry.
private struct CanvasObjectExportView: View {
    let object: AnyCanvasObject

    var body: some View {
        ObjectViewRegistry.exportView(for: object)
    }
}

// MARK: - Image

struct ExportImageObjectView: View {
    let object: ImageObject

    var body: some View {
        if let nsImage = object.nsImage {
            Image(nsImage: nsImage)
                .resizable()
                .frame(width: object.size.width, height: object.size.height)
                .rotationEffect(.radians(object.rotation))
                .position(
                    x: object.position.x + object.size.width / 2,
                    y: object.position.y + object.size.height / 2
                )
        }
    }
}

// MARK: - Shape

struct ExportShapeObjectView: View {
    let object: ShapeObject

    private var effectiveHeight: CGFloat {
        if object.autoResizeHeight && !object.text.isEmpty {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: object.textAttributes.nsFont
            ]
            let attributed = NSAttributedString(string: object.text, attributes: attributes)
            let bounds = attributed.boundingRect(
                with: NSSize(width: object.size.width - 32, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            )
            return max(object.size.height, ceil(bounds.height) + 24)
        }
        return object.size.height
    }

    var body: some View {
        ZStack {
            let height = effectiveHeight
            let shapeRect = CGRect(origin: .zero, size: CGSize(width: object.size.width, height: height))
            object.path(in: shapeRect)
                .fill(object.fillColor.opacity(object.fillOpacity))
                .frame(width: object.size.width, height: height)
            // Width 0 means no outline (Core Graphics would draw a hairline)
            if object.hasStroke {
                object.path(in: shapeRect)
                    .stroke(object.strokeColor, style: object.swiftUIStrokeStyle)
                    .frame(width: object.size.width, height: height)
            }

            if !object.text.isEmpty {
                Text(object.text)
                    .font(object.textAttributes.font)
                    .foregroundColor(object.textAttributes.color)
                    .multilineTextAlignment(.center)
                    .lineLimit(nil)
                    .frame(width: object.size.width - 16)
                    .padding(8)
            }
        }
        .rotationEffect(.radians(object.rotation))
        .position(
            x: object.position.x + object.size.width / 2,
            y: object.position.y + effectiveHeight / 2
        )
    }
}

// MARK: - Line

struct ExportLineObjectView: View {
    let object: LineObject

    var body: some View {
        ZStack {
            LineRendering.strokePath(for: object)
                .stroke(object.strokeColor, style: object.swiftUIStrokeStyle)

            ArrowHeadView(tip: object.startPoint, angle: object.startTangent, style: object.startArrowHead,
                          color: object.strokeColor, lineWidth: object.strokeWidth)
            ArrowHeadView(tip: object.endPoint, angle: object.endTangent, style: object.endArrowHead,
                          color: object.strokeColor, lineWidth: object.strokeWidth)

            if !object.label.isEmpty {
                Text(object.label)
                    .font(object.labelAttributes.font)
                    .foregroundColor(object.labelAttributes.color)
                    .position(object.labelCenter)
            }
        }
    }
}

// MARK: - Text

struct ExportTextObjectView: View {
    let object: TextObject

    var body: some View {
        Text(object.text.isEmpty ? "" : object.text)
            .font(object.textAttributes.font)
            .foregroundColor(object.color)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(object.textAttributes.background ?? Color.clear)
            )
            .rotationEffect(.radians(object.rotation))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .offset(x: object.position.x, y: object.position.y)
    }
}
