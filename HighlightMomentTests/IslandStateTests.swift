//
//  IslandStateTests.swift
//  HighlightMomentTests
//

import XCTest
@testable import HighlightMoment

final class IslandStateTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_000_000)

    private func resolve(
        isProcessing: Bool = false,
        isPaused: Bool = false,
        progress: Double = 0.5,
        goalCount: Int = 3,
        appIsActive: Bool = true,
        windowIsMiniaturized: Bool = false,
        appIsHidden: Bool = false,
        outcome: IslandOutcome? = nil,
        outcomeAt: Date? = nil,
        now: Date? = nil,
        displayDuration: TimeInterval = IslandState.outcomeDisplayDuration
    ) -> IslandPhase {
        IslandState.phase(
            isProcessing: isProcessing,
            isPaused: isPaused,
            progress: progress,
            goalCount: goalCount,
            appIsActive: appIsActive,
            windowIsMiniaturized: windowIsMiniaturized,
            appIsHidden: appIsHidden,
            outcome: outcome,
            outcomeAt: outcomeAt,
            now: now ?? base,
            outcomeDisplayDuration: displayDuration
        )
    }

    func testHiddenWhileProcessingInForeground() {
        XCTAssertEqual(resolve(isProcessing: true), .hidden)
    }

    func testShowsRunningWhenAppIsInactive() {
        let phase = resolve(isProcessing: true, appIsActive: false)
        XCTAssertEqual(phase, .running(progress: 0.5, goalCount: 3, isPaused: false))
    }

    func testShowsRunningWhenWindowMiniaturized() {
        let phase = resolve(isProcessing: true, windowIsMiniaturized: true)
        XCTAssertEqual(phase, .running(progress: 0.5, goalCount: 3, isPaused: false))
    }

    func testShowsRunningWhenAppHidden() {
        let phase = resolve(isProcessing: true, appIsHidden: true)
        XCTAssertEqual(phase, .running(progress: 0.5, goalCount: 3, isPaused: false))
    }

    func testPausedFlagPropagates() {
        let phase = resolve(isProcessing: true, isPaused: true, appIsActive: false)
        XCTAssertEqual(phase, .running(progress: 0.5, goalCount: 3, isPaused: true))
    }

    func testCompletedShownWhileBackgrounded() {
        let phase = resolve(
            appIsActive: false,
            outcome: .completed(goalCount: 7),
            outcomeAt: base.addingTimeInterval(-1)
        )
        XCTAssertEqual(phase, .completed(goalCount: 7))
    }

    func testCompletedHiddenAfterDisplayDuration() {
        let phase = resolve(
            appIsActive: false,
            outcome: .completed(goalCount: 7),
            outcomeAt: base.addingTimeInterval(-3.1)
        )
        XCTAssertEqual(phase, .hidden)
    }

    func testCompletedHiddenWhenAppReturnsToForeground() {
        let phase = resolve(
            appIsActive: true,
            outcome: .completed(goalCount: 7),
            outcomeAt: base.addingTimeInterval(-1)
        )
        XCTAssertEqual(phase, .hidden)
    }

    func testFailedShownWhileBackgrounded() {
        let phase = resolve(
            windowIsMiniaturized: true,
            outcome: .failed,
            outcomeAt: base.addingTimeInterval(-0.5)
        )
        XCTAssertEqual(phase, .failed)
    }

    func testNoOutcomeStaysHidden() {
        XCTAssertEqual(resolve(), .hidden)
    }

    func testOutcomeWithoutTimestampStaysHidden() {
        XCTAssertEqual(resolve(appIsActive: false, outcome: .failed), .hidden)
    }
}
