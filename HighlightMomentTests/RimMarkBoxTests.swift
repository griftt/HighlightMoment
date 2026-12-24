//
//  RimMarkBoxTests.swift
//  HighlightMomentTests
//

import XCTest
@testable import HighlightMoment

final class RimMarkBoxTests: XCTestCase {

    func testRotated180MapsToOppositeCorner() {
        let box = RimMarkBox(rect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
        let rotated = box.rotated180().rect
        XCTAssertEqual(rotated.minX, 0.6, accuracy: 1e-9)
        XCTAssertEqual(rotated.minY, 0.4, accuracy: 1e-9)
        XCTAssertEqual(rotated.width, 0.3, accuracy: 1e-9)
        XCTAssertEqual(rotated.height, 0.4, accuracy: 1e-9)
    }

    func testRotatedTwiceReturnsOriginal() {
        let box = RimMarkBox(rect: CGRect(x: 0.12, y: 0.34, width: 0.21, height: 0.08))
        let twice = box.rotated180().rotated180()
        XCTAssertEqual(twice.rect.minX, box.rect.minX, accuracy: 1e-9)
        XCTAssertEqual(twice.rect.minY, box.rect.minY, accuracy: 1e-9)
        XCTAssertEqual(twice.rect.width, box.rect.width, accuracy: 1e-9)
        XCTAssertEqual(twice.rect.height, box.rect.height, accuracy: 1e-9)
    }

    func testUsableRequiresMinimumSide() {
        XCTAssertFalse(RimMarkBox(rect: CGRect(x: 0.5, y: 0.5, width: 0.002, height: 0.1)).isUsable)
        XCTAssertFalse(RimMarkBox(rect: CGRect(x: 0.5, y: 0.5, width: 0.1, height: 0.002)).isUsable)
        XCTAssertTrue(RimMarkBox(rect: CGRect(x: 0.5, y: 0.5, width: 0.02, height: 0.006)).isUsable)
        XCTAssertTrue(RimMarkBox(rect: CGRect(x: 0.5, y: 0.5, width: 0.05, height: 0.05)).isUsable)
    }

    func testFromDragOrdersCorners() {
        let box = RimMarkBox.fromDrag(CGPoint(x: 0.4, y: 0.5), CGPoint(x: 0.2, y: 0.3))
        XCTAssertEqual(box.rect.minX, 0.2, accuracy: 1e-9)
        XCTAssertEqual(box.rect.minY, 0.3, accuracy: 1e-9)
        XCTAssertEqual(box.rect.width, 0.2, accuracy: 1e-9)
        XCTAssertEqual(box.rect.height, 0.2, accuracy: 1e-9)
    }

    func testFromDragClampsToFrame() {
        let box = RimMarkBox.fromDrag(CGPoint(x: -0.1, y: -0.1), CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(box.rect.minX, 0, accuracy: 1e-9)
        XCTAssertEqual(box.rect.minY, 0, accuracy: 1e-9)
        XCTAssertEqual(box.rect.maxX, 0.5, accuracy: 1e-9)
    }

    func testFromViewRectMapsIntoNormalizedSpace() {
        let imageFrame = CGRect(x: 100, y: 50, width: 400, height: 200)
        let viewRect = CGRect(x: 200, y: 100, width: 100, height: 50)
        let box = RimMarkBox.fromViewRect(viewRect, imageFrame: imageFrame)
        XCTAssertNotNil(box)
        XCTAssertEqual(box!.rect.minX, 0.25, accuracy: 1e-9)
        XCTAssertEqual(box!.rect.minY, 0.25, accuracy: 1e-9)
        XCTAssertEqual(box!.rect.width, 0.25, accuracy: 1e-9)
        XCTAssertEqual(box!.rect.height, 0.25, accuracy: 1e-9)
    }

    func testFromViewRectRejectsTinyDrag() {
        let imageFrame = CGRect(x: 0, y: 0, width: 400, height: 200)
        let viewRect = CGRect(x: 100, y: 100, width: 1, height: 0.5)
        XCTAssertNil(RimMarkBox.fromViewRect(viewRect, imageFrame: imageFrame))
    }

    func testViewRectRoundTrips() {
        let imageFrame = CGRect(x: 20, y: 10, width: 320, height: 180)
        let original = RimMarkBox(rect: CGRect(x: 0.25, y: 0.5, width: 0.2, height: 0.1))
        let back = RimMarkBox.fromViewRect(original.viewRect(in: imageFrame), imageFrame: imageFrame)
        XCTAssertEqual(back!.rect.minX, original.rect.minX, accuracy: 1e-9)
        XCTAssertEqual(back!.rect.minY, original.rect.minY, accuracy: 1e-9)
    }
}
