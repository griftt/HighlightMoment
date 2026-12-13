import Foundation

public enum GoalVerdict: String, Codable, Sendable, Equatable {
    case made
    case ambiguous
    /// 强反证判定为未进；不生成片段，仅写调试日志
    case missed
}

public enum GoalStage2Outcome: String, Codable, Sendable, Equatable {
    // 会落成 pending 片段
    case ballLost
    case insufficientFrames
    case insufficientDrop
    case trackBroken
    // 强反证，仅调试日志
    case rebound
    case lateralExit
    case driftExceeded
    // 正常进球
    case confirmed
}

public struct GoalEvidence: Codable, Sendable, Equatable {
    public let stage1Passed: Bool
    public let entryOffset: Double?
    public let stage2Outcome: GoalStage2Outcome
    public let belowZoneFrames: Int?
    public let dropDistance: Double?
    public let horizontalDrift: Double?
    /// 篮网像素复核的平均活动像素比例；仅在开启复核时写入
    public let netMotionScore: Double?

    public init(
        stage1Passed: Bool,
        entryOffset: Double?,
        stage2Outcome: GoalStage2Outcome,
        belowZoneFrames: Int?,
        dropDistance: Double?,
        horizontalDrift: Double?,
        netMotionScore: Double? = nil
    ) {
        self.stage1Passed = stage1Passed
        self.entryOffset = entryOffset
        self.stage2Outcome = stage2Outcome
        self.belowZoneFrames = belowZoneFrames
        self.dropDistance = dropDistance
        self.horizontalDrift = horizontalDrift
        self.netMotionScore = netMotionScore
    }
}
