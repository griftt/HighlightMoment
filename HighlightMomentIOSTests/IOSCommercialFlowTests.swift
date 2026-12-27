import Foundation
import Testing
import VideoAnalysisSDK
@testable import HighlightMomentIOS

struct IOSCommercialFlowTests {
    private func makePayload(number: Int, timestamp: TimeInterval) -> IOSAnalyzedClipPayload {
        IOSAnalyzedClipPayload(
            sessionName: "Game_Demo",
            relativeVideoPath: "Clips/Game_Demo/goal_\(number).mp4",
            clipNumber: number,
            duration: 6.0,
            timestamp: timestamp,
            goalTimestamp: timestamp,
            leadTime: 4.0,
            trailTime: 2.0,
            rotate180: false,
            verdict: .made
        )
    }

    private func makeSession(name: String, goals: Int = 6) -> IOSSessionAggregate {
        IOSSessionAggregate(
            name: name,
            clipCount: goals,
            keepCount: goals,
            pendingCount: 0,
            excludedCount: 0,
            playerCount: 2,
            reviewPlayerCount: 0,
            totalDuration: TimeInterval(goals * 6),
            sessionDate: Date(),
            coverClipURL: nil,
            playerAvatarURLs: [],
            groupingState: .notStarted(manualCount: 0)
        )
    }

    @Test("实时分析最新进球缩略图流严格上限 3 条（最新优先）并覆盖 0/1/3/5+ 场景")
    func liveDetectedGoalFeedStrictlyCapsAtLatestThreeNewestFirst() {
        var feed = IOSLiveDetectedGoalFeed()
        #expect(feed.visibleGoals.isEmpty)
        #expect(feed.totalDetectedCount == 0)

        let g1 = makePayload(number: 1, timestamp: 15)
        feed.append(g1)
        #expect(feed.totalDetectedCount == 1)
        #expect(feed.visibleGoals.map(\.clipNumber) == [1])

        // 重复追加应去重
        feed.append(g1)
        #expect(feed.totalDetectedCount == 1)

        let g2 = makePayload(number: 2, timestamp: 48)
        let g3 = makePayload(number: 3, timestamp: 92)
        feed.append(g2)
        feed.append(g3)
        #expect(feed.totalDetectedCount == 3)
        #expect(feed.visibleGoals.map(\.clipNumber) == [3, 2, 1])

        let g4 = makePayload(number: 4, timestamp: 140)
        let g5 = makePayload(number: 5, timestamp: 205)
        let g6 = makePayload(number: 6, timestamp: 290)
        feed.append(g4)
        feed.append(g5)
        feed.append(g6)

        #expect(feed.totalDetectedCount == 6)
        #expect(feed.visibleGoals.count == IOSLiveDetectedGoalFeed.maxVisibleCount)
        #expect(feed.visibleGoals.map(\.clipNumber) == [6, 5, 4])

        let latest = IOSLiveDetectedGoalFeed.latest(from: [g1, g2, g3, g4, g5, g6])
        #expect(latest.map(\.clipNumber) == [6, 5, 4])

        feed.reset()
        #expect(feed.visibleGoals.isEmpty)
        #expect(feed.totalDetectedCount == 0)
    }

    @Test("单条极速转发解析：存在本地切片时直通原比例 URL，缺失时返回不可用但仍强制原比例")
    func singleClipInstantShareResolverDirectURLAndOriginalAspectGuarantee() {
        let clip = IOSClipItem(
            sessionName: "Game_Demo",
            relativeVideoPath: "Clips/Game_Demo/goal_1.mp4",
            clipNumber: 1,
            duration: 6.0,
            timestamp: 42.0,
            goalTimestamp: 42.0,
            leadTime: 4.0,
            trailTime: 2.0,
            rotate180: false,
            selectionStatus: .keep
        )

        let direct = IOSSingleClipShareResolver.resolve(
            clip: clip,
            requestedAspectMode: .vertical9x16,
            fileExists: { $0 == clip.videoURL }
        )
        #expect(direct.aspectMode == .original)
        #expect(direct.shareURL == clip.videoURL)

        let missing = IOSSingleClipShareResolver.resolve(
            clip: clip,
            requestedAspectMode: .vertical9x16,
            fileExists: { _ in false }
        )
        #expect(missing.aspectMode == .original)
        #expect(missing.shareURL == nil)

        let emptyPathClip = IOSClipItem(
            sessionName: "Game_Demo",
            relativeVideoPath: "   ",
            clipNumber: 2,
            duration: 5.0,
            timestamp: 90.0,
            goalTimestamp: 90.0,
            leadTime: 4.0,
            trailTime: 2.0,
            rotate180: false,
            selectionStatus: .keep
        )
        let emptyResolved = IOSSingleClipShareResolver.resolve(
            clip: emptyPathClip,
            requestedAspectMode: .original,
            fileExists: { _ in true }
        )
        #expect(emptyResolved.aspectMode == .original)
        #expect(emptyResolved.shareURL == nil)
    }

    @Test("高光场次按名称搜索：大小写不敏感、子串匹配、空查询返回全部、无匹配返回空集")
    func highlightsGameSearchFiltersByNameCleanly() {
        let sessions = [
            makeSession(name: "周末半场 5v5"),
            makeSession(name: "Night Run Court A"),
            makeSession(name: "周三公园热身赛")
        ]

        // 空查询或纯空白返回全部
        #expect(IOSGameSearchFilter.filter(sessions: sessions, query: "").count == 3)
        #expect(IOSGameSearchFilter.filter(sessions: sessions, query: "   \n ").count == 3)

        // 中文部分匹配
        let cnMatches = IOSGameSearchFilter.filter(sessions: sessions, query: "半场")
        #expect(cnMatches.map(\.name) == ["周末半场 5v5"])

        // 英文大小写不敏感匹配
        let enMatches = IOSGameSearchFilter.filter(sessions: sessions, query: "  night run ")
        #expect(enMatches.map(\.name) == ["Night Run Court A"])

        // 无匹配
        let noMatches = IOSGameSearchFilter.filter(sessions: sessions, query: "总决赛")
        #expect(noMatches.isEmpty)
    }

    @Test("实时分析帧率与计时遥测格式化：正常 FPS 显示小数、初始化/异常值优雅回退 -- FPS")
    func liveAnalysisTelemetryFormatsFPSAndClockGracefully() {
        #expect(IOSAnalysisTelemetryFormatter.formatFPS(24.84) == "24.8 FPS")
        #expect(IOSAnalysisTelemetryFormatter.formatFPS(30.0) == "30.0 FPS")
        #expect(IOSAnalysisTelemetryFormatter.formatFPS(0.0) == "-- FPS")
        #expect(IOSAnalysisTelemetryFormatter.formatFPS(-5.0) == "-- FPS")
        #expect(IOSAnalysisTelemetryFormatter.formatFPS(.nan) == "-- FPS")
        #expect(IOSAnalysisTelemetryFormatter.formatFPS(.infinity) == "-- FPS")

        #expect(IOSAnalysisTelemetryFormatter.formatClock(74) == "01:14")
        #expect(IOSAnalysisTelemetryFormatter.formatClock(0) == "00:00")
        #expect(IOSAnalysisTelemetryFormatter.formatClock(nil) == "--:--")
        #expect(IOSAnalysisTelemetryFormatter.formatClock(-1) == "--:--")
    }

    private func makeClip(number: Int, status: ClipSelectionStatus = .keep) -> IOSClipItem {
        IOSClipItem(
            sessionName: "Game_Demo",
            relativeVideoPath: "Clips/Game_Demo/goal_\(number).mp4",
            clipNumber: number,
            duration: 6.0,
            timestamp: TimeInterval(number * 20),
            goalTimestamp: TimeInterval(number * 20),
            leadTime: 4.0,
            trailTime: 2.0,
            rotate180: false,
            selectionStatus: status
        )
    }

    @Test("审片剔除后自动切换目标：优先下一非剔除球、跳过已剔除、末球回退前球、单球返回 nil")
    func clipReviewPostDiscardAutoAdvanceTargets() {
        // 1. 中间球 -> 自动切至紧邻下一保留球
        let a1 = makeClip(number: 1, status: .keep)
        let a2 = makeClip(number: 2, status: .excluded)
        let a3 = makeClip(number: 3, status: .keep)
        #expect(
            IOSClipReviewNavigationPlanner.nextClipIdAfterDiscard(
                clips: [a1, a2, a3],
                discardedClipId: a2.id
            ) == a3.id
        )

        // 2. 跳过紧邻已剔除球，命中后续首个非剔除球；若后续全已剔除则回退到 index + 1
        let b1 = makeClip(number: 1, status: .excluded)
        let b2 = makeClip(number: 2, status: .excluded)
        let b3 = makeClip(number: 3, status: .excluded)
        let b4 = makeClip(number: 4, status: .keep)
        #expect(
            IOSClipReviewNavigationPlanner.nextClipIdAfterDiscard(
                clips: [b1, b2, b3, b4],
                discardedClipId: b1.id
            ) == b4.id
        )
        #expect(
            IOSClipReviewNavigationPlanner.nextClipIdAfterDiscard(
                clips: [b1, b2, b3],
                discardedClipId: b1.id
            ) == b2.id
        )

        // 3. 末球回退：优先最近前序非剔除球，全已剔除则回退到 index - 1
        let c1 = makeClip(number: 1, status: .keep)
        let c2 = makeClip(number: 2, status: .excluded)
        let c3 = makeClip(number: 3, status: .excluded)
        #expect(
            IOSClipReviewNavigationPlanner.nextClipIdAfterDiscard(
                clips: [c1, c2, c3],
                discardedClipId: c3.id
            ) == c1.id
        )
        let d1 = makeClip(number: 1, status: .excluded)
        let d2 = makeClip(number: 2, status: .excluded)
        #expect(
            IOSClipReviewNavigationPlanner.nextClipIdAfterDiscard(
                clips: [d1, d2],
                discardedClipId: d2.id
            ) == d1.id
        )

        // 4. 单球边界与未知 ID：返回 nil 优雅停留在当前页
        let solo = makeClip(number: 1, status: .excluded)
        #expect(
            IOSClipReviewNavigationPlanner.nextClipIdAfterDiscard(
                clips: [solo],
                discardedClipId: solo.id
            ) == nil
        )
        #expect(
            IOSClipReviewNavigationPlanner.nextClipIdAfterDiscard(
                clips: [a1, a3],
                discardedClipId: UUID()
            ) == nil
        )
    }

    @Test("连续剔除并伴随底层列表实时收缩时，审片播放状态机稳定推进 loadedClipId 且永不残留旧球或停滞")
    func clipReviewStateMachineRepeatedDiscardsWithShrinkingArray() {
        var backingClips = (1...8).map { makeClip(number: $0, status: .keep) }
        var sm = IOSClipReviewStateMachine(selectedClipId: backingClips[0].id)

        // 1. 初始加载第 1 球（暂停态进入）
        let initDirective = sm.select(clipId: backingClips[0].id, in: backingClips)
        #expect(initDirective == IOSClipReviewPlaybackDirective(
            targetClipId: backingClips[0].id,
            shouldReloadPlayer: true,
            shouldAutoPlay: false
        ))
        #expect(sm.loadedClipId == backingClips[0].id)

        // 2. 模拟暂停状态下连续剔除 6 次（列表实时从 8 收缩到 2，复现 103 -> 97 场景）
        for step in 0..<6 {
            let discarded = backingClips[0]
            let expectedNext = backingClips[1]

            let discardDirective = sm.handleDiscard(
                discardedClipId: discarded.id,
                clipsBeforeMutation: backingClips,
                statusResolver: { $0.id == discarded.id ? .excluded : $0.selectionStatus }
            )
            #expect(discardDirective.targetClipId == expectedNext.id, "step \(step) should target next clip")
            #expect(discardDirective.shouldReloadPlayer == true)
            #expect(discardDirective.shouldAutoPlay == true)
            #expect(sm.loadedClipId == expectedNext.id)
            #expect(sm.isDesiredPlaying == true)

            // 底层列表立即移除已剔除片段，触发 reconcile（不得误判重载或回到旧球）
            backingClips.removeFirst()
            let reconcileAfterShrink = sm.reconcile(clips: backingClips)
            #expect(reconcileAfterShrink.targetClipId == expectedNext.id)
            #expect(reconcileAfterShrink.shouldReloadPlayer == false)
            #expect(reconcileAfterShrink.shouldAutoPlay == true)

            // 即使 ScrollView 在列表收缩时瞬态回写 nil，reconcile 也必须保住当前球与播放态
            let reconcileAfterNilBounce = sm.reconcile(clips: backingClips)
            #expect(reconcileAfterNilBounce.targetClipId == expectedNext.id)
            #expect(reconcileAfterNilBounce.shouldAutoPlay == true)
        }

        // 剩余 2 球：[goal_7, goal_8]，当前位于 goal_7
        #expect(backingClips.count == 2)
        #expect(sm.selectedClipId == backingClips[0].id)
        #expect(sm.loadedClipId == backingClips[0].id)

        // 3. 切到末球 goal_8 并剔除 -> 自动回退到前序 goal_7 且强制重载播放
        let moveToLast = sm.select(clipId: backingClips[1].id, in: backingClips)
        #expect(moveToLast.targetClipId == backingClips[1].id)
        #expect(moveToLast.shouldReloadPlayer == true)
        #expect(moveToLast.shouldAutoPlay == true)

        let discardLast = sm.handleDiscard(
            discardedClipId: backingClips[1].id,
            clipsBeforeMutation: backingClips,
            statusResolver: { $0.id == backingClips[1].id ? .excluded : $0.selectionStatus }
        )
        #expect(discardLast.targetClipId == backingClips[0].id)
        #expect(discardLast.shouldReloadPlayer == true)
        #expect(discardLast.shouldAutoPlay == true)

        let removedLast = backingClips.removeLast()
        let reconcileLast = sm.reconcile(clips: backingClips)
        #expect(reconcileLast.targetClipId == backingClips[0].id)
        #expect(reconcileLast.shouldReloadPlayer == false)

        // 4. 撤销恢复 removedLast -> 立刻重新加载并自动播放恢复的片段
        backingClips.append(removedLast)
        let undoDirective = sm.handleUndo(restoredClipId: removedLast.id)
        #expect(undoDirective == IOSClipReviewPlaybackDirective(
            targetClipId: removedLast.id,
            shouldReloadPlayer: true,
            shouldAutoPlay: true
        ))
        let reconcileAfterUndo = sm.reconcile(clips: backingClips)
        #expect(reconcileAfterUndo.targetClipId == removedLast.id)
        #expect(reconcileAfterUndo.shouldReloadPlayer == false)
        #expect(reconcileAfterUndo.shouldAutoPlay == true)
    }
}
