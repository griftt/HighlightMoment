import Testing
import Foundation
@testable import HighlightMoment

struct SessionAggregatorTests {
    private func clip(
        _ name: String,
        session: String,
        status: ClipSelectionStatus = .keep,
        group: String? = nil,
        needsReview: Bool = false,
        avatar: String? = nil,
        clipNumber: Int? = nil,
        sourceVideo: String? = nil,
        timestamp: Date = Date(timeIntervalSince1970: 0)
    ) -> HighlightClip {
        HighlightClip(
            title: name,
            videoURL: URL(fileURLWithPath: "/tmp/\(name).mp4"),
            thumbnail: nil,
            duration: 10,
            timestamp: timestamp,
            goalsCount: 1,
            sessionName: session,
            sourceVideoURL: sourceVideo.map { URL(fileURLWithPath: $0) },
            goalTimestamp: 1,
            playerGroupId: group,
            playerNeedsReview: needsReview,
            playerAvatarPath: avatar,
            clipNumber: clipNumber,
            selectionStatus: status
        )
    }

    @Test("场次统计包含待确认、球员、手动零片段组")
    func aggregates() {
        var meta = SessionGroupingMeta()
        meta.manualGroups = [ManualPlayerGroup(groupId: "manual-1", displayName: "老王", avatarPath: nil, slot: 1)]
        let clips = [
            clip("a", session: "S", status: .pending, group: "P1"),
            clip("b", session: "S", group: "P1"),
            clip("c", session: "T", group: "P2")
        ]
        let result = SessionAggregator.aggregate(clips: clips, metas: ["S": meta])
        #expect(result.count == 2)
        let s = result.first { $0.name == "S" }!
        #expect(s.clipCount == 2)
        #expect(s.pendingCount == 1)
        #expect(s.playerCount == 2) // P1 + 手动老王
        #expect(s.sourceVideoCount == 0)
    }

    @Test("需复核球员按组去重且不含干净手动组")
    func reviewPlayerCount() {
        var meta = SessionGroupingMeta()
        meta.manualGroups = [ManualPlayerGroup(groupId: "manual-1", displayName: "老王", avatarPath: nil, slot: 2)]
        let clips = [
            clip("a", session: "S", group: "P1", needsReview: true),
            clip("a2", session: "S", group: "P1", needsReview: true),
            clip("b", session: "S", group: "P2")
        ]
        let s = SessionAggregator.aggregate(clips: clips, metas: ["S": meta]).first { $0.name == "S" }!
        #expect(s.reviewPlayerCount == 1)
        #expect(s.playerCount == 3)
    }

    @Test("封面取最小编号，nil 编号排最后")
    func coverPrefersLowestClipNumber() {
        let clips = [
            clip("noNumber", session: "S", group: "P1"),
            clip("three", session: "S", group: "P1", clipNumber: 3),
            clip("one", session: "S", group: "P1", clipNumber: 1)
        ]
        let s = SessionAggregator.aggregate(clips: clips, metas: [:]).first!
        #expect(s.coverClip?.title == "one")
    }

    @Test("头像按首次出现去重")
    func avatarDedupe() {
        var meta = SessionGroupingMeta()
        meta.manualGroups = [ManualPlayerGroup(groupId: "manual-1", displayName: "老王", avatarPath: "B", slot: 2)]
        let clips = [
            clip("a", session: "S", group: "P1", avatar: "A"),
            clip("b", session: "S", group: "P2", avatar: "B"),
            clip("a2", session: "S", group: "P1", avatar: "A")
        ]
        let s = SessionAggregator.aggregate(clips: clips, metas: ["S": meta]).first!
        #expect(s.playerAvatars == ["A", "B"])
    }

    @Test("识别状态优先级 running > queued > done > notStarted")
    func statePrecedence() {
        var doneMeta = SessionGroupingMeta()
        doneMeta.lastGroupedAt = Date(timeIntervalSince1970: 10)

        let running = SessionAggregator.aggregate(
            clips: [clip("a", session: "R", group: "P1")],
            metas: ["R": doneMeta],
            running: ["R": (done: 1, total: 2)],
            queued: ["R"]
        ).first!
        #expect(running.groupingState == .running(done: 1, total: 2))

        let queued = SessionAggregator.aggregate(
            clips: [clip("b", session: "Q", group: "P1")],
            metas: ["Q": doneMeta],
            queued: ["Q"]
        ).first!
        #expect(queued.groupingState == .queued)

        let done = SessionAggregator.aggregate(
            clips: [clip("c", session: "D", group: "P1", needsReview: true)],
            metas: ["D": doneMeta]
        ).first!
        #expect(done.groupingState == .done(players: 1, reviewPlayers: 1, failedMessage: nil))

        var manualMeta = SessionGroupingMeta()
        manualMeta.manualGroups = [ManualPlayerGroup(groupId: "manual-1", displayName: "老王", avatarPath: nil, slot: 1)]
        let notStarted = SessionAggregator.aggregate(
            clips: [clip("d", session: "N", group: "P1")],
            metas: ["N": manualMeta]
        ).first!
        #expect(notStarted.groupingState == .notStarted(manualCount: 1))
    }

    @Test("主推顺序取场次最近一次分析时间")
    func ordersByMostRecentAnalysis() {
        let clips = [
            clip("old", session: "旧场次", timestamp: Date(timeIntervalSince1970: 100)),
            clip("new", session: "新场次", timestamp: Date(timeIntervalSince1970: 200))
        ]
        let result = SessionAggregator.aggregate(clips: clips, metas: [:])
        #expect(result.map(\.name) == ["新场次", "旧场次"])
    }

    @Test("同场次多片段时使用最晚时间参与排序")
    func usesLatestClipTimestampWithinSession() {
        let clips = [
            clip("mixed-old", session: "混合场次", timestamp: Date(timeIntervalSince1970: 100)),
            clip("mixed-new", session: "混合场次", timestamp: Date(timeIntervalSince1970: 900)),
            clip("middle", session: "中间场次", timestamp: Date(timeIntervalSince1970: 500))
        ]
        let result = SessionAggregator.aggregate(clips: clips, metas: [:])
        #expect(result.map(\.name) == ["混合场次", "中间场次"])
    }

    @Test("同日期场次按名称升序")
    func sameDateSortsByName() {
        let clips = [
            clip("a", session: "B", group: "P1"),
            clip("b", session: "A", group: "P1")
        ]
        let result = SessionAggregator.aggregate(clips: clips, metas: [:])
        #expect(result.map(\.name) == ["A", "B"])
    }
}
