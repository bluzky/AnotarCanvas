//
//  ArrowTool.swift
//  AnotarCanvas
//

import SwiftUI
import AppKit

public extension DrawingTool {
    public static let arrow = DrawingTool(id: "arrow")
}

/// Tool for creating arrows via drag-to-create gesture.
/// Renders preview with arrowhead; creates LineObject with customizable arrowhead styles.
public struct ArrowTool: CanvasTool {
    public let toolType: DrawingTool = .arrow

    public let name: String = "Arrow"
    public let category: ToolCategory = .drawing
    public var snapsToGuides: Bool { true }
    public let cursor: NSCursor = .crosshair

    /// Arrow supports stroke, label text, and arrowhead controls
    public var capabilities: Set<ToolCapability> {
        [.stroke, .labelText, .arrowheads]
    }

    public init() {}

    // MARK: - Custom Attribute Keys
    // Tool-specific attribute keys (pure strings for extensibility)
    public enum CustomAttr {
        public static let startArrowHead = "startArrowHead"
        public static let endArrowHead = "endArrowHead"
        public static let routing = "routing"
    }

    // MARK: - Note
    // ArrowTool produces LineObject — the same type as LineTool.
    // It is registered directly via ToolRegistry.register(_: any CanvasTool);
    // LineTool.manifest covers the shared LineObject view and codable registrations.

    public func renderPreview(
        start: CGPoint,
        current: CGPoint,
        viewModel: CanvasViewModel
    ) -> AnyView {
        let shiftHeld = NSEvent.modifierFlags.contains(.shift)
        let end = shiftHeld ? constrainLineToAngle(from: start, to: current) : current

        guard let arrow = makeArrow(from: start, to: end, viewModel: viewModel) else {
            return AnyView(EmptyView())
        }
        let mockArrow = viewModel.connect(arrow, allowBinding: connectorBindingAllowed).0

        return AnyView(
            LineObjectView(object: mockArrow, isSelected: false, viewModel: viewModel)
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
        let endTarget = makeArrow(from: start, to: end, viewModel: viewModel).flatMap {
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
        guard let arrow = makeArrow(from: start, to: finalEnd, viewModel: viewModel) else { return }
        viewModel.addObject(viewModel.connect(arrow, allowBinding: connectorBindingAllowed).0)
        viewModel.setConnectorHighlight(nil)
    }

    // MARK: - Private Helpers

    private func makeArrow(
        from start: CGPoint,
        to end: CGPoint,
        viewModel: CanvasViewModel
    ) -> LineObject? {
        let length = hypot(end.x - start.x, end.y - start.y)
        guard length > 3 else { return nil }

        // Get stored tool attributes
        let attrs = viewModel.currentToolAttributes

        // Standard attributes
        let strokeColor = attrs[ObjectAttributes.strokeColor] as? Color ?? .black
        let strokeWidth = attrs[ObjectAttributes.strokeWidth] as? CGFloat ?? 2.0
        let strokeStyle = attrs[ObjectAttributes.strokeStyle] as? StrokeStyleType ?? .solid

        // Custom attributes from customAttributes namespace
        let customAttrs = attrs[ObjectAttributes.customAttributes] as? [String: Any] ?? [:]

        let startArrow: ArrowHead
        if let rawValue = customAttrs[CustomAttr.startArrowHead] as? String {
            startArrow = ArrowHead(rawValue: rawValue) ?? .none
        } else {
            startArrow = .none
        }

        let endArrow: ArrowHead
        if let rawValue = customAttrs[CustomAttr.endArrowHead] as? String {
            endArrow = ArrowHead(rawValue: rawValue) ?? .open
        } else {
            endArrow = .open
        }

        let routing = (customAttrs[CustomAttr.routing] as? String).flatMap(LineRouting.init(rawValue:)) ?? .straight

        return LineObject(
            startPoint: start,
            endPoint: end,
            strokeColor: strokeColor,
            strokeWidth: strokeWidth,
            strokeStyle: strokeStyle,
            startArrowHead: startArrow,
            endArrowHead: endArrow,
            routing: routing
        )
    }
}
