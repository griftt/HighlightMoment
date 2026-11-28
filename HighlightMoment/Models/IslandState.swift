//
//  IslandState.swift
//  HighlightMoment
//
//  后台分析灵动岛的状态推导（纯逻辑，便于单测）
//

import Foundation

/// 一次分析结束后的结果
enum IslandOutcome: Equatable {
    case completed(goalCount: Int)
    case failed
}

/// 灵动岛当前应展示的阶段
enum IslandPhase: Equatable {
    case hidden
    case running(progress: Double, goalCount: Int, isPaused: Bool)
    case completed(goalCount: Int)
    case failed
}

enum IslandState {

    /// 「完成 / 中断」提示的停留时长
    static let outcomeDisplayDuration: TimeInterval = 3

    /// 根据分析状态与 App 前后台状态，推导灵动岛该显示什么。
    /// 只有 App 退到后台（失焦 / 最小化 / 隐藏）时才显示。
    static func phase(
        isProcessing: Bool,
        isPaused: Bool,
        progress: Double,
        goalCount: Int,
        appIsActive: Bool,
        windowIsMiniaturized: Bool,
        appIsHidden: Bool,
        outcome: IslandOutcome?,
        outcomeAt: Date?,
        now: Date,
        outcomeDisplayDuration: TimeInterval = IslandState.outcomeDisplayDuration
    ) -> IslandPhase {
        let appIsInBackground = !appIsActive || windowIsMiniaturized || appIsHidden

        if isProcessing {
            guard appIsInBackground else { return .hidden }
            return .running(progress: progress, goalCount: goalCount, isPaused: isPaused)
        }

        guard appIsInBackground,
              let outcome,
              let outcomeAt,
              now.timeIntervalSince(outcomeAt) < outcomeDisplayDuration else {
            return .hidden
        }

        switch outcome {
        case .completed(let goalCount):
            return .completed(goalCount: goalCount)
        case .failed:
            return .failed
        }
    }
}
