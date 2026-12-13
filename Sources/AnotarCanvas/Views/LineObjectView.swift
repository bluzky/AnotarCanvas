//
//  LineObjectView.swift
//  AnotarCanvas
//

import SwiftUI

struct LineObjectView: View {
    let object: LineObject
    let isSelected: Bool
    @ObservedObject var viewModel: CanvasViewModel

    var body: some View {
        ZStack {
            // Routed stroke (shortened under solid arrowheads)
            LineRendering.strokePath(for: object)
                .stroke(object.strokeColor, style: object.swiftUIStrokeStyle)

            ArrowHeadView(tip: object.startPoint, angle: object.startTangent, style: object.startArrowHead,
                          color: object.strokeColor, lineWidth: object.strokeWidth)
            ArrowHeadView(tip: object.endPoint, angle: object.endTangent, style: object.endArrowHead,
                          color: object.strokeColor, lineWidth: object.strokeWidth)

            // Label at midpoint
            if object.isEditing {
                // Editable label with auto-growing, multi-line support
                AutoGrowingTextView(
                    text: labelBinding,
                    fontSize: object.labelAttributes.fontSize,
                    fontFamily: object.labelAttributes.fontFamily,
                    textColor: object.labelAttributes.color,
                    alignment: .center,
                    onFocus: { },
                    onSizeChange: { _ in },
                    scale: 1.0,
                    onEscape: {
                        viewModel.updateObject(withId: object.id, as: LineObject.self) { line in
                            line.isEditing = false
                        }
                    },
                    maxWidth: labelMaxWidth
                )
                .fixedSize()
                .background(Color.white.opacity(0.95))
                .cornerRadius(LabelConstants.cornerRadius)
                .overlay(
                    RoundedRectangle(cornerRadius: LabelConstants.cornerRadius)
                        .stroke(Color.blue.opacity(0.3), lineWidth: 2.0)
                )
                .rotationEffect(labelAngle)
                .position(object.labelCenter)
            } else if !object.label.isEmpty {
                // Display label with background for readability on busy canvases
                Text(object.label)
                    .font(object.labelAttributes.font)
                    .foregroundColor(object.labelAttributes.color)
                    .multilineTextAlignment(.center)
                    .lineLimit(nil)
                    .frame(maxWidth: labelMaxWidth, alignment: .center)
                    .padding(.horizontal, LabelConstants.horizontalPadding / 2)
                    .padding(.vertical, LabelConstants.verticalPadding / 2)
                    .fixedSize()
                    .background(
                        RoundedRectangle(cornerRadius: LabelConstants.cornerRadius)
                            .fill(.white.opacity(LabelConstants.backgroundOpacity))
                    )
                    .rotationEffect(labelAngle)
                    .position(object.labelCenter)
            }

            // Selection indicators (control point handles)
            if isSelected {
                endpointHandle(at: object.startPoint, bound: object.startBinding != nil)

                endpointHandle(at: object.endPoint, bound: object.endBinding != nil)

                // Bend handle for curves and elbows
                if let bend = object.bendHandlePoint {
                    Circle()
                        .fill(Color.accentColor)
                        .stroke(Color.white, lineWidth: 1.5)
                        .frame(width: 8, height: 8)
                        .position(bend)
                }
            }
        }
    }

    /// Max width for the label, based on line length with some padding reserved
    private var labelMaxWidth: CGFloat {
        max(40, object.length - 20)
    }

    /// An endpoint handle; a bound end is drawn as a filled dot
    private func endpointHandle(at point: CGPoint, bound: Bool) -> some View {
        Circle()
            .fill(bound ? Color.accentColor : Color.white)
            .stroke(Color.accentColor, lineWidth: 1.5)
            .frame(width: 8, height: 8)
            .position(point)
    }

    /// Line angle adjusted so label text is always readable (never upside-down).
    /// Curves and elbows keep their label level.
    private var labelAngle: Angle {
        guard object.routing == .straight else { return .zero }
        var a = object.angle
        // Flip if text would be upside-down (pointing left)
        if a > .pi / 2 { a -= .pi }
        else if a < -.pi / 2 { a += .pi }
        return .radians(a)
    }

    private var labelBinding: Binding<String> {
        Binding(
            get: { object.label },
            set: { newValue in
                viewModel.updateObject(withId: object.id, as: LineObject.self) { $0.label = newValue }
            }
        )
    }
}
