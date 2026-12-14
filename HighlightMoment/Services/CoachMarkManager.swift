//
//  CoachMarkManager.swift
//  HighlightMoment
//
//  聚光灯气泡引导状态机与版本化已读持久化
//

import SwiftUI

@MainActor
final class CoachMarkManager: ObservableObject {
    @Published private(set) var activeTour: CoachMarkTour?
    @Published private(set) var currentStepIndex: Int = 0
    @Published private(set) var targetFrames: [CoachMarkTargetID: CoachMarkTargetFrame] = [:]

    private let defaults: UserDefaults
    private let keyPrefix: String

    init(
        defaults: UserDefaults = .standard,
        keyPrefix: String = "ui.coachMark.completed."
    ) {
        self.defaults = defaults
        self.keyPrefix = keyPrefix
    }

    var isPresenting: Bool {
        activeTour != nil && currentStep != nil
    }

    var currentStep: CoachMarkStep? {
        guard let tour = activeTour,
              currentStepIndex >= 0,
              currentStepIndex < tour.steps.count else {
            return nil
        }
        return tour.steps[currentStepIndex]
    }

    var stepCount: Int {
        activeTour?.steps.count ?? 0
    }

    var isLastStep: Bool {
        guard let tour = activeTour, !tour.steps.isEmpty else { return true }
        return currentStepIndex >= tour.steps.count - 1
    }

    var progressText: String {
        guard stepCount > 0 else { return "" }
        return "\(currentStepIndex + 1)/\(stepCount)"
    }

    // MARK: - 持久化查询与控制

    func storageKey(for tourID: String) -> String {
        "\(keyPrefix)\(tourID)"
    }

    func hasCompletedTour(_ tourID: String) -> Bool {
        defaults.bool(forKey: storageKey(for: tourID))
    }

    /// 若未完成且当前无其他引导在播放，则启动该引导
    @discardableResult
    func startIfNeeded(_ tour: CoachMarkTour) -> Bool {
        guard !tour.steps.isEmpty else { return false }
        guard !isPresenting else { return false }
        guard !hasCompletedTour(tour.id) else { return false }
        activeTour = tour
        currentStepIndex = 0
        return true
    }

    /// 启动引导；force = true 时忽略已读标记（用于设置页重看）
    @discardableResult
    func start(_ tour: CoachMarkTour, force: Bool = false) -> Bool {
        guard !tour.steps.isEmpty else { return false }
        if !force && hasCompletedTour(tour.id) {
            return false
        }
        activeTour = tour
        currentStepIndex = 0
        return true
    }

    /// 进入下一步；若已是最后一步则标记完成并关闭
    func next() {
        guard let tour = activeTour else { return }
        if currentStepIndex + 1 < tour.steps.count {
            currentStepIndex += 1
        } else {
            completeCurrentTour()
        }
    }

    /// 跳过整个引导并标记已读，避免下次重复打扰
    func skip() {
        completeCurrentTour()
    }

    /// 临时关闭引导但不写入已读标记（用于被紧急弹窗打断场景）
    func dismissWithoutCompleting() {
        activeTour = nil
        currentStepIndex = 0
    }

    /// 清除指定引导的已读状态
    func resetTour(_ tourID: String) {
        defaults.removeObject(forKey: storageKey(for: tourID))
    }

    // MARK: - 目标坐标注册表

    func updateTargetFrame(
        id: CoachMarkTargetID,
        globalRect: CGRect,
        cornerRadius: CGFloat,
        padding: CGFloat
    ) {
        guard globalRect.width > 0, globalRect.height > 0 else { return }
        let next = CoachMarkTargetFrame(
            globalRect: globalRect,
            cornerRadius: cornerRadius,
            padding: padding
        )
        if targetFrames[id] != next {
            targetFrames[id] = next
        }
    }

    func removeTargetFrame(id: CoachMarkTargetID) {
        targetFrames.removeValue(forKey: id)
    }

    private func completeCurrentTour() {
        if let tour = activeTour {
            defaults.set(true, forKey: storageKey(for: tour.id))
        }
        activeTour = nil
        currentStepIndex = 0
    }
}

extension Notification.Name {
    /// 从设置页或其他入口触发重播工作台功能引导
    static let replayDashboardTour = Notification.Name("replayDashboardTour")
}
