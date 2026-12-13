//
//  CanvasView.swift
//  AnotarCanvas
//
//  Created by Flex on 12/11/25.
//

import SwiftUI

// MARK: - Interaction Constants

private enum InteractionConstants {
    static let hitTestThreshold: CGFloat = 8
    static let labelHitTestThreshold: CGFloat = 12
    static let doubleClickTime: TimeInterval = 0.3
    static let doubleClickDistance: CGFloat = 10
    static let dragStartThreshold: CGFloat = 5
    /// Smart guide snap distance, in screen points.
    static let snapThreshold: CGFloat = 6
}

/// A drag point after snapping, with the smart guide lines it snapped to (if any).
private struct SnappedPoint {
    var point: CGPoint
    var lineX: CGFloat?
    var lineY: CGFloat?
}

public struct CanvasView: View {
    @ObservedObject var viewModel: CanvasViewModel

    public init(viewModel: CanvasViewModel) {
        self.viewModel = viewModel
    }

    private let toolRegistry = ToolRegistry.shared
    @State private var draggedObjectId: UUID?
    @State private var lastDragLocation: CGPoint?
    @State private var lastTapTime: Date?
    @State private var lastTapLocation: CGPoint?

    // Marquee selection state
    @State private var isMarqueeSelecting: Bool = false
    @State private var marqueeStart: CGPoint?
    @State private var marqueeEnd: CGPoint?

    // Panning state (for hand tool and two-finger pan)
    @State private var isPanning: Bool = false
    @State private var lastPanLocation: CGPoint?

    // Resize handle state
    @State private var activeHandleZone: SelectionBox.HitZone?
    @State private var resizeAnchor: CGPoint?
    @State private var initialObjectFrames: [UUID: CGRect] = [:]

    // Rotation state
    @State private var initialRotation: CGFloat = 0
    @State private var rotationStartAngle: CGFloat = 0
    @State private var rotationCenter: CGPoint = .zero
    @State private var initialObjectRotations: [UUID: CGFloat] = [:]
    @State private var initialObjectPositions: [UUID: CGPoint] = [:]

    // Line control point drag state
    @State private var draggingControlPointIndex: Int?
    @State private var draggingControlPointObjectId: UUID?
    /// The line as it was when its endpoint or bend handle drag began (for undo)
    @State private var controlPointDragSnapshot: AnyCanvasObject?
    /// Selected objects as they were when a select-tool drag began. Used for undo when
    /// a move or resize detaches connector ends, which geometry-only undo can't restore.
    @State private var dragStartSnapshots: [AnyCanvasObject]?

    // Smart guide state for moves (captured at move start)
    @State private var moveStartBounds: CGRect?
    @State private var snapCandidates: [CGRect] = []
    @State private var appliedTranslation: CGSize = .zero
    // Snapped drag points for tools that opt into snapping (shapes, lines)
    @State private var drawStart: SnappedPoint?
    @State private var drawEnd: CGPoint?

    // Current hover position (screen coordinates, relative to CanvasView)
    @State private var currentHoverLocation: CGPoint?

    public var body: some View {
        GeometryReader { geometry in
            ZStack {
                // Infinite canvas background with dot grid
                if viewModel.showGrid {
                    InfiniteGridView(viewport: viewModel.viewport, dotSpacing: viewModel.gridSpacing)
                }

                // Canvas content with viewport transform
                ZStack {
                    // Render all objects in zIndex order via CanvasObjectView dispatcher
                    ForEach(viewModel.objects) { obj in
                        CanvasObjectView(
                            object: obj,
                            isSelected: viewModel.isSelected(obj.id),
                            viewModel: viewModel
                        )
                    }

                    // Multi-step tool session preview (e.g. a path being drawn)
                    if let tool = toolRegistry.tool(for: viewModel.selectedTool),
                       tool.isInProgress(viewModel: viewModel) {
                        tool.renderInProgressPreview(viewModel: viewModel)
                    }

                    // Tool drag preview (dispatched via ToolRegistry)
                    if let start = viewModel.dragStartPoint,
                       let current = viewModel.currentDragPoint,
                   let tool = toolRegistry.tool(for: viewModel.selectedTool) {
                     tool.renderPreview(
                            start: start,
                            current: current,
                            viewModel: viewModel
                        )
                    }

                    // Object a line end is about to attach to
                    if let highlight = viewModel.connectorHighlight {
                        ConnectorHighlightView(highlight: highlight, scale: viewModel.viewport.scale)
                    }

                }
                .scaleEffect(viewModel.viewport.scale, anchor: .topLeading)
                .offset(x: viewModel.viewport.offset.x, y: viewModel.viewport.offset.y)

                // Selection box overlay (rendered in screen coordinates, not affected by viewport)
                if let selectionBox = viewModel.selectionBox,
                   viewModel.selectedTool == .select,
                   !viewModel.isAnyObjectEditing,
                   !viewModel.isControlPointOnlySelection {
                    let screenBox = selectionBox.toScreen(viewport: viewModel.viewport)
                    SelectionBoxView(
                        selectionBox: screenBox,
                        viewModel: viewModel
                    )
                }

                // Marquee selection preview (not affected by viewport transform)
                if isMarqueeSelecting,
                   let start = marqueeStart,
                   let end = marqueeEnd {
                    MarqueeView(startPoint: start, currentPoint: end)
                }

                // Smart alignment guides while moving (not affected by viewport transform)
                if !viewModel.alignmentGuides.isEmpty || !viewModel.spacingGuides.isEmpty {
                    AlignmentGuidesView(
                        guides: viewModel.alignmentGuides,
                        spacings: viewModel.spacingGuides,
                        viewport: viewModel.viewport
                    )
                }
            }
            .clipped()
            .onAppear {
                viewModel.canvasSize = geometry.size
            }
            .onChange(of: geometry.size) { _, newSize in viewModel.canvasSize = newSize }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    handleDragChanged(value)
                }
                .onEnded { value in
                    handleDragEnded(value)
                }
        )
        .onScrollGesture(
            scroll: { delta in
                // Two-finger trackpad scroll to pan
                let speed = viewModel.scrollPanSpeed
                viewModel.panViewport(by: CGSize(width: delta.x * speed, height: delta.y * speed))
            },
            magnify: { magnification, _ in
                let anchor = currentHoverLocation ?? CGPoint(x: viewModel.canvasSize.width / 2, y: viewModel.canvasSize.height / 2)
                let factor = 1.0 + magnification
                viewModel.zoomViewport(by: factor, around: anchor)
            },
            scrollZoom: { zoomDelta, _ in
                let anchor = currentHoverLocation ?? CGPoint(x: viewModel.canvasSize.width / 2, y: viewModel.canvasSize.height / 2)
                let factor = 1.0 + zoomDelta
                viewModel.zoomViewport(by: factor, around: anchor)
            }
        )
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                currentHoverLocation = location
                // Let drawing tools follow the pointer between clicks
                if viewModel.selectedTool != .select && viewModel.selectedTool != .hand,
                   let tool = toolRegistry.tool(for: viewModel.selectedTool) {
                    tool.handlePointerMoved(to: viewModel.viewport.screenToCanvas(location), viewModel: viewModel)
                }
            case .ended:
                currentHoverLocation = nil
            }
            updateCursor(for: phase)
        }
    }

    // MARK: - Cursor Management

    private func updateCursor(for phase: HoverPhase) {
        switch phase {
        case .active(let screenLocation):
            if viewModel.selectedTool == .hand || isPanning {
                NSCursor.openHand.set()
            } else if viewModel.isAnyObjectEditing {
                NSCursor.iBeam.set()
            } else if viewModel.selectedTool == .select,
                      viewModel.isControlPointOnlySelection {
                let canvasPoint = viewModel.viewport.screenToCanvas(screenLocation)
                if hitTestLineControlPoint(at: canvasPoint) != nil {
                    NSCursor.arrow.set()
                } else if hitTestLineBody(at: canvasPoint) {
                    NSCursor.openHand.set()
                } else {
                    NSCursor.arrow.set()
                }
            } else if viewModel.selectedTool == .select,
                      let selectionBox = viewModel.selectionBox {
                let canvasPoint = viewModel.viewport.screenToCanvas(screenLocation)
                if let hitZone = selectionBox.hitTest(canvasPoint, scale: viewModel.viewport.scale) {
                    let isResizeHandle: Bool
                    switch hitZone {
                    case .corner, .edge: isResizeHandle = true
                    default: isResizeHandle = false
                    }
                    if !viewModel.isSelectionResizable && isResizeHandle {
                        NSCursor.openHand.set()
                    } else {
                        cursorForHitZone(hitZone).set()
                    }
                } else {
                    NSCursor.arrow.set()
                }
            } else if let tool = toolRegistry.tool(for: viewModel.selectedTool) {
                tool.cursor.set()
            } else {
                NSCursor.arrow.set()
            }
        case .ended:
            NSCursor.arrow.set()
        }
    }

    private func cursorForHitZone(_ zone: SelectionBox.HitZone) -> NSCursor {
        switch zone {
        case .move:
            return NSCursor.openHand
        case .corner(let corner):
            switch corner {
            case .topLeft, .bottomRight:
                return Self.nwseResizeCursor
            case .topRight, .bottomLeft:
                return Self.neswResizeCursor
            }
        case .edge(let edge):
            switch edge {
            case .top, .bottom:
                return NSCursor.resizeUpDown
            case .left, .right:
                return NSCursor.resizeLeftRight
            }
        case .rotation:
            return Self.rotateCursor
        }
    }

    // Diagonal resize cursors (macOS doesn't provide these built-in)
    private static let nwseResizeCursor: NSCursor = {
        if let image = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: "Resize NW-SE") {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            let configured = image.withSymbolConfiguration(config) ?? image
            return NSCursor(image: configured, hotSpot: NSPoint(x: 8, y: 8))
        }
        return NSCursor.crosshair
    }()

    private static let neswResizeCursor: NSCursor = {
        if let image = NSImage(systemSymbolName: "arrow.down.left.and.arrow.up.right", accessibilityDescription: "Resize NE-SW") {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            let configured = image.withSymbolConfiguration(config) ?? image
            return NSCursor(image: configured, hotSpot: NSPoint(x: 8, y: 8))
        }
        return NSCursor.crosshair
    }()

    private static let rotateCursor: NSCursor = {
        if let image = NSImage(systemSymbolName: "arrow.trianglehead.2.counterclockwise.rotate.90", accessibilityDescription: "Rotate") {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            let configured = image.withSymbolConfiguration(config) ?? image
            return NSCursor(image: configured, hotSpot: NSPoint(x: 8, y: 8))
        }
        return NSCursor.crosshair
    }()

    private func handleDragChanged(_ value: DragGesture.Value) {
        // Handle hand tool panning
        if viewModel.selectedTool == .hand {
            if !isPanning {
                isPanning = true
                lastPanLocation = value.startLocation
                NSCursor.closedHand.set()
            }

            if let lastLocation = lastPanLocation {
                let delta = CGSize(
                    width: value.location.x - lastLocation.x,
                    height: value.location.y - lastLocation.y
                )
                viewModel.panViewport(by: delta)
                lastPanLocation = value.location
            }
            return
        }

        // Convert screen coordinates to canvas coordinates for object operations
        let canvasStart = viewModel.viewport.screenToCanvas(value.startLocation)
        let canvasLocation = viewModel.viewport.screenToCanvas(value.location)

        // Select and hand tool gesture logic runs inline; all other tools delegate to registry.
        if viewModel.selectedTool != .select && viewModel.selectedTool != .hand {
            if let tool = toolRegistry.tool(for: viewModel.selectedTool) {
                var (start, current) = (canvasStart, canvasLocation)
                if tool.snapsToGuides {
                    let screenDistance = hypot(
                        value.location.x - value.startLocation.x,
                        value.location.y - value.startLocation.y
                    )
                    (start, current) = snapDrawPoints(start: start, current: current, screenDistance: screenDistance)
                }
                tool.handleDragChanged(
                    start: start,
                    current: current,
                    viewModel: viewModel
                )
            } else {
                assertionFailure("No registered tool found for selected tool: \(viewModel.selectedTool)")
            }
            return
        }

        if viewModel.selectedTool == .select {
            if viewModel.isAnyObjectEditing {
                return
            }

            // Check if we're starting a new drag
            if draggedObjectId == nil && !isMarqueeSelecting && activeHandleZone == nil && draggingControlPointIndex == nil {
                dragStartSnapshots = viewModel.selectedObjects
                // First check if we hit a line object's control point
                if let (lineId, cpIndex) = hitTestLineControlPoint(at: canvasStart) {
                    draggingControlPointObjectId = lineId
                    draggingControlPointIndex = cpIndex
                    controlPointDragSnapshot = viewModel.object(withId: lineId)
                    if !viewModel.isSelected(lineId) {
                        viewModel.selectObjectOnly(id: lineId)
                    }
                    captureSnapCandidates()   // the line is selected, so it's left out
                    lastDragLocation = canvasLocation
                }
                // Then check if we started drag on a selection box handle (skip for line-only selections)
                else if !viewModel.isControlPointOnlySelection,
                   let selectionBox = viewModel.selectionBox,
                   let hitZone = selectionBox.hitTest(canvasStart, scale: viewModel.viewport.scale) {
                    switch hitZone {
                    case .corner, .edge:
                        // Skip resize for non-resizable selections — treat as move instead
                        guard viewModel.isSelectionResizable else {
                            activeHandleZone = .move
                            draggedObjectId = viewModel.selectedIds.first
                            lastDragLocation = canvasLocation
                            beginMove()
                            break
                        }
                        // Start resize
                        activeHandleZone = hitZone
                        resizeAnchor = anchorPoint(for: hitZone, in: selectionBox)
                        initialRotation = selectionBox.rotation
                        rotationCenter = selectionBox.center
                        // Store initial frames and rotations for all selected objects
                        initialObjectFrames = [:]
                        initialObjectRotations = [:]
                        for obj in viewModel.selectedObjects {
                            initialObjectFrames[obj.id] = obj.boundingBox()
                            initialObjectRotations[obj.id] = obj.rotation
                        }
                        captureSnapCandidates()
                        lastDragLocation = canvasLocation
                        cursorForHitZone(hitZone).set()
                    case .rotation:
                        activeHandleZone = hitZone
                        // Use the selection box center as the rotation pivot
                        rotationCenter = selectionBox.center
                        initialRotation = selectionBox.rotation
                        rotationStartAngle = atan2(canvasLocation.y - rotationCenter.y, canvasLocation.x - rotationCenter.x)
                        // Store initial per-object state for orbit math
                        initialObjectPositions = [:]
                        initialObjectRotations = [:]
                        initialObjectFrames = [:]
                        for obj in viewModel.selectedObjects {
                            let bbox = obj.boundingBox()
                            initialObjectPositions[obj.id] = CGPoint(x: bbox.midX, y: bbox.midY)
                            initialObjectRotations[obj.id] = obj.rotation
                            initialObjectFrames[obj.id] = bbox
                        }
                        lastDragLocation = canvasLocation
                    case .move:
                        // Start moving via selection box interior
                        draggedObjectId = viewModel.selectedIds.first
                        lastDragLocation = canvasLocation
                        beginMove()
                    }
                } else if let objectId = viewModel.selectObject(at: canvasStart) {
                    // Dragging an object
                    draggedObjectId = objectId
                    lastDragLocation = canvasLocation

                    // If dragging a non-selected object, select it (unless shift is held)
                    if !viewModel.isSelected(objectId) && !NSEvent.modifierFlags.contains(.shift) {
                        viewModel.selectObjectOnly(id: objectId)
                    }

                    beginMove()
                } else {
                    // Started drag in empty space - begin marquee selection
                    isMarqueeSelecting = true
                    marqueeStart = value.startLocation  // Keep in screen coords for visual
                    marqueeEnd = value.location
                }
            }

            // Handle line control point dragging
            if let cpIndex = draggingControlPointIndex,
               let objId = draggingControlPointObjectId {
                // Bend handle of a curve or elbow
                if cpIndex == 2 {
                    viewModel.updateObject(withId: objId, as: LineObject.self) { $0.setBendHandle(to: canvasLocation) }
                    return
                }

                let shiftHeld = NSEvent.modifierFlags.contains(.shift)

                // Attach to an object under the pointer (Shift constrains the angle instead, ⌘ opts out)
                let otherEnd = viewModel.object(withId: objId)?.asType(LineObject.self).map {
                    cpIndex == 0 ? $0.endPoint : $0.startPoint
                }
                let target = !shiftHeld && connectorBindingAllowed
                    ? viewModel.connectorTarget(at: canvasLocation, excluding: [objId], toward: otherEnd)
                    : nil
                viewModel.setConnectorHighlight(target)
                if let target {
                    viewModel.setSnapGuides([])
                    viewModel.updateObject(withId: objId, as: LineObject.self) { line in
                        let direction = target.binding.direction(rotation: target.rotation)
                        if cpIndex == 0 {
                            line.startPoint = target.point
                            line.startBinding = target.binding
                            line.startDirection = direction
                        } else {
                            line.endPoint = target.point
                            line.endBinding = target.binding
                            line.endDirection = direction
                        }
                    }
                    return
                }

                let screenDistance = hypot(
                    value.location.x - value.startLocation.x,
                    value.location.y - value.startLocation.y
                )
                // Shift constrains the angle instead, so it takes precedence over snapping
                let snapped: SnappedPoint? = !shiftHeld && isSnapping(screenDistance: screenDistance)
                    ? snapPoint(canvasLocation)
                    : nil
                viewModel.setSnapGuides(snapped.map {
                    edgeGuides(lineXs: [$0.lineX], lineYs: [$0.lineY], bounds: CGRect(origin: $0.point, size: .zero))
                } ?? [])
                viewModel.updateObject(withId: objId, as: LineObject.self) { line in
                    let newPoint: CGPoint
                    if shiftHeld {
                        let anchor = cpIndex == 0 ? line.endPoint : line.startPoint
                        newPoint = constrainToAngle(from: anchor, to: canvasLocation)
                    } else {
                        newPoint = snapped?.point ?? canvasLocation
                    }
                    if cpIndex == 0 {
                        line.startPoint = newPoint
                        line.startBinding = nil
                        line.startDirection = nil
                    } else {
                        line.endPoint = newPoint
                        line.endBinding = nil
                        line.endDirection = nil
                    }
                }
                return
            }

            // Handle resize / rotation dragging via a single switch on the active handle zone
            if let handleZone = activeHandleZone {
                switch handleZone {
                case .corner, .edge:
                    if let anchor = resizeAnchor {
                        let screenDistance = hypot(
                            value.location.x - value.startLocation.x,
                            value.location.y - value.startLocation.y
                        )
                        resizeWithSnapping(
                            zone: handleZone,
                            canvasLocation: canvasLocation,
                            anchor: anchor,
                            screenDistance: screenDistance
                        )
                    }
                    return
                case .rotation:
                    let currentAngle = atan2(canvasLocation.y - rotationCenter.y, canvasLocation.x - rotationCenter.x)
                    var angleDelta = currentAngle - rotationStartAngle
                    // Shift+rotate snaps to 15° increments
                    if NSEvent.modifierFlags.contains(.shift) {
                        let snapAngle = CGFloat.pi / 12 // 15 degrees
                        angleDelta = ((initialRotation + angleDelta) / snapAngle).rounded() * snapAngle - initialRotation
                    }
                    viewModel.batchObjectChanges {
                    for id in viewModel.selectedIds {
                        let objInitialRotation = initialObjectRotations[id] ?? 0
                        let newRotation = objInitialRotation + angleDelta
                        // Orbit each object's center around the group center, then convert back to origin
                        if let initialCenter = initialObjectPositions[id],
                           let bbox = initialObjectFrames[id] {
                            let newCenter = rotatePoint(initialCenter, around: rotationCenter, by: angleDelta)
                            let newOrigin = CGPoint(x: newCenter.x - bbox.width / 2, y: newCenter.y - bbox.height / 2)
                            viewModel.updateObjectPositionAndRotation(id: id, position: newOrigin, rotation: newRotation)
                        } else {
                            viewModel.updateObjectRotation(id: id, rotation: newRotation)
                        }
                    }
                    }
                    return
                case .move:
                    break  // falls through to object-drag logic below
                }
            }

            // Handle object dragging (move all selected objects)
            if draggedObjectId != nil {
                // Work from the total translation since drag start, so snapping never accumulates
                var translation = CGSize(
                    width: canvasLocation.x - canvasStart.x,
                    height: canvasLocation.y - canvasStart.y
                )
                let screenDistance = hypot(
                    value.location.x - value.startLocation.x,
                    value.location.y - value.startLocation.y
                )
                if isSnapping(screenDistance: screenDistance), let bounds = moveStartBounds {
                    let moving = bounds.offsetBy(dx: translation.width, dy: translation.height)
                    let snap = viewModel.smartGuidesEnabled
                        ? SmartGuides.snap(
                            moving: moving,
                            against: snapCandidates,
                            threshold: InteractionConstants.snapThreshold / viewModel.viewport.scale
                        )
                        : SnapResult()
                    translation.width += snap.offset.width
                    translation.height += snap.offset.height
                    // Grid snapping moves the top-left corner onto the grid, on axes no guide caught
                    if viewModel.snapToGrid {
                        let spacing = viewModel.gridSpacing
                        if !snap.snappedX {
                            translation.width += SmartGuides.gridValue(moving.minX, spacing: spacing) - moving.minX
                        }
                        if !snap.snappedY {
                            translation.height += SmartGuides.gridValue(moving.minY, spacing: spacing) - moving.minY
                        }
                    }
                    viewModel.setSnapGuides(snap.guides, spacings: snap.spacings)
                } else {
                    viewModel.setSnapGuides([])
                }

                // Move all selected objects by what hasn't been applied yet
                viewModel.moveSelectedObjects(by: CGSize(
                    width: translation.width - appliedTranslation.width,
                    height: translation.height - appliedTranslation.height
                ))
                appliedTranslation = translation
                lastDragLocation = canvasLocation
            }

            // Handle marquee selection (visual stays in screen coords)
            if isMarqueeSelecting {
                marqueeEnd = value.location
            }
        }
    }

    // MARK: - Resize Logic

    /// Get the anchor point (opposite corner/edge) for a resize operation
    private func anchorPoint(for zone: SelectionBox.HitZone, in selectionBox: SelectionBox) -> CGPoint {
        switch zone {
        case .corner(let corner):
            return selectionBox.cornerPosition(for: corner.opposite)
        case .edge(let edge):
            return selectionBox.edgePosition(for: edge.opposite)
        default:
            return selectionBox.center
        }
    }

    /// Handle resize by computing new frames for all selected objects
    private func handleResize(zone: SelectionBox.HitZone, canvasLocation: CGPoint, anchor: CGPoint) {
        guard !initialObjectFrames.isEmpty else { return }

        // Compute the original bounding box of all selected objects
        var origMinX = CGFloat.infinity, origMinY = CGFloat.infinity
        var origMaxX = -CGFloat.infinity, origMaxY = -CGFloat.infinity
        for (_, frame) in initialObjectFrames {
            origMinX = min(origMinX, frame.minX)
            origMinY = min(origMinY, frame.minY)
            origMaxX = max(origMaxX, frame.maxX)
            origMaxY = max(origMaxY, frame.maxY)
        }
        let origWidth = origMaxX - origMinX
        let origHeight = origMaxY - origMinY

        guard origWidth > 0 && origHeight > 0 else { return }

        // For rotated objects, un-rotate the drag point into local space around the object center
        let localDragPoint: CGPoint
        if initialRotation != 0 {
            let cx = rotationCenter.x
            let cy = rotationCenter.y
            let dx = canvasLocation.x - cx
            let dy = canvasLocation.y - cy
            let cosR = cos(-initialRotation)
            let sinR = sin(-initialRotation)
            localDragPoint = CGPoint(
                x: cx + dx * cosR - dy * sinR,
                y: cy + dx * sinR + dy * cosR
            )
        } else {
            localDragPoint = canvasLocation
        }

        // Compute new bounding box based on anchor + drag point
        var newMinX: CGFloat, newMinY: CGFloat, newMaxX: CGFloat, newMaxY: CGFloat

        let aspectRatio = origWidth / origHeight

        switch zone {
        case .corner:
            let dx = localDragPoint.x - anchor.x
            let dy = localDragPoint.y - anchor.y

            // Determine sign from actual drag direction so flipping works
            let signX: CGFloat = dx >= 0 ? 1 : -1
            let signY: CGFloat = dy >= 0 ? 1 : -1

            let absDx = abs(dx)
            let absDy = abs(dy)

            let newWidth: CGFloat
            let newHeight: CGFloat
            // Shift+drag keeps aspect ratio; default is free resize
            if NSEvent.modifierFlags.contains(.shift) {
                if absDx / aspectRatio > absDy {
                    newWidth = max(absDx, 10)
                    newHeight = newWidth / aspectRatio
                } else {
                    newHeight = max(absDy, 10)
                    newWidth = newHeight * aspectRatio
                }
            } else {
                newWidth = max(absDx, 10)
                newHeight = max(absDy, 10)
            }

            if signX > 0 {
                newMinX = anchor.x
                newMaxX = anchor.x + newWidth
            } else {
                newMinX = anchor.x - newWidth
                newMaxX = anchor.x
            }
            if signY > 0 {
                newMinY = anchor.y
                newMaxY = anchor.y + newHeight
            } else {
                newMinY = anchor.y - newHeight
                newMaxY = anchor.y
            }
        case .edge(let edge):
            switch edge {
            case .left, .right:
                newMinX = min(anchor.x, localDragPoint.x)
                newMaxX = max(anchor.x, localDragPoint.x)
                newMinY = origMinY
                newMaxY = origMaxY
            case .top, .bottom:
                newMinX = origMinX
                newMaxX = origMaxX
                newMinY = min(anchor.y, localDragPoint.y)
                newMaxY = max(anchor.y, localDragPoint.y)
            }
        default:
            return
        }

        let newWidth = newMaxX - newMinX
        let newHeight = newMaxY - newMinY

        guard newWidth > 5 && newHeight > 5 else { return }  // Minimum size

        // Apply scaled position and size to each selected object, as one change
        // so connectors resized together with their targets stay attached
        viewModel.batchObjectChanges {
        for (id, origFrame) in initialObjectFrames {
            let relX = (origFrame.minX - origMinX) / origWidth
            let relY = (origFrame.minY - origMinY) / origHeight
            let relW = origFrame.width / origWidth
            let relH = origFrame.height / origHeight

            var newObjX = newMinX + relX * newWidth
            var newObjY = newMinY + relY * newHeight
            let newObjW = relW * newWidth
            let newObjH = relH * newHeight

            guard newObjW > 1 && newObjH > 1 else { continue }

            // For rotated objects, adjust position so the anchor stays fixed in world space.
            // The anchor point is in local (unrotated) space. We need its world-space position
            // (rotated around the object center) to remain the same after the resize.
            if initialRotation != 0 {
                let oldCenter = CGPoint(
                    x: origFrame.minX + origFrame.width / 2,
                    y: origFrame.minY + origFrame.height / 2
                )
                let newCenter = CGPoint(
                    x: newObjX + newObjW / 2,
                    y: newObjY + newObjH / 2
                )

                // The anchor in local space relative to old object
                let localAnchor = anchor
                // Anchor's world position with old frame
                let oldAnchorWorld = rotatePoint(localAnchor, around: oldCenter, by: initialRotation)
                // Anchor's world position with new frame
                let newAnchorWorld = rotatePoint(localAnchor, around: newCenter, by: initialRotation)

                // Shift new position to compensate
                newObjX += oldAnchorWorld.x - newAnchorWorld.x
                newObjY += oldAnchorWorld.y - newAnchorWorld.y
            }

            viewModel.updateObjectFrame(
                id: id,
                position: CGPoint(x: newObjX, y: newObjY),
                size: CGSize(width: newObjW, height: newObjH)
            )
        }
        }
    }

    /// Rotate a point around a center by an angle (radians)
    private func rotatePoint(_ point: CGPoint, around center: CGPoint, by angle: CGFloat) -> CGPoint {
        let dx = point.x - center.x
        let dy = point.y - center.y
        let cosA = cos(angle)
        let sinA = sin(angle)
        return CGPoint(
            x: center.x + dx * cosA - dy * sinA,
            y: center.y + dx * sinA + dy * cosA
        )
    }

    /// Capture undo state and smart-guide inputs when a move starts.
    private func beginMove() {
        initialObjectFrames = [:]
        initialObjectRotations = [:]
        for obj in viewModel.selectedObjects {
            initialObjectFrames[obj.id] = obj.boundingBox()
            initialObjectRotations[obj.id] = obj.rotation
        }

        // Locked objects don't move, so they don't count toward the moving bounds
        moveStartBounds = viewModel.selectedObjects
            .filter { !$0.isLocked }
            .map { $0.boundingBox() }
            .reduce(nil) { $0?.union($1) ?? $1 }

        captureSnapCandidates()
        appliedTranslation = .zero
    }

    /// Bounding boxes of objects near the visible area, to snap against.
    /// - Parameter excludingSelection: leave out selected objects (they're the ones moving).
    private func captureSnapCandidates(excludingSelection: Bool = true) {
        let size = viewModel.canvasSize
        let topLeft = viewModel.viewport.screenToCanvas(.zero)
        let bottomRight = viewModel.viewport.screenToCanvas(CGPoint(x: size.width, y: size.height))
        let margin = 200 / viewModel.viewport.scale
        let nearby = CGRect(
            x: topLeft.x, y: topLeft.y,
            width: bottomRight.x - topLeft.x, height: bottomRight.y - topLeft.y
        ).insetBy(dx: -margin, dy: -margin)
        snapCandidates = viewModel.objects
            .filter { !(excludingSelection && viewModel.isSelected($0.id)) }
            .map { $0.boundingBox() }
            .filter { size == .zero || $0.intersects(nearby) }
    }

    /// Whether any snapping (smart guides or grid) is on, and ⌘ isn't held to skip it.
    private var snappingAllowed: Bool {
        (viewModel.smartGuidesEnabled || viewModel.snapToGrid)
            && !NSEvent.modifierFlags.contains(.command)
    }

    /// Whether the current drag should snap: snapping is allowed and the drag has
    /// gone far enough that a plain click never makes anything jump.
    private func isSnapping(screenDistance: CGFloat) -> Bool {
        snappingAllowed && screenDistance >= InteractionConstants.dragStartThreshold
    }

    /// Snap a point on the chosen axes: to a smart guide line if one is close,
    /// otherwise to the grid if grid snapping is on.
    private func snapPoint(_ point: CGPoint, x snapX: Bool = true, y snapY: Bool = true) -> SnappedPoint {
        let threshold = InteractionConstants.snapThreshold / viewModel.viewport.scale
        let spacing = viewModel.gridSpacing
        var result = SnappedPoint(point: point)

        func snap(_ value: CGFloat, axis: AlignmentGuide.Axis) -> (CGFloat, guideLine: CGFloat?) {
            if viewModel.smartGuidesEnabled,
               let line = SmartGuides.snapValue(value, axis: axis, against: snapCandidates, threshold: threshold) {
                return (line, line)
            }
            if viewModel.snapToGrid { return (SmartGuides.gridValue(value, spacing: spacing), nil) }
            return (value, nil)
        }
        if snapX { (result.point.x, result.lineX) = snap(point.x, axis: .vertical) }
        if snapY { (result.point.y, result.lineY) = snap(point.y, axis: .horizontal) }
        return result
    }

    /// Guides for snapped lines that an edge of `bounds` really landed on
    /// (a minimum size or constraint can stop it short).
    private func edgeGuides(lineXs: [CGFloat?], lineYs: [CGFloat?], bounds: CGRect) -> [AlignmentGuide] {
        let tolerance = SmartGuides.matchTolerance
        var guides: [AlignmentGuide] = []
        for x in Set(lineXs.compactMap { $0 })
        where abs(bounds.minX - x) < tolerance || abs(bounds.maxX - x) < tolerance {
            if let guide = SmartGuides.guide(at: x, axis: .vertical, spanning: bounds, targets: snapCandidates) {
                guides.append(guide)
            }
        }
        for y in Set(lineYs.compactMap { $0 })
        where abs(bounds.minY - y) < tolerance || abs(bounds.maxY - y) < tolerance {
            if let guide = SmartGuides.guide(at: y, axis: .horizontal, spanning: bounds, targets: snapCandidates) {
                guides.append(guide)
            }
        }
        return guides
    }

    /// Resize, snapping the dragged edge(s) to smart guides or the grid.
    ///
    /// Snapping is skipped for rotated selections (their edges aren't axis-aligned)
    /// and for Shift aspect-locked resizes (snapping one edge would distort the other).
    private func resizeWithSnapping(
        zone: SelectionBox.HitZone,
        canvasLocation: CGPoint,
        anchor: CGPoint,
        screenDistance: CGFloat
    ) {
        let snapX: Bool, snapY: Bool
        switch zone {
        case .corner: (snapX, snapY) = (true, true)
        case .edge(.left), .edge(.right): (snapX, snapY) = (true, false)
        case .edge(.top), .edge(.bottom): (snapX, snapY) = (false, true)
        default: (snapX, snapY) = (false, false)
        }

        var aspectLocked = false
        if case .corner = zone, NSEvent.modifierFlags.contains(.shift) { aspectLocked = true }
        guard isSnapping(screenDistance: screenDistance), initialRotation == 0, !aspectLocked else {
            handleResize(zone: zone, canvasLocation: canvasLocation, anchor: anchor)
            viewModel.setSnapGuides([])
            return
        }

        let snapped = snapPoint(canvasLocation, x: snapX, y: snapY)
        handleResize(zone: zone, canvasLocation: snapped.point, anchor: anchor)

        let bounds = viewModel.selectedObjects.map { $0.boundingBox() }.reduce(nil) { $0?.union($1) ?? $1 }
        viewModel.setSnapGuides(bounds.map {
            edgeGuides(lineXs: [snapped.lineX], lineYs: [snapped.lineY], bounds: $0)
        } ?? [])
    }

    /// Snap a drawing tool's start and end points, remembering them for drag end.
    /// - Returns: the points to pass to the tool.
    private func snapDrawPoints(start: CGPoint, current: CGPoint, screenDistance: CGFloat) -> (CGPoint, CGPoint) {
        if drawStart == nil {
            captureSnapCandidates(excludingSelection: false)
            drawStart = snappingAllowed ? snapPoint(start) : SnappedPoint(point: start)
        }
        guard let startPoint = drawStart else { return (start, current) }

        // Shift constrains the end (square shapes, 45° lines), so leave it unsnapped
        let end = isSnapping(screenDistance: screenDistance) && !NSEvent.modifierFlags.contains(.shift)
            ? snapPoint(current)
            : SnappedPoint(point: current)
        drawEnd = end.point

        let bounds = CGRect(
            x: min(startPoint.point.x, end.point.x), y: min(startPoint.point.y, end.point.y),
            width: abs(end.point.x - startPoint.point.x), height: abs(end.point.y - startPoint.point.y)
        )
        viewModel.setSnapGuides(edgeGuides(
            lineXs: [startPoint.lineX, end.lineX],
            lineYs: [startPoint.lineY, end.lineY],
            bounds: bounds
        ))
        return (startPoint.point, end.point)
    }

    private func handleDragEnded(_ value: DragGesture.Value) {
        // Handle hand tool panning end
        if viewModel.selectedTool == .hand {
            isPanning = false
            lastPanLocation = nil
            NSCursor.openHand.set()
            return
        }

        let distance = hypot(
            value.location.x - value.startLocation.x,
            value.location.y - value.startLocation.y
        )

        // Handle marquee selection completion
        if isMarqueeSelecting {
            if let start = marqueeStart, let end = marqueeEnd {
                // Convert screen rect to canvas rect for hit testing
                let screenRect = normalizedRect(from: start, to: end)
                let canvasTopLeft = viewModel.viewport.screenToCanvas(CGPoint(x: screenRect.minX, y: screenRect.minY))
                let canvasBottomRight = viewModel.viewport.screenToCanvas(CGPoint(x: screenRect.maxX, y: screenRect.maxY))
                let canvasRect = CGRect(
                    x: canvasTopLeft.x,
                    y: canvasTopLeft.y,
                    width: canvasBottomRight.x - canvasTopLeft.x,
                    height: canvasBottomRight.y - canvasTopLeft.y
                )
                let objectsInMarquee = viewModel.objectsInRect(canvasRect)

                let shiftHeld = NSEvent.modifierFlags.contains(.shift)
                if shiftHeld {
                    // Add to existing selection
                    viewModel.addMultipleToSelection(ids: objectsInMarquee)
                } else {
                    // Replace selection
                    viewModel.selectMultiple(ids: objectsInMarquee)
                }
            }

            // Reset marquee state
            isMarqueeSelecting = false
            marqueeStart = nil
            marqueeEnd = nil
            return
        }

        // Convert to canvas coordinates
        let canvasStart = viewModel.viewport.screenToCanvas(value.startLocation)
        let canvasLocation = viewModel.viewport.screenToCanvas(value.location)

        // If it's a click (minimal drag)
        print("[CanvasView] onDragEnded distance=\(distance), selectedTool=\(viewModel.selectedTool.id)")
        if distance < 5 {
            handleClick(at: value.location)
        } else if viewModel.selectedTool != .select && viewModel.selectedTool != .hand {
            // Delegate drag-end to registered tool (not select/pan — those are handled inline)
            if let tool = toolRegistry.tool(for: viewModel.selectedTool) {
                let start = drawStart?.point ?? viewModel.dragStartPoint ?? canvasStart
                let shiftHeld = NSEvent.modifierFlags.contains(.shift)
                tool.handleDragEnded(
                    start: start,
                    end: drawEnd ?? canvasLocation,
                    viewModel: viewModel,
                    shiftHeld: shiftHeld
                )
            } else {
                assertionFailure("No registered tool found for selected tool: \(viewModel.selectedTool)")
            }
        }

        // Record undo action for geometry changes (move, resize, rotate)
        if !initialObjectFrames.isEmpty && distance >= 5 {
            // Capture the final state of all transformed objects
            var beforeStates: [ObjectGeometryState] = []
            var afterStates: [ObjectGeometryState] = []

            for (id, initialFrame) in initialObjectFrames {
                if let obj = viewModel.object(withId: id) {
                    // Before state (from initial capture)
                    let initialRotation = initialObjectRotations[id] ?? 0
                    beforeStates.append(ObjectGeometryState(
                        id: id,
                        position: CGPoint(x: initialFrame.minX, y: initialFrame.minY),
                        size: initialFrame.size,
                        rotation: initialRotation
                    ))

                    // After state (current)
                    afterStates.append(ObjectGeometryState(from: obj))
                }
            }

            // Connector ends detached by this drag: geometry-only undo wouldn't reattach them
            let ids = Set(initialObjectFrames.keys)
            let before = (dragStartSnapshots ?? []).filter { ids.contains($0.id) }
            let after = before.compactMap { viewModel.object(withId: $0.id) }
            let bindingsChanged = zip(before, after).contains { old, new in
                guard let o = old.asType(LineObject.self), let n = new.asType(LineObject.self) else { return false }
                return o.startBinding != n.startBinding || o.endBinding != n.endBinding
            }

            if bindingsChanged && before.count == ids.count {
                let action = UpdateAttributesAction(objectIds: ids, beforeObjects: before, afterObjects: after)
                viewModel.undoManager?.recordWithoutExecuting(action)
            } else if !beforeStates.isEmpty {
                let action = TransformObjectsAction(beforeStates: beforeStates, afterStates: afterStates)
                viewModel.undoManager?.recordWithoutExecuting(action)
            }
        }

        // Endpoint or bend handle drags: undo restores the whole line, bindings included
        if let snapshot = controlPointDragSnapshot, distance >= 5,
           let current = viewModel.object(withId: snapshot.id) {
            let action = UpdateAttributesAction(objectIds: [snapshot.id], beforeObjects: [snapshot], afterObjects: [current])
            viewModel.undoManager?.recordWithoutExecuting(action)
        }

        // Reset drag state
        viewModel.dragStartPoint = nil
        viewModel.currentDragPoint = nil
        draggedObjectId = nil
        lastDragLocation = nil
        activeHandleZone = nil
        resizeAnchor = nil
        draggingControlPointIndex = nil
        draggingControlPointObjectId = nil
        controlPointDragSnapshot = nil
        dragStartSnapshots = nil
        viewModel.setConnectorHighlight(nil)
        moveStartBounds = nil
        snapCandidates = []
        appliedTranslation = .zero
        drawStart = nil
        drawEnd = nil
        viewModel.setSnapGuides([])
        initialObjectFrames = [:]
        initialRotation = 0
        rotationStartAngle = 0
        rotationCenter = .zero
        initialObjectRotations = [:]
        initialObjectPositions = [:]
    }

    /// Compute normalized rectangle from two points
    private func normalizedRect(from start: CGPoint, to end: CGPoint) -> CGRect {
        let x = min(start.x, end.x)
        let y = min(start.y, end.y)
        let width = abs(end.x - start.x)
        let height = abs(end.y - start.y)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private func handleClick(at screenLocation: CGPoint) {
        // Convert screen location to canvas coordinates
        let canvasLocation = viewModel.viewport.screenToCanvas(screenLocation)

        let shiftHeld = NSEvent.modifierFlags.contains(.shift)

        // Select and hand tool click logic runs inline; all other tools delegate to registry.
        if viewModel.selectedTool != .select && viewModel.selectedTool != .hand {
            if let tool = toolRegistry.tool(for: viewModel.selectedTool) {
                if isDoubleClickDetected(at: screenLocation) {
                    tool.handleDoubleClick(at: canvasLocation, viewModel: viewModel, shiftHeld: shiftHeld)
                } else {
                    tool.handleClick(at: canvasLocation, viewModel: viewModel, shiftHeld: shiftHeld)
                }
            } else {
                assertionFailure("No registered tool found for selected tool: \(viewModel.selectedTool)")
            }
            return
        }

        if viewModel.selectedTool == .select {
            // Check if clicking inside an object that's currently being edited
            if let editing = viewModel.editingObject(), editing.contains(canvasLocation) {
                // Click inside editing object - let NSTextView handle it (cursor positioning)
                return
            }

            // Check if any text content object is editing and close it on outside click
            if let editing = viewModel.editingObject(), !editing.contains(canvasLocation) {
                viewModel.endAllEditing()
                return
            }

            // Check for double-click (using screen location for timing)
            let isDoubleClick = isDoubleClickDetected(at: screenLocation)

            if isDoubleClick {
                // Double-click: start editing text objects, rectangles, or line labels
                // Check if double-clicking on any line (body or existing label area)
                let (lineId, _) = hitTestLineLabel(at: canvasLocation)
                if let lineId = lineId {
                    // Double-clicked on a line — enter label editing mode
                    viewModel.selectObjectOnly(id: lineId)
                    viewModel.startEditing(objectId: lineId)
                } else if let objectId = viewModel.selectObject(at: canvasLocation) {
                    // Regular double-click on object (text or shape)
                    viewModel.startEditing(objectId: objectId)
                }
            } else {
                // Single click: select or toggle selection
                if let objectId = viewModel.selectObject(at: canvasLocation) {
                    if shiftHeld {
                        // Shift+click: toggle selection of this object
                        viewModel.toggleObjectSelection(id: objectId)
                    } else {
                        // Normal click: select only this object
                        viewModel.selectObjectOnly(id: objectId)
                    }
                } else {
                    // Clicked empty space
                    if !shiftHeld {
                        // Without shift, clear selection
                        viewModel.deselectAll()
                    }
                    // With shift held, keep existing selection
                }
            }
        }
        // .hand: click does nothing
    }

    private func isDoubleClickDetected(at location: CGPoint) -> Bool {
        let now = Date()
        let doubleClickThreshold: TimeInterval = InteractionConstants.doubleClickTime
        let distanceThreshold: CGFloat = InteractionConstants.doubleClickDistance

        defer {
            lastTapTime = now
            lastTapLocation = location
        }

        guard let lastTime = lastTapTime,
              let lastLocation = lastTapLocation else {
            return false
        }

        let timeDiff = now.timeIntervalSince(lastTime)
        let distance = hypot(location.x - lastLocation.x, location.y - lastLocation.y)

        return timeDiff < doubleClickThreshold && distance < distanceThreshold
    }

    // MARK: - Line Label Hit Testing

    /// Check if a canvas point hits any part of a line object (body, control point, or existing label).
    /// Used for double-click to enter label editing mode.
    /// - Parameter point: Point in canvas coordinates
    /// - Returns: Tuple of (line object ID, whether point is specifically on the label area)
    private func hitTestLineLabel(at point: CGPoint) -> (UUID?, Bool) {
        for obj in viewModel.objects {
            guard !obj.isLocked else { continue }
            guard let line = obj.asType(LineObject.self) else { continue }
            let result = line.hitTest(point, threshold: InteractionConstants.labelHitTestThreshold)
            if result == .label {
                return (line.id, true)
            }
            // Also match body/controlPoint hits so double-clicking anywhere on the line opens editing
            if result != nil {
                return (line.id, false)
            }
        }
        return (nil, false)
    }

    // MARK: - Line Control Point Hit Testing

    /// Check if a canvas point hits a control point on any selected line object
    /// Returns (objectId, controlPointIndex) or nil
    private func hitTestLineControlPoint(at point: CGPoint, threshold: CGFloat = InteractionConstants.hitTestThreshold) -> (UUID, Int)? {
        for obj in viewModel.selectedObjects {
            guard !obj.isLocked else { continue }
            guard let line = obj.asType(LineObject.self) else { continue }
            if hypot(point.x - line.startPoint.x, point.y - line.startPoint.y) <= threshold {
                return (line.id, 0)
            }
            if hypot(point.x - line.endPoint.x, point.y - line.endPoint.y) <= threshold {
                return (line.id, 1)
            }
            if let bend = line.bendHandlePoint, hypot(point.x - bend.x, point.y - bend.y) <= threshold {
                return (line.id, 2)
            }
        }
        return nil
    }

    /// Check if a canvas point is near the body of any selected line object
    private func hitTestLineBody(at point: CGPoint, threshold: CGFloat = InteractionConstants.hitTestThreshold) -> Bool {
        for obj in viewModel.selectedObjects {
            guard !obj.isLocked else { continue }
            guard let line = obj.asType(LineObject.self) else { continue }
            if line.contains(point) {
                return true
            }
        }
        return false
    }

    // MARK: - Line Angle Constraint

    /// Constrain endpoint to nearest 15-degree angle from start.
    /// Delegates to the shared helper so creation and editing use the same snapping.
    private func constrainToAngle(from start: CGPoint, to end: CGPoint) -> CGPoint {
        constrainLineToAngle(from: start, to: end)
    }

    // MARK: - Magnification (Pinch-to-Zoom)
}
