//
//  CoachMarkTests.swift
//  HighlightMomentTests
//

import XCTest
@testable import HighlightMoment

final class CoachMarkTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "CoachMarkTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        if let suiteName {
            defaults.removePersistentDomain(forName: suiteName)
        }
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    // MARK: - CoachMarkManager 状态机与持久化

    @MainActor
    func testDashboardTourStepsAndProgression() {
        let manager = CoachMarkManager(defaults: defaults)
        let tour = CoachMarkTour.dashboardOnboarding

        XCTAssertEqual(tour.steps.count, 4)
        XCTAssertFalse(manager.isPresenting)
        XCTAssertFalse(manager.hasCompletedTour(tour.id))

        XCTAssertTrue(manager.startIfNeeded(tour))
        XCTAssertTrue(manager.isPresenting)
        XCTAssertEqual(manager.progressText, "1/4")
        XCTAssertFalse(manager.isLastStep)
        XCTAssertEqual(manager.currentStep?.targetID, .dashboardImportZone)

        manager.next()
        XCTAssertEqual(manager.progressText, "2/4")
        XCTAssertEqual(manager.currentStep?.targetID, .dashboardCameraGuide)

        manager.next()
        XCTAssertEqual(manager.progressText, "3/4")
        XCTAssertEqual(manager.currentStep?.targetID, .sidebarLibrary)

        manager.next()
        XCTAssertEqual(manager.progressText, "4/4")
        XCTAssertTrue(manager.isLastStep)
        XCTAssertEqual(manager.currentStep?.targetID, .sidebarSettings)

        // 最后一步再点 next 完成并持久化
        manager.next()
        XCTAssertFalse(manager.isPresenting)
        XCTAssertTrue(manager.hasCompletedTour(tour.id))

        // 已完成后 startIfNeeded 不再重复弹出
        XCTAssertFalse(manager.startIfNeeded(tour))
        XCTAssertFalse(manager.isPresenting)

        // force = true 允许设置页手动重看
        XCTAssertTrue(manager.start(tour, force: true))
        XCTAssertTrue(manager.isPresenting)
        XCTAssertEqual(manager.progressText, "1/4")
    }

    @MainActor
    func testSkipMarksTourCompleted() {
        let manager = CoachMarkManager(defaults: defaults)
        let tour = CoachMarkTour.dashboardOnboarding

        XCTAssertTrue(manager.startIfNeeded(tour))
        manager.skip()

        XCTAssertFalse(manager.isPresenting)
        XCTAssertTrue(manager.hasCompletedTour(tour.id))
        XCTAssertFalse(manager.startIfNeeded(tour))
    }

    @MainActor
    func testDismissWithoutCompletingDoesNotPersist() {
        let manager = CoachMarkManager(defaults: defaults)
        let tour = CoachMarkTour.dashboardOnboarding

        XCTAssertTrue(manager.startIfNeeded(tour))
        manager.dismissWithoutCompleting()

        XCTAssertFalse(manager.isPresenting)
        XCTAssertFalse(manager.hasCompletedTour(tour.id))
        XCTAssertTrue(manager.startIfNeeded(tour))
    }

    @MainActor
    func testResetTourClearsCompletionState() {
        let manager = CoachMarkManager(defaults: defaults)
        let tour = CoachMarkTour.dashboardOnboarding

        _ = manager.startIfNeeded(tour)
        manager.skip()
        XCTAssertTrue(manager.hasCompletedTour(tour.id))

        manager.resetTour(tour.id)
        XCTAssertFalse(manager.hasCompletedTour(tour.id))
        XCTAssertTrue(manager.startIfNeeded(tour))
    }

    // MARK: - CoachMarkLayoutEngine 自动避让与箭头对齐

    func testLayoutHonorsPreferredPlacementWhenSpaceIsSufficient() {
        let layout = CoachMarkLayoutEngine.computeLayout(
            targetRect: CGRect(x: 340, y: 120, width: 400, height: 220),
            containerSize: CGSize(width: 1100, height: 720),
            bubbleSize: CGSize(width: 312, height: 150),
            preferredPlacement: .bottom
        )

        XCTAssertEqual(layout.placement, .bottom)
        XCTAssertGreaterThanOrEqual(layout.origin.y, 340)
        XCTAssertEqual(layout.arrowOffset, 0, accuracy: 0.5)
    }

    func testLayoutFlipsToOppositeWhenPreferredEdgeClips() {
        // 目标紧贴底部，首选 .bottom 放不下，应自动翻到 .top
        let layout = CoachMarkLayoutEngine.computeLayout(
            targetRect: CGRect(x: 420, y: 630, width: 160, height: 40),
            containerSize: CGSize(width: 1000, height: 700),
            bubbleSize: CGSize(width: 312, height: 150),
            preferredPlacement: .bottom
        )

        XCTAssertEqual(layout.placement, .top)
        XCTAssertLessThan(layout.origin.y + 150, 630)
    }

    func testLayoutClampsBubbleInsideContainerAndAdjustsArrowOffset() {
        // 目标靠左边缘（侧边栏顶部附近），气泡向下弹出时应被钳位在左侧安全边距内，箭头向左偏移指向目标中心
        let layout = CoachMarkLayoutEngine.computeLayout(
            targetRect: CGRect(x: 12, y: 80, width: 100, height: 36),
            containerSize: CGSize(width: 1000, height: 700),
            bubbleSize: CGSize(width: 312, height: 150),
            preferredPlacement: .bottom,
            edgeMargin: 16
        )

        XCTAssertEqual(layout.origin.x, 16, accuracy: 0.5)
        XCTAssertLessThan(layout.arrowOffset, 0)
    }

    func testLayoutTrailingPlacementForSidebarTargets() {
        let layout = CoachMarkLayoutEngine.computeLayout(
            targetRect: CGRect(x: 12, y: 140, width: 200, height: 38),
            containerSize: CGSize(width: 1000, height: 700),
            bubbleSize: CGSize(width: 312, height: 150),
            preferredPlacement: .trailing
        )

        XCTAssertEqual(layout.placement, .trailing)
        XCTAssertGreaterThan(layout.origin.x, 212)
        XCTAssertGreaterThanOrEqual(layout.origin.y, 16)
    }
}
