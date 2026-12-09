//
//  SessionAggregator.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/12/9.
//

import Foundation

/// 场次的球员识别进度状态，供精彩库卡片展示。
enum SessionGroupingState: Equatable {
    case notStarted(manualCount: Int)
    case queued
    case running(done: Int, total: Int)
    case done(players: Int, reviewPlayers: Int, failedMessage: String?)
}

/// 单个场次的聚合统计。
struct SessionAggregate: Identifiable, Equatable {
    let name: String
    let clipCount: Int
    let playerCount: Int
    let pendingCount: Int
    let reviewPlayerCount: Int
    let sourceVideoCount: Int
    let totalDuration: TimeInterval
    let sessionDate: Date
    let coverClip: HighlightClip?
    let playerAvatars: [String]
    let groupingState: SessionGroupingState

    var id: String { name }
}

enum SessionAggregator {
    static func aggregate(
        clips: [HighlightClip],
        metas: [String: SessionGroupingMeta],
        running: [String: (done: Int, total: Int)] = [:],
        queued: Set<String> = []
    ) -> [SessionAggregate] {
        let grouped = Dictionary(grouping: clips, by: \.sessionName)
        return grouped.map { session, sessionClips in
            let meta = metas[session] ?? SessionGroupingMeta()
            let derivedGroups = Set(sessionClips.compactMap(\.playerGroupId))
            let manualGroups = meta.manualGroups.map(\.groupId)
            let allGroupIds = derivedGroups.union(manualGroups)
            let reviewGroupIds = Set(sessionClips.filter(\.playerNeedsReview).compactMap(\.playerGroupId))
            let reviewPlayers = allGroupIds.intersection(reviewGroupIds).count
            let state: SessionGroupingState
            if let progress = running[session] {
                state = .running(done: progress.done, total: progress.total)
            } else if queued.contains(session) {
                state = .queued
            } else if meta.lastGroupedAt != nil {
                state = .done(players: allGroupIds.count, reviewPlayers: reviewPlayers, failedMessage: nil)
            } else {
                state = .notStarted(manualCount: meta.manualGroups.count)
            }
            // 用最近一次分析时间，主推卡展示最新分析的场次（spec §2）
            let sessionDate = sessionClips.map(\.timestamp).max() ?? .distantPast
            let cover = sessionClips.sorted {
                let an = $0.clipNumber ?? Int.max
                let bn = $1.clipNumber ?? Int.max
                return an < bn
            }.first
            var seenAvatars = Set<String>()
            let playerAvatars = (
                sessionClips.compactMap(\.playerAvatarPath)
                    + meta.manualGroups.compactMap(\.avatarPath)
            ).filter { seenAvatars.insert($0).inserted }
            return SessionAggregate(
                name: session,
                clipCount: sessionClips.count,
                playerCount: allGroupIds.count,
                pendingCount: sessionClips.filter { $0.selectionStatus == .pending }.count,
                reviewPlayerCount: reviewPlayers,
                sourceVideoCount: Set(sessionClips.compactMap { $0.sourceVideoURL?.path }).count,
                totalDuration: sessionClips.map(\.duration).reduce(0, +),
                sessionDate: sessionDate,
                coverClip: cover,
                playerAvatars: playerAvatars,
                groupingState: state
            )
        }
        .sorted {
            if $0.sessionDate != $1.sessionDate { return $0.sessionDate > $1.sessionDate }
            return $0.name < $1.name
        }
    }
}
