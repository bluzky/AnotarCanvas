//
//  SmartGuidesTests.swift
//  AnotarCanvasTests
//

import Testing
import CoreGraphics
@testable import AnotarCanvas

struct SmartGuidesTests {
    let target = CGRect(x: 100, y: 200, width: 80, height: 40)

    @Test func snapsLeftEdgeWithinThreshold() {
        let result = SmartGuides.snap(
            moving: CGRect(x: 103, y: 0, width: 50, height: 50),
            against: [target], threshold: 6
        )
        #expect(result.offset.width == -3)
        #expect(result.offset.height == 0)
        #expect(result.guides == [AlignmentGuide(axis: .vertical, position: 100, start: 0, end: 240)])
    }

    @Test func noSnapOutsideThreshold() {
        let result = SmartGuides.snap(
            moving: CGRect(x: 120, y: 0, width: 10, height: 10),
            against: [target], threshold: 6
        )
        #expect(result == SnapResult())
    }

    @Test func snapsCenterToCenter() {
        // moving midX = 142, target midX = 140
        let result = SmartGuides.snap(
            moving: CGRect(x: 117, y: 0, width: 50, height: 50),
            against: [target], threshold: 6
        )
        #expect(result.offset.width == -2)
        #expect(result.guides.contains { $0.axis == .vertical && $0.position == 140 })
    }

    @Test func snapsRightEdgeToLeftEdge() {
        // moving maxX = 98, target minX = 100
        let result = SmartGuides.snap(
            moving: CGRect(x: 48, y: 300, width: 50, height: 50),
            against: [target], threshold: 6
        )
        #expect(result.offset.width == 2)
        #expect(result.guides.first?.position == 100)
    }

    @Test func picksClosestCandidate() {
        let near = CGRect(x: 0, y: 500, width: 10, height: 10)       // minX 0
        let far = CGRect(x: 5, y: 600, width: 10, height: 10)        // minX 5
        let result = SmartGuides.snap(
            moving: CGRect(x: 1, y: 0, width: 50, height: 50),
            against: [far, near], threshold: 6
        )
        #expect(result.offset.width == -1)
    }

    @Test func snapsBothAxesIndependently() {
        let other = CGRect(x: 400, y: 0, width: 20, height: 100)
        // left edge near target (x 100), top edge near other (y 0)
        let result = SmartGuides.snap(
            moving: CGRect(x: 104, y: 3, width: 30, height: 30),
            against: [target, other], threshold: 6
        )
        #expect(result.offset == CGSize(width: -4, height: -3))
        #expect(result.guides.contains { $0.axis == .vertical && $0.position == 100 })
        #expect(result.guides.contains { $0.axis == .horizontal && $0.position == 0 })
    }

    @Test func guideSpansAllAlignedTargets() {
        let above = CGRect(x: 100, y: -100, width: 20, height: 20)
        let result = SmartGuides.snap(
            moving: CGRect(x: 101, y: 0, width: 50, height: 50),
            against: [target, above], threshold: 6
        )
        let guide = result.guides.first { $0.axis == .vertical && $0.position == 100 }
        #expect(guide?.start == -100)
        #expect(guide?.end == 240)
    }

    @Test func emptyTargetsDoNothing() {
        let result = SmartGuides.snap(moving: target, against: [], threshold: 6)
        #expect(result == SnapResult())
    }
}

struct SmartGuidesValueTests {
    let target = CGRect(x: 100, y: 200, width: 80, height: 40)   // x lines 100/140/180, y 200/220/240

    @Test func snapsValueToClosestLine() {
        #expect(SmartGuides.snapValue(183, axis: .vertical, against: [target], threshold: 6) == 180)
        #expect(SmartGuides.snapValue(137, axis: .vertical, against: [target], threshold: 6) == 140)
        #expect(SmartGuides.snapValue(218, axis: .horizontal, against: [target], threshold: 6) == 220)
    }

    @Test func valueOutsideThresholdDoesNotSnap() {
        #expect(SmartGuides.snapValue(120, axis: .vertical, against: [target], threshold: 6) == nil)
    }

    @Test func guideAtAlignedLineSpansRectAndTarget() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 50)       // maxX 100 meets target minX
        let guide = SmartGuides.guide(at: 100, axis: .vertical, spanning: rect, targets: [target])
        #expect(guide == AlignmentGuide(axis: .vertical, position: 100, start: 0, end: 240))
    }

    @Test func noGuideWhenNothingAligned() {
        let rect = CGRect(x: 0, y: 0, width: 50, height: 50)
        #expect(SmartGuides.guide(at: 50, axis: .vertical, spanning: rect, targets: [target]) == nil)
    }
}
