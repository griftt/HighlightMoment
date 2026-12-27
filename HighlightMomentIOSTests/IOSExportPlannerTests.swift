import Foundation
import Testing
@testable import HighlightMomentIOS

@MainActor
struct IOSExportPlannerTests {
    private func makeClip(
        number: Int,
        goalTimestamp: TimeInterval,
        status: ClipSelectionStatus,
        playerGroupId: String? = nil,
        playerName: String? = nil,
        session: String = "Game_20261226"
    ) -> IOSClipItem {
        IOSClipItem(
            sessionName: session,
            relativeVideoPath: "Clips/\(session)/goal_\(number).mp4",
            clipNumber: number,
            duration: 6.0,
            timestamp: goalTimestamp,
            goalTimestamp: goalTimestamp,
            leadTime: 4.0,
            trailTime: 2.0,
            rotate180: false,
            selectionStatus: status,
            playerGroupId: playerGroupId,
            playerGroupName: playerName
        )
    }

    @Test("单条/整场/按球员导出计划均为原比例、跳过已剔除片段且按时间顺序排列")
    func singleFullGameAndPerPlayerPlansEnforceOriginalAspectSkipExcludedAndSortChronologically() {
        let clip3KeepA = makeClip(number: 3, goalTimestamp: 95.0, status: .keep, playerGroupId: "pA", playerName: "Player A")
        let clip1KeepA = makeClip(number: 1, goalTimestamp: 15.0, status: .keep, playerGroupId: "pA", playerName: "Player A")
        let clip2ExcludedA = makeClip(number: 2, goalTimestamp: 45.0, status: .excluded, playerGroupId: "pA", playerName: "Player A")
        let clip4PendingB = makeClip(number: 4, goalTimestamp: 120.0, status: .pending, playerGroupId: "pB", playerName: "Player B")
        let clip5KeepB = makeClip(number: 5, goalTimestamp: 150.0, status: .keep, playerGroupId: "pB", playerName: "Player B")
        let otherSessionClip = makeClip(number: 1, goalTimestamp: 5.0, status: .keep, playerGroupId: "pA", playerName: "Player A", session: "OtherGame")

        // 故意打乱输入顺序
        let shuffledClips = [clip5KeepB, clip3KeepA, clip2ExcludedA, otherSessionClip, clip4PendingB, clip1KeepA]

        // 1. 整场导出：强制原比例、仅包含本场 keep 片段（跳过 excluded 和 pending）、按时间/编号升序
        let fullPlan = IOSExportPlanner.makePlan(
            clips: shuffledClips,
            scope: .fullGame,
            sessionName: "Game_20261226",
            requestedAspectMode: .vertical9x16
        )
        #expect(fullPlan.aspectMode == .original)
        #expect(fullPlan.clips.map(\.clipNumber) == [1, 3, 5])
        #expect(fullPlan.clips.map(\.goalTimestamp) == [15.0, 95.0, 150.0])
        #expect(fullPlan.clips.allSatisfy { $0.selectionStatus == .keep })

        // 2. 按球员导出：强制原比例、跳过已剔除片段、按时间升序
        let playerAPlan = IOSExportPlanner.makePlan(
            clips: shuffledClips,
            scope: .perPlayer,
            sessionName: "Game_20261226",
            playerGroupId: "pA",
            requestedAspectMode: .vertical9x16
        )
        #expect(playerAPlan.aspectMode == .original)
        #expect(playerAPlan.clips.map(\.clipNumber) == [1, 3])
        #expect(playerAPlan.clips.map(\.goalTimestamp) == [15.0, 95.0])

        let playerBPlan = IOSExportPlanner.makePlan(
            clips: shuffledClips,
            scope: .perPlayer,
            sessionName: "Game_20261226",
            playerGroupId: "pB",
            requestedAspectMode: .vertical9x16
        )
        #expect(playerBPlan.aspectMode == .original)
        #expect(playerBPlan.clips.map(\.clipNumber) == [5])

        // 3. 单条导出：强制原比例、跳过已剔除片段
        let singleKeepPlan = IOSExportPlanner.makePlan(
            clips: shuffledClips,
            scope: .singleClip,
            sessionName: "Game_20261226",
            selectedClip: clip3KeepA,
            requestedAspectMode: .vertical9x16
        )
        #expect(singleKeepPlan.aspectMode == .original)
        #expect(singleKeepPlan.clips == [clip3KeepA])

        let singleExcludedPlan = IOSExportPlanner.makePlan(
            clips: shuffledClips,
            scope: .singleClip,
            sessionName: "Game_20261226",
            selectedClip: clip2ExcludedA,
            requestedAspectMode: .vertical9x16
        )
        #expect(singleExcludedPlan.aspectMode == .original)
        #expect(singleExcludedPlan.clips.isEmpty)

        // 未显式指定单条时回退为时间最早的 keep 片段
        let singleDefaultPlan = IOSExportPlanner.makePlan(
            clips: shuffledClips,
            scope: .singleClip,
            sessionName: "Game_20261226",
            selectedClip: nil,
            requestedAspectMode: .vertical9x16
        )
        #expect(singleDefaultPlan.aspectMode == .original)
        #expect(singleDefaultPlan.clips == [clip1KeepA])
    }
}
