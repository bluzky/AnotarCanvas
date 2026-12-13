//
//  LineTool.swift
//  AnotarCanvas
//

import SwiftUI
import AppKit

public extension DrawingTool {
    public static let line = DrawingTool(id: "line")
}

/// Tool for creating lines via drag-to-create gesture.
/// Supports shift+drag for 15-degree angle snapping.
public struct LineTool: CanvasTool {
    public let toolType: DrawingTool = .line

    public let name: String = "Line"
    public let category: ToolCategory = .drawing
    public var snapsToGuides: Bool { true }
    public let cursor: NSCursor = .crosshair

    /// Line supports stroke and label text
    public var capabilities: Set<ToolCapability> {
        [.stroke, .labelText]
    }

    public init() {}

    // MARK: - Manifest

    public static let manifest = ToolManifest(
        tool: LineTool(),
        discriminator: "line",
        interactiveView: { obj, isSelected, vm in
            AnyView(LineObjectView(object: obj, isSelected: isSelected, viewModel: vm))
        },
        exportView: { obj in
            AnyView(ExportLineObjectView(object: obj))
        }
    )

    public func renderPreview(
        start: CGPoint,
        current: CGPoint,
        viewModel: CanvasViewModel
    ) -> AnyView {
        let shiftHeld = NSEvent.modifierFlags.contains(.shift)
        let end = shiftHeld ? constrainLineToAngle(from: start, to: current) : current

        guard let line = makeLine(from: start, to: end, viewModel: viewModel) else {
            return AnyView(EmptyView())
        }
        let mockLine = viewModel.connect(line, allowBinding: connectorBindingAllowed).0

        return AnyView(
            LineObjectView(object: mockLine, isSelected: false, viewModel: viewModel)
        )
    }

    public func handleDragChanged(
        start: CGPoint,
        current: CGPoint,
        viewModel: CanvasViewModel
    ) {
        if viewModel.dragStartPoint == nil {
            viewModel.dragStartPoint = start
        }
        viewModel.currentDragPoint = current

        // Outline the object the end would attach to
        let shiftHeld = NSEvent.modifierFlags.contains(.shift)
        let end = shiftHeld ? constrainLineToAngle(from: start, to: current) : current
        let endTarget = makeLine(from: start, to: end, viewModel: viewModel).flatMap {
            viewModel.connect($0, allowBinding: connectorBindingAllowed).endTarget
        }
        viewModel.setConnectorHighlight(endTarget)
    }

    public func handleDragEnded(
        start: CGPoint,
        end: CGPoint,
        viewModel: CanvasViewModel,
        shiftHeld: Bool
    ) {
        let finalEnd = shiftHeld ? constrainLineToAngle(from: start, to: end) : end
        guard let line = makeLine(from: start, to: finalEnd, viewModel: viewModel) else { return }
        viewModel.addObject(viewModel.connect(line, allowBinding: connectorBindingAllowed).0)
        viewModel.setConnectorHighlight(nil)
    }

    // MARK: - Private Helpers

    private func makeLine(
        from start: CGPoint,
        to end: CGPoint,
        viewModel: CanvasViewModel
    ) -> LineObject? {
        let length = hypot(end.x - start.x, end.y - start.y)
        guard length > 3 else { return nil }

        // Get stored tool attributes
        let attrs = viewModel.currentToolAttributes

        let strokeColor = attrs["strokeColor"] as? Color ?? .black
        let strokeWidth = attrs["strokeWidth"] as? CGFloat ?? 2.0
        let strokeStyle = attrs["strokeStyle"] as? StrokeStyleType ?? .solid

        let customAttrs = attrs[ObjectAttributes.customAttributes] as? [String: Any] ?? [:]
        let routing = (customAttrs[ArrowTool.CustomAttr.routing] as? String).flatMap(LineRouting.init(rawValue:)) ?? .straight

        return LineObject(
            startPoint: start,
            endPoint: end,
            strokeColor: strokeColor,
            strokeWidth: strokeWidth,
            strokeStyle: strokeStyle,
            routing: routing
        )
    }
}
