//
//  RimMarkSetTests.swift
//  HighlightMomentTests
//

import XCTest
@testable import HighlightMoment

final class RimMarkSetTests: XCTestCase {

    private func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 0.1, _ h: CGFloat = 0.1) -> RimMarkBox {
        RimMarkBox(rect: CGRect(x: x, y: y, width: w, height: h))
    }

    func testTierThresholds() {
        var set = RimMarkSet()
        XCTAssertEqual(set.tier, .none)

        set.set(box(0.5, 0.5), at: 1)
        XCTAssertEqual(set.tier, .usable)

        for i in 2...RimMarkSet.standardCount { set.set(box(0.5, 0.5), at: TimeInterval(i)) }
        XCTAssertEqual(set.tier, .standard)

        for i in (RimMarkSet.standardCount + 1)...RimMarkSet.excellentCount {
            set.set(box(0.5, 0.5), at: TimeInterval(i))
        }
        XCTAssertEqual(set.tier, .excellent)

        for i in (RimMarkSet.excellentCount + 1)...RimMarkSet.perfectCount {
            set.set(box(0.5, 0.5), at: TimeInterval(i))
        }
        XCTAssertEqual(set.tier, .perfect)
        XCTAssertEqual(set.marksToNextTier, 0)
        XCTAssertNil(set.nextTier)
    }

    func testMinimumRequirementIsThreeMarks() {
        XCTAssertEqual(ImportSession.minimumRimMarks, 3)
        XCTAssertEqual(RimMarkSet.standardCount, ImportSession.minimumRimMarks)
    }

    func testMarksToNextTier() {
        var set = RimMarkSet()
        XCTAssertEqual(set.marksToNextTier, RimMarkSet.standardCount)   // → standard
        set.set(box(0.5, 0.5), at: 1)
        XCTAssertEqual(set.marksToNextTier, RimMarkSet.standardCount - 1)

        for i in 2...RimMarkSet.standardCount { set.set(box(0.5, 0.5), at: TimeInterval(i)) }
        XCTAssertEqual(set.tier, .standard)
        XCTAssertEqual(set.marksToNextTier, RimMarkSet.excellentCount - RimMarkSet.standardCount)   // → excellent
    }

    func testNextTierProgression() {
        var set = RimMarkSet()
        XCTAssertEqual(set.nextTier, .standard)
        for i in 1...RimMarkSet.standardCount { set.set(box(0.5, 0.5), at: TimeInterval(i)) }
        XCTAssertEqual(set.nextTier, .excellent)
        for i in (RimMarkSet.standardCount + 1)...RimMarkSet.excellentCount { set.set(box(0.5, 0.5), at: TimeInterval(i)) }
        XCTAssertEqual(set.nextTier, .perfect)
    }

    func testSuggestedFrameCountIsSixteen() {
        XCTAssertEqual(RimMarkSet.suggestedFrames, 16)
        XCTAssertLessThan(RimMarkSet.perfectCount, RimMarkSet.suggestedFrames)
    }

    func testMergedBoxIsPerEdgeMedian() {
        var set = RimMarkSet()
        // 三个框，第三个明显偏大，中位数应忽略极端值
        set.set(RimMarkBox(rect: CGRect(x: 0.40, y: 0.20, width: 0.10, height: 0.06)), at: 1)
        set.set(RimMarkBox(rect: CGRect(x: 0.42, y: 0.22, width: 0.10, height: 0.06)), at: 2)
        set.set(RimMarkBox(rect: CGRect(x: 0.90, y: 0.90, width: 0.05, height: 0.05)), at: 3)
        let merged = set.mergedBox!
        XCTAssertEqual(merged.rect.minX, 0.42, accuracy: 1e-9)
        XCTAssertEqual(merged.rect.minY, 0.22, accuracy: 1e-9)
    }

    func testConsistencyDetectsOutlier() {
        var set = RimMarkSet()
        set.set(box(0.40, 0.40), at: 1)
        set.set(box(0.41, 0.41), at: 2)
        XCTAssertTrue(set.isConsistent)

        set.set(box(0.80, 0.80), at: 3)
        XCTAssertFalse(set.isConsistent)
    }

    func testSetReplacesSameTime() {
        var set = RimMarkSet()
        set.set(box(0.1, 0.1), at: 5)
        set.set(box(0.3, 0.3), at: 5)
        XCTAssertEqual(set.count, 1)
        XCTAssertEqual(set.box(at: 5)!.rect.minX, 0.3, accuracy: 1e-9)
    }

    func testRemove() {
        var set = RimMarkSet()
        set.set(box(0.1, 0.1), at: 1)
        set.set(box(0.2, 0.2), at: 2)
        set.remove(at: 1)
        XCTAssertEqual(set.count, 1)
        XCTAssertNil(set.box(at: 1))
    }

    func testPruneDropsMarksOutsideRange() {
        var set = RimMarkSet()
        set.set(box(0.1, 0.1), at: 5)
        set.set(box(0.1, 0.1), at: 15)
        set.set(box(0.1, 0.1), at: 25)

        set.prune(to: 10...20)

        XCTAssertEqual(set.count, 1)
        XCTAssertNil(set.box(at: 5))
        XCTAssertNotNil(set.box(at: 15))
        XCTAssertNil(set.box(at: 25))
    }

    func testPruneKeepsBoundaryMarks() {
        var set = RimMarkSet()
        set.set(box(0.1, 0.1), at: 10)
        set.set(box(0.1, 0.1), at: 20)

        set.prune(to: 10...20)

        XCTAssertEqual(set.count, 2)
    }
}
