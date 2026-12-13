//
//  ConnectorTests.swift
//  AnotarCanvasTests
//
//  Curved and elbow routing, and line ends that stick to objects.
//

import Testing
import SwiftUI
import CoreGraphics
@testable import AnotarCanvas

@MainActor
struct ConnectorTests {

    // MARK: - Helpers

    private func makeShape(x: CGFloat, y: CGFloat, w: CGFloat = 100, h: CGFloat = 100) -> ShapeObject {
        ShapeObject(
            position: CGPoint(x: x, y: y),
            size: CGSize(width: w, height: h),
            svgPath: "M 0,0 L 100,0 L 100,100 L 0,100 Z",
            toolId: "rectangle"
        )
    }

    private func line(_ vm: CanvasViewModel, _ id: UUID) -> LineObject {
        vm.object(withId: id)!.asType(LineObject.self)!
    }

    private func approx(_ a: CGPoint, _ b: CGPoint, _ tol: CGFloat = 0.01) -> Bool {
        abs(a.x - b.x) < tol && abs(a.y - b.y) < tol
    }

    // MARK: - Elbow Routing

    @Test func freeElbowMakesZAlongDominantAxis() {
        let pts = ConnectorGeometry.elbowPoints(
            from: .zero, to: CGPoint(x: 100, y: 50), startDir: nil, endDir: nil, bendOffset: nil)
        #expect(pts == [.zero, CGPoint(x: 50, y: 0), CGPoint(x: 50, y: 50), CGPoint(x: 100, y: 50)])
    }

    @Test func freeElbowGoesVerticalFirstWhenTaller() {
        let pts = ConnectorGeometry.elbowPoints(
            from: .zero, to: CGPoint(x: 40, y: 100), startDir: nil, endDir: nil, bendOffset: nil)
        #expect(pts == [.zero, CGPoint(x: 0, y: 50), CGPoint(x: 40, y: 50), CGPoint(x: 40, y: 100)])
    }

    @Test func boundElbowLeavesAndEntersAlongSides() {
        // Right side of one shape to the left side of another
        let pts = ConnectorGeometry.elbowPoints(
            from: .zero, to: CGPoint(x: 200, y: 100),
            startDir: CGVector(dx: 1, dy: 0), endDir: CGVector(dx: -1, dy: 0), bendOffset: nil)
        #expect(pts == [.zero, CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 100)])
    }

    @Test func elbowWithMixedSidesMakesL() {
        // Leaves rightwards, enters a top side (outward = up)
        let pts = ConnectorGeometry.elbowPoints(
            from: .zero, to: CGPoint(x: 200, y: 100),
            startDir: CGVector(dx: 1, dy: 0), endDir: CGVector(dx: 0, dy: -1), bendOffset: nil)
        #expect(pts == [.zero, CGPoint(x: 200, y: 0), CGPoint(x: 200, y: 100)])
    }

    @Test func elbowSegmentsAreAllOrthogonal() {
        let cases: [(CGVector?, CGVector?)] = [
            (nil, nil), (CGVector(dx: 1, dy: 0), nil), (nil, CGVector(dx: 0, dy: 1)),
            (CGVector(dx: -1, dy: 0), CGVector(dx: -1, dy: 0)), (CGVector(dx: 1, dy: 0), CGVector(dx: 1, dy: 0))
        ]
        for (s, e) in cases {
            let pts = ConnectorGeometry.elbowPoints(
                from: CGPoint(x: 10, y: 20), to: CGPoint(x: -150, y: 90), startDir: s, endDir: e, bendOffset: nil)
            for (a, b) in zip(pts, pts.dropFirst()) {
                #expect(a.x == b.x || a.y == b.y, "diagonal segment \(a)→\(b) for \(String(describing: s)), \(String(describing: e))")
            }
        }
    }

    @Test func draggingElbowBendSlidesMiddleSegment() {
        var l = LineObject(startPoint: .zero, endPoint: CGPoint(x: 100, y: 50), routing: .elbow)
        #expect(l.bendHandlePoint == CGPoint(x: 50, y: 25))
        l.setBendHandle(to: CGPoint(x: 80, y: 10))
        #expect(l.bendOffset == CGPoint(x: 30, y: 0))
        #expect(l.polyline == [.zero, CGPoint(x: 80, y: 0), CGPoint(x: 80, y: 50), CGPoint(x: 100, y: 50)])
    }

    @Test func elbowLabelSitsOnMiddleSegment() {
        // Uneven Z: the halfway-by-length point would land on the long first leg
        var l = LineObject(startPoint: .zero, endPoint: CGPoint(x: 100, y: 300), routing: .elbow)
        l.label = "hi"
        #expect(l.labelCenter == l.bendHandlePoint)
        let mid = l.elbowMiddleSegment()!
        #expect(l.labelCenter == CGPoint(x: (mid.0.x + mid.1.x) / 2, y: (mid.0.y + mid.1.y) / 2))
    }

    @Test func elbowLabelFollowsBendHandle() {
        var l = LineObject(startPoint: .zero, endPoint: CGPoint(x: 200, y: 100), routing: .elbow)
        l.setBendHandle(to: CGPoint(x: 150, y: 50))
        #expect(l.labelCenter == CGPoint(x: 150, y: 50))
    }

    // MARK: - Curves

    @Test func freeCurveBulgesAndIsHitOnTheBulge() {
        let l = LineObject(startPoint: .zero, endPoint: CGPoint(x: 100, y: 0), routing: .curved)
        let peak = l.bendHandlePoint!
        #expect(abs(peak.y) > 10)               // actually curved
        #expect(l.contains(peak))
        #expect(!l.contains(CGPoint(x: 50, y: -peak.y)))   // the other side of the chord is empty
        #expect(l.routeBounds.height > 10)
    }

    @Test func curveBendHandlePassesThroughDraggedPoint() {
        var l = LineObject(startPoint: .zero, endPoint: CGPoint(x: 100, y: 0), routing: .curved)
        l.setBendHandle(to: CGPoint(x: 50, y: 40))
        #expect(approx(l.bendHandlePoint!, CGPoint(x: 50, y: 40)))
    }

    @Test func arrowheadFollowsBoundSide() {
        // End bound to a top side: the curve arrives heading down
        var l = LineObject(startPoint: .zero, endPoint: CGPoint(x: 200, y: 200), endArrowHead: .filled, routing: .curved)
        l.endBinding = ConnectorBinding(objectId: UUID(), anchor: CGPoint(x: 0.5, y: 0))
        #expect(abs(l.endTangent - .pi / 2) < 0.001)
    }

    // MARK: - Codable

    @Test func routingAndBindingsRoundTrip() throws {
        var l = LineObject(startPoint: .zero, endPoint: CGPoint(x: 10, y: 10), routing: .elbow,
                           endBinding: ConnectorBinding(objectId: UUID(), anchor: CGPoint(x: 1, y: 0.5)))
        l.bendOffset = CGPoint(x: 5, y: 0)
        let decoded = try JSONDecoder().decode(LineObject.self, from: JSONEncoder().encode(l))
        #expect(decoded.routing == .elbow)
        #expect(decoded.endBinding == l.endBinding)
        #expect(decoded.startBinding == nil)
        #expect(decoded.bendOffset == l.bendOffset)
    }

    @Test func oldLinesDecodeAsStraightAndUnbound() throws {
        var json = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(LineObject(startPoint: .zero, endPoint: CGPoint(x: 1, y: 1)))) as! [String: Any]
        for key in ["routing", "startBinding", "endBinding", "bendOffset"] { json.removeValue(forKey: key) }
        let decoded = try JSONDecoder().decode(LineObject.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.routing == .straight)
        #expect(!decoded.isBound)
    }

    @Test func remapDropsBindingsToObjectsNotCopied() {
        let a = UUID(), b = UUID(), a2 = UUID()
        var l = LineObject(startPoint: .zero, endPoint: .zero,
                           startBinding: ConnectorBinding(objectId: a, anchor: .zero),
                           endBinding: ConnectorBinding(objectId: b, anchor: .zero))
        l.remapBindings([a: a2])
        #expect(l.startBinding?.objectId == a2)
        #expect(l.endBinding == nil)
    }

    // MARK: - Finding Targets

    @Test func targetNearEdgeProjectsOntoIt() {
        let vm = CanvasViewModel()
        _ = vm.addObject(makeShape(x: 0, y: 0))
        let t = vm.connectorTarget(at: CGPoint(x: 103, y: 30))!
        #expect(approx(t.point, CGPoint(x: 100, y: 30)))
        #expect(t.binding.side == .right)
    }

    @Test func targetSnapsToSideMidpoint() {
        let vm = CanvasViewModel()
        _ = vm.addObject(makeShape(x: 0, y: 0))
        let t = vm.connectorTarget(at: CGPoint(x: 100, y: 46))!
        #expect(approx(t.point, CGPoint(x: 100, y: 50)))
    }

    @Test func deepInsideShapeAttachesToSideFacingOtherEnd() {
        let vm = CanvasViewModel()
        _ = vm.addObject(makeShape(x: 0, y: 0))
        let t = vm.connectorTarget(at: CGPoint(x: 50, y: 50), toward: CGPoint(x: 50, y: 500))!
        #expect(approx(t.point, CGPoint(x: 50, y: 100)))
    }

    @Test func deepInsideImageDoesNotAttach() {
        let vm = CanvasViewModel()
        _ = vm.addObject(ImageObject(position: .zero, size: CGSize(width: 300, height: 200),
                                     imageData: Data(), aspectRatio: 1.5))
        #expect(vm.connectorTarget(at: CGPoint(x: 150, y: 100)) == nil)
        #expect(vm.connectorTarget(at: CGPoint(x: 299, y: 100)) != nil)
    }

    @Test func farFromObjectsFindsNothing() {
        let vm = CanvasViewModel()
        _ = vm.addObject(makeShape(x: 0, y: 0))
        #expect(vm.connectorTarget(at: CGPoint(x: 300, y: 300)) == nil)
    }

    // MARK: - Sticking

    /// A shape at (0,0) and an arrow from its right-middle to a free point
    private func boundSetup() -> (CanvasViewModel, shape: UUID, line: UUID) {
        let vm = CanvasViewModel()
        let shapeId = vm.addObject(makeShape(x: 0, y: 0))
        let raw = LineObject(startPoint: CGPoint(x: 100, y: 50), endPoint: CGPoint(x: 300, y: 50), endArrowHead: .open)
        let lineId = vm.addObject(vm.connect(raw, allowBinding: true).0)
        return (vm, shapeId, lineId)
    }

    @Test func newLineBindsToObjectUnderItsStart() {
        let (vm, shapeId, lineId) = boundSetup()
        #expect(line(vm, lineId).startBinding?.objectId == shapeId)
        #expect(line(vm, lineId).endBinding == nil)
    }

    @Test func boundEndFollowsMovedTarget() {
        let (vm, shapeId, lineId) = boundSetup()
        vm.moveObject(id: shapeId, by: CGSize(width: 40, height: 70))
        #expect(line(vm, lineId).startPoint == CGPoint(x: 140, y: 120))
        #expect(line(vm, lineId).endPoint == CGPoint(x: 300, y: 50))   // free end stays
    }

    @Test func boundEndFollowsResizedTarget() {
        let (vm, shapeId, lineId) = boundSetup()
        vm.updateObjectFrame(id: shapeId, position: .zero, size: CGSize(width: 200, height: 40))
        #expect(line(vm, lineId).startPoint == CGPoint(x: 200, y: 20))
    }

    @Test func movingLineAloneDetachesIt() {
        let (vm, shapeId, lineId) = boundSetup()
        vm.moveObject(id: lineId, by: CGSize(width: 0, height: 200))
        #expect(line(vm, lineId).startBinding == nil)
        #expect(line(vm, lineId).startPoint == CGPoint(x: 100, y: 250))
        // and it no longer follows
        vm.moveObject(id: shapeId, by: CGSize(width: 10, height: 0))
        #expect(line(vm, lineId).startPoint == CGPoint(x: 100, y: 250))
    }

    @Test func movingLineWithTargetKeepsBinding() {
        let (vm, shapeId, lineId) = boundSetup()
        // Line first, then its target, in one batch (as a multi-selection drag does)
        vm.batchObjectChanges {
            vm.moveObject(id: lineId, by: CGSize(width: 0, height: 30))
            vm.moveObject(id: shapeId, by: CGSize(width: 0, height: 30))
        }
        #expect(line(vm, lineId).startBinding?.objectId == shapeId)
        #expect(line(vm, lineId).startPoint == CGPoint(x: 100, y: 80))
    }

    @Test func movingSelectionWithLineAndTargetKeepsBinding() {
        let (vm, shapeId, lineId) = boundSetup()
        vm.selectMultiple(ids: [shapeId, lineId])
        vm.moveSelectedObjects(by: CGSize(width: 25, height: 0))
        #expect(line(vm, lineId).startBinding?.objectId == shapeId)
        #expect(line(vm, lineId).startPoint == CGPoint(x: 125, y: 50))
        #expect(line(vm, lineId).endPoint == CGPoint(x: 325, y: 50))
    }

    @Test func undoingTargetMoveBringsLineBack() {
        let (vm, shapeId, lineId) = boundSetup()
        let before = vm.object(withId: shapeId)!.position
        vm.moveObject(id: shapeId, by: CGSize(width: 50, height: 0))
        let action = MoveObjectsAction(objectIds: [shapeId], beforePositions: [shapeId: before],
                                       afterPositions: [shapeId: CGPoint(x: 50, y: 0)])
        vm.batchObjectChanges { action.undo(on: vm) }
        #expect(line(vm, lineId).startPoint == CGPoint(x: 100, y: 50))
        #expect(line(vm, lineId).startBinding != nil)
    }

    @Test func deletingTargetKeepsLineInPlace() {
        let (vm, shapeId, lineId) = boundSetup()
        vm.removeObject(withId: shapeId)
        #expect(line(vm, lineId).startPoint == CGPoint(x: 100, y: 50))
    }
}

// MARK: - Path Arrowheads

@MainActor
struct PathArrowheadTests {
    private let open = PathObject(nodes: [
        PathNode(point: .zero), PathNode(point: CGPoint(x: 100, y: 0)), PathNode(point: CGPoint(x: 100, y: 80))
    ], endArrowHead: .filled)

    @Test func tangentsFollowFirstAndLastSegments() {
        #expect(abs(open.startTangent - .pi) < 0.001)       // points back, to the left
        #expect(abs(open.endTangent - .pi / 2) < 0.001)     // last leg heads down
    }

    @Test func curvedEndUsesItsHandle() {
        let curved = PathObject(nodes: [
            PathNode(point: .zero),
            PathNode(point: CGPoint(x: 100, y: 0), controlIn: CGPoint(x: 100, y: -50))
        ])
        #expect(abs(curved.endTangent - .pi / 2) < 0.001)   // arrives from the handle above
    }

    @Test func closedPathsShowNoArrowheads() {
        var closed = open
        closed.isClosed = true
        #expect(!closed.showsArrowHeads)
        #expect(closed.getCustomAttributes().isEmpty)
        #expect(open.showsArrowHeads)
    }

    @Test func solidHeadPullsStrokeBack() {
        let nodes = open.nodesShortenedForArrowHeads(start: 0, end: 10)
        #expect(nodes[2].point == CGPoint(x: 100, y: 70))
        #expect(nodes[0].point == .zero)
    }

    @Test func arrowheadsSetThroughCustomAttributesAndRoundTrip() throws {
        var p = open
        p.applyCustomAttributes(["startArrowHead": "circle", "endArrowHead": "none"])
        #expect(p.startArrowHead == .circle && p.endArrowHead == ArrowHead.none)
        let decoded = try JSONDecoder().decode(PathObject.self, from: JSONEncoder().encode(p))
        #expect(decoded.startArrowHead == .circle)
    }
}
