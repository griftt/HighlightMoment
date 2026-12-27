#if os(iOS)
//
//  IOSLibraryModels.swift
//  HighlightMoment
//
//  iOS V1 精彩库、球员分组与导出数据模型（完全独立于 macOS 共享层临时污染文件）
//

import Foundation
import CoreGraphics
import VideoAnalysisSDK

// MARK: - Session Grouping State

enum IOSSessionGroupingState: Equatable, Sendable {
    case notStarted(manualCount: Int)
    case queued
    case running(done: Int, total: Int)
    case done(players: Int, reviewPlayers: Int, failedMessage: String?)
}

// MARK: - Clip Filter & Export Scope

enum IOSClipFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case keep
    case pending
    case excluded

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .all: return "ios_review_filter_all"
        case .keep: return "ios_review_filter_keep"
        case .pending: return "ios_review_filter_pending"
        case .excluded: return "ios_review_filter_excluded"
        }
    }
}

enum IOSExportScope: String, CaseIterable, Identifiable, Sendable {
    case singleClip
    case fullGame
    case perPlayer

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .singleClip: return "ios_export_scope_single"
        case .fullGame: return "ios_export_scope_full_game"
        case .perPlayer: return "ios_export_scope_per_player"
        }
    }
}

// MARK: - Clip Item

/// iOS 端持久化精彩片段模型。
/// 注：`VideoClipService` 已将 `rotate180` 烘焙进导出切片的 `preferredTransform`，
/// 因此 `videoURL` 已为正立方向，播放与二次合并导出时禁止重复旋转 180°。
struct IOSClipItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var sessionName: String
    /// 相对于 `Application Support/HighlightMomentIOS/` 的路径（运行时解析，禁止持久化沙盒容器绝对路径）
    var relativeVideoPath: String
    var clipNumber: Int
    var duration: TimeInterval
    var timestamp: TimeInterval
    var goalTimestamp: TimeInterval
    var leadTime: TimeInterval
    var trailTime: TimeInterval
    var rotate180: Bool
    /// 锁定的篮筐归一化区域（左上角原点 0~1），分组时用于推导 rimAnchor
    var rimBox: CGRect?
    /// 源视频相对 `Application Support/HighlightMomentIOS/` 的路径
    var sourceVideoRelativePath: String?
    var selectionStatus: ClipSelectionStatus
    var selectionStatusBeforeExclusion: ClipSelectionStatus?
    var playerGroupId: String?
    var playerGroupName: String?
    var playerNeedsReview: Bool
    /// 相对于 `Application Support/HighlightMomentIOS/` 的球员头像路径
    var playerAvatarRelativePath: String?
    var playerAssignmentSource: PlayerAssignmentSource
    var verdict: GoalVerdict
    var createdAt: Date

    var videoURL: URL {
        IOSAppPaths.resolve(relativePath: relativeVideoPath)
    }

    var sourceVideoURL: URL? {
        guard let sourceVideoRelativePath else { return nil }
        let trimmed = sourceVideoRelativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return IOSAppPaths.resolve(relativePath: trimmed)
    }

    var playerAvatarURL: URL? {
        guard let playerAvatarRelativePath, !playerAvatarRelativePath.isEmpty else { return nil }
        return IOSAppPaths.resolve(relativePath: playerAvatarRelativePath)
    }

    var displayPlayerName: String? {
        guard let name = playerGroupName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else {
            return playerGroupId
        }
        return name
    }

    var displayClipLabel: String {
        IOSLocalization.t("ios_review_clip_number", clipNumber)
    }

    var isSelectedForExport: Bool {
        selectionStatus == .keep
    }

    init(
        id: UUID = UUID(),
        sessionName: String,
        relativeVideoPath: String,
        clipNumber: Int,
        duration: TimeInterval,
        timestamp: TimeInterval,
        goalTimestamp: TimeInterval,
        leadTime: TimeInterval,
        trailTime: TimeInterval,
        rotate180: Bool,
        rimBox: CGRect? = nil,
        sourceVideoRelativePath: String? = nil,
        selectionStatus: ClipSelectionStatus = .keep,
        selectionStatusBeforeExclusion: ClipSelectionStatus? = nil,
        playerGroupId: String? = nil,
        playerGroupName: String? = nil,
        playerNeedsReview: Bool = false,
        playerAvatarRelativePath: String? = nil,
        playerAssignmentSource: PlayerAssignmentSource = .auto,
        verdict: GoalVerdict = .made,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.sessionName = sessionName
        self.relativeVideoPath = relativeVideoPath
        self.clipNumber = clipNumber
        self.duration = duration
        self.timestamp = timestamp
        self.goalTimestamp = goalTimestamp
        self.leadTime = leadTime
        self.trailTime = trailTime
        self.rotate180 = rotate180
        self.rimBox = rimBox
        self.sourceVideoRelativePath = sourceVideoRelativePath
        self.selectionStatus = selectionStatus
        self.selectionStatusBeforeExclusion = selectionStatusBeforeExclusion
        self.playerGroupId = playerGroupId
        self.playerGroupName = playerGroupName
        self.playerNeedsReview = playerNeedsReview
        self.playerAvatarRelativePath = playerAvatarRelativePath
        self.playerAssignmentSource = playerAssignmentSource
        self.verdict = verdict
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        sessionName = try c.decode(String.self, forKey: .sessionName)
        relativeVideoPath = try c.decode(String.self, forKey: .relativeVideoPath)
        clipNumber = try c.decodeIfPresent(Int.self, forKey: .clipNumber) ?? 1
        duration = try c.decodeIfPresent(TimeInterval.self, forKey: .duration) ?? 0
        timestamp = try c.decodeIfPresent(TimeInterval.self, forKey: .timestamp) ?? 0
        goalTimestamp = try c.decodeIfPresent(TimeInterval.self, forKey: .goalTimestamp) ?? 0
        leadTime = try c.decodeIfPresent(TimeInterval.self, forKey: .leadTime) ?? 4.0
        trailTime = try c.decodeIfPresent(TimeInterval.self, forKey: .trailTime) ?? 2.0
        rotate180 = try c.decodeIfPresent(Bool.self, forKey: .rotate180) ?? false
        rimBox = try c.decodeIfPresent(CGRect.self, forKey: .rimBox)
        sourceVideoRelativePath = try c.decodeIfPresent(String.self, forKey: .sourceVideoRelativePath)
        selectionStatus = try c.decodeIfPresent(ClipSelectionStatus.self, forKey: .selectionStatus) ?? .keep
        selectionStatusBeforeExclusion = try c.decodeIfPresent(
            ClipSelectionStatus.self,
            forKey: .selectionStatusBeforeExclusion
        )
        playerGroupId = try c.decodeIfPresent(String.self, forKey: .playerGroupId)
        playerGroupName = try c.decodeIfPresent(String.self, forKey: .playerGroupName)
        playerNeedsReview = try c.decodeIfPresent(Bool.self, forKey: .playerNeedsReview) ?? false
        playerAvatarRelativePath = try c.decodeIfPresent(String.self, forKey: .playerAvatarRelativePath)
        playerAssignmentSource = try c.decodeIfPresent(
            PlayerAssignmentSource.self,
            forKey: .playerAssignmentSource
        ) ?? .auto
        verdict = try c.decodeIfPresent(GoalVerdict.self, forKey: .verdict) ?? .made
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

// MARK: - Player Group

struct IOSPlayerGroup: Identifiable, Codable, Equatable, Sendable {
    let groupId: String
    var displayName: String
    /// 相对于 `Application Support/HighlightMomentIOS/` 的头像路径
    var avatarRelativePath: String?
    var slot: Int?
    var isManual: Bool
    var clipCount: Int
    var needsReviewCount: Int

    var id: String { groupId }

    var avatarURL: URL? {
        guard let avatarRelativePath, !avatarRelativePath.isEmpty else { return nil }
        return IOSAppPaths.resolve(relativePath: avatarRelativePath)
    }

    init(
        groupId: String,
        displayName: String,
        avatarRelativePath: String? = nil,
        slot: Int? = nil,
        isManual: Bool = false,
        clipCount: Int = 0,
        needsReviewCount: Int = 0
    ) {
        self.groupId = groupId
        self.displayName = displayName
        self.avatarRelativePath = avatarRelativePath
        self.slot = slot
        self.isManual = isManual
        self.clipCount = clipCount
        self.needsReviewCount = needsReviewCount
    }
}

// MARK: - Session Aggregate

struct IOSSessionAggregate: Identifiable, Equatable, Sendable {
    let name: String
    let clipCount: Int
    let keepCount: Int
    let pendingCount: Int
    let excludedCount: Int
    let playerCount: Int
    let reviewPlayerCount: Int
    let totalDuration: TimeInterval
    let sessionDate: Date
    let coverClipURL: URL?
    let playerAvatarURLs: [URL]
    let groupingState: IOSSessionGroupingState

    var id: String { name }
}

// MARK: - Library Persistence Envelope

struct IOSLibraryPersistenceModel: Codable, Equatable, Sendable {
    var version: Int = 1
    var clips: [IOSClipItem]
}
#endif
