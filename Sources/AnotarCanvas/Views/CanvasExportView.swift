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
    private let arrowHeadLength: CGFloat = 14

    var body: some View {
        ZStack {
            // Line stroke (shortened if arrowheads are filled/circle/diamond)
            Path { path in
                let (adjustedStart, adjustedEnd) = adjustedLineEndpoints()
                path.move(to: adjustedStart)
                path.addLine(to: adjustedEnd)
            }
            .stroke(object.strokeColor, style: object.swiftUIStrokeStyle)

            // Start arrowhead
            arrowHeadView(
                at: object.startPoint,
                pointing: atan2(object.startPoint.y - object.endPoint.y,
                                object.startPoint.x - object.endPoint.x),
                style: object.startArrowHead
            )

            // End arrowhead
            arrowHeadView(
                at: object.endPoint,
                pointing: atan2(object.endPoint.y - object.startPoint.y,
                                object.endPoint.x - object.startPoint.x),
                style: object.endArrowHead
            )

            if !object.label.isEmpty {
                Text(object.label)
                    .font(object.labelAttributes.font)
                    .foregroundColor(object.labelAttributes.color)
                    .position(object.midPoint)
            }
        }
    }

    /// Calculate adjusted line endpoints to prevent line from extending through filled arrowheads
    private func adjustedLineEndpoints() -> (CGPoint, CGPoint) {
        var adjustedStart = object.startPoint
        var adjustedEnd = object.endPoint

        // Calculate angle from start to end
        let angleToEnd = atan2(object.endPoint.y - object.startPoint.y,
                               object.endPoint.x - object.startPoint.x)

        // Shorten start point if start arrowhead is filled/circle/diamond
        if needsLineShortening(style: object.startArrowHead) {
            let shortenBy = arrowHeadShorteningDistance(style: object.startArrowHead)
            adjustedStart = CGPoint(
                x: object.startPoint.x + shortenBy * cos(angleToEnd),
                y: object.startPoint.y + shortenBy * sin(angleToEnd)
            )
        }

        // Shorten end point if end arrowhead is filled/circle/diamond
        if needsLineShortening(style: object.endArrowHead) {
            let shortenBy = arrowHeadShorteningDistance(style: object.endArrowHead)
            adjustedEnd = CGPoint(
                x: object.endPoint.x - shortenBy * cos(angleToEnd),
                y: object.endPoint.y - shortenBy * sin(angleToEnd)
            )
        }

        return (adjustedStart, adjustedEnd)
    }

    /// Check if arrowhead style requires line shortening
    private func needsLineShortening(style: ArrowHead) -> Bool {
        switch style {
        case .filled, .circle, .diamond:
            return true
        case .none, .open:
            return false
        }
    }

    /// Get the distance to shorten the line for different arrowhead styles
    private func arrowHeadShorteningDistance(style: ArrowHead) -> CGFloat {
        switch style {
        case .filled:
            // Shorten by the height of the filled triangle
            // Height = arrowHeadLength * cos(30°) ≈ arrowHeadLength * 0.866
            return arrowHeadLength * 0.866
        case .circle:
            // Shorten by the radius
            return arrowHeadLength / 2
        case .diamond:
            // Shorten by half the length so line stops at the center of the diamond
            // Diamond extends arrowHeadLength behind tip, so we shorten by half
            return arrowHeadLength / 2
        default:
            return 0
        }
    }

    @ViewBuilder
    private func arrowHeadView(at tip: CGPoint, pointing angle: CGFloat, style: ArrowHead) -> some View {
        switch style {
        case .none:
            EmptyView()

        case .filled:
            Path { path in
                path.move(to: tip)
                path.addLine(to: CGPoint(
                    x: tip.x - arrowHeadLength * cos(angle - .pi / 6),
                    y: tip.y - arrowHeadLength * sin(angle - .pi / 6)
                ))
                path.addLine(to: CGPoint(
                    x: tip.x - arrowHeadLength * cos(angle + .pi / 6),
                    y: tip.y - arrowHeadLength * sin(angle + .pi / 6)
                ))
                path.closeSubpath()
            }
            .fill(object.strokeColor)

        case .open:
            Path { path in
                path.move(to: CGPoint(
                    x: tip.x - arrowHeadLength * cos(angle - .pi / 6),
                    y: tip.y - arrowHeadLength * sin(angle - .pi / 6)
                ))
                path.addLine(to: tip)
                path.addLine(to: CGPoint(
                    x: tip.x - arrowHeadLength * cos(angle + .pi / 6),
                    y: tip.y - arrowHeadLength * sin(angle + .pi / 6)
                ))
            }
            .stroke(object.strokeColor, lineWidth: object.strokeWidth)

        case .circle:
            // Draw a filled circle centered one radius behind the tip
            let radius = arrowHeadLength / 2
            let cx = tip.x - radius * cos(angle)
            let cy = tip.y - radius * sin(angle)
            Circle()
                .fill(object.strokeColor)
                .frame(width: radius * 2, height: radius * 2)
                .position(x: cx, y: cy)

        case .diamond:
            // Diamond with tip at arrow point, center at half-length back, back point at full length
            let half = arrowHeadLength / 2
            let centerX = tip.x - half * cos(angle)
            let centerY = tip.y - half * sin(angle)
            Path { path in
                // Front tip (at the arrow point)
                path.move(to: tip)
                // Left side point (perpendicular at diamond center)
                path.addLine(to: CGPoint(
                    x: centerX - half * cos(angle - .pi / 2),
                    y: centerY - half * sin(angle - .pi / 2)
                ))
                // Back point (full arrowHeadLength behind tip)
                path.addLine(to: CGPoint(
                    x: tip.x - arrowHeadLength * cos(angle),
                    y: tip.y - arrowHeadLength * sin(angle)
                ))
                // Right side point (perpendicular at diamond center)
                path.addLine(to: CGPoint(
                    x: centerX - half * cos(angle + .pi / 2),
                    y: centerY - half * sin(angle + .pi / 2)
                ))
                path.closeSubpath()
            }
            .fill(object.strokeColor)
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
