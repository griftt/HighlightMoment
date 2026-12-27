//
//  ResultsViewModel.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/1/19.
//

import Foundation
import SwiftUI
import Combine
import VideoAnalysisSDK

@MainActor
final class ResultsViewModel: ObservableObject {
    static let shared = ResultsViewModel()

    struct SessionStat: Identifiable, Equatable {
        let name: String
        let count: Int
        var id: String { name }
    }

    struct PlayerStat: Identifiable, Equatable {
        let groupId: String
        let displayName: String
        let count: Int
        let needsReviewCount: Int
        let avatarPath: String?
        var slot: Int? = nil
        var isManual: Bool = false
        var id: String { groupId }
    }

    @Published private(set) var clips: [HighlightClip] = []
    @Published private(set) var sessionStats: [SessionStat] = []
    @Published private(set) var sessionAggregates: [SessionAggregate] = []
    // Task 9 会写入；先声明空数组，保证 Task 6 单独编译通过
    @Published private(set) var queuedGroupingSessions: [String] = []
    @Published private(set) var playerStats: [PlayerStat] = []
    @Published private(set) var filteredClips: [HighlightClip] = []

    @Published var isGroupingPlayers: Bool = false
    @Published var groupingDoneCount: Int = 0
    @Published var groupingTotalCount: Int = 0
    @Published var groupingErrorMessage: String? = nil
    /// 最近一次识别失败所属场次；用于只在对应审核台展示错误
    @Published var groupingErrorSession: String? = nil
    /// 记忆精彩库当前是否停留在「人物相册」页，切走再回来时保持进度视图可见
    @Published var isPeopleWallActive: Bool = false
    /// 正在执行识别的场次范围（nil 表示「全部场次」）
    @Published private(set) var groupingTargetSession: String? = nil
    /// 进度回调节流：每次重建聚合会遍历全部片段，最多每 0.25s 刷新一次
    private var lastGroupingProgressRebuild = Date.distantPast
    /// 排队时声明「覆盖人工指派」的场次；重复入队按 OR 合并。
    private var replaceManualSessions = Set<String>()

    /// 当前选中的场次是否正在被识别（用于精准展示对应页面的 Loading 进度）
    var isGroupingCurrentScope: Bool {
        guard isGroupingPlayers else { return false }
        if groupingTargetSession == nil { return true }
        return selectedSession == groupingTargetSession
    }

    var groupingProgress: Double {
        guard groupingTotalCount > 0 else { return 0 }
        return min(1.0, max(0.0, Double(groupingDoneCount) / Double(groupingTotalCount)))
    }

    /// 只在错误所属场次的审核台展示；未记录场次的旧错误保持全局可见。
    var visibleGroupingErrorMessage: String? {
        guard let groupingErrorSession else { return groupingErrorMessage }
        return groupingErrorSession == selectedSession ? groupingErrorMessage : nil
    }

    @Published var selectedSession: String? = nil {
        didSet {
            guard selectedSession != oldValue else { return }
            selectedPlayerGroupId = nil
            showNeedsReviewOnly = false
            rebuildPlayerStats()
            rebuildFilteredClips()
        }
    }

    @Published var selectedPlayerGroupId: String? = nil {
        didSet {
            guard selectedPlayerGroupId != oldValue else { return }
            rebuildFilteredClips()
        }
    }

    @Published var showNeedsReviewOnly: Bool = false {
        didSet {
            guard showNeedsReviewOnly != oldValue else { return }
            rebuildFilteredClips()
        }
    }

    var sessionNeedsReviewCount: Int {
        sessionScopedClips.filter { $0.playerNeedsReview }.count
    }

    private let clipManager = ClipManager.shared
    private var cancellables = Set<AnyCancellable>()

    init() {
        applyClips(clipManager.clips)
        setupObserver()
    }

    private func setupObserver() {
        clipManager.$clips
            .receive(on: RunLoop.main)
            .sink { [weak self] newClips in
                self?.applyClips(newClips)
            }
            .store(in: &cancellables)
    }

    func loadClips() {
        clipManager.reloadClips()
        applyClips(clipManager.clips)
    }

    private func applyClips(_ newClips: [HighlightClip]) {
        guard clips != newClips else { return }
        clips = newClips
        rebuildSessionStats()
        if let selected = selectedSession, !sessionStats.contains(where: { $0.name == selected }) {
            selectedSession = nil
        }
        rebuildPlayerStats()
        if let selectedPlayer = selectedPlayerGroupId,
           !playerStats.contains(where: { $0.groupId == selectedPlayer }) {
            selectedPlayerGroupId = nil
        }
        rebuildFilteredClips()
    }

    private var sessionScopedClips: [HighlightClip] {
        guard let session = selectedSession else { return clips }
        return clips.filter { $0.sessionName == session }
    }

    private func rebuildSessionStats() {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for clip in clips {
            if counts[clip.sessionName] == nil {
                order.append(clip.sessionName)
            }
            counts[clip.sessionName, default: 0] += 1
        }
        let nextStats = order.map { SessionStat(name: $0, count: counts[$0] ?? 0) }
        if sessionStats != nextStats {
            sessionStats = nextStats
        }
        rebuildSessionAggregates()
    }

    /// 手动球员/槽位等只改 SessionGroupingMeta 的操作没有 clips 发布，UI 需要显式调用。
    func refreshGroupingDerivedState() {
        rebuildSessionStats()
        rebuildPlayerStats()
    }

    private func rebuildSessionAggregates() {
        let metas = clipManager.groupingMetas(for: Set(clips.map(\.sessionName)))
        var runningProgress: [String: (done: Int, total: Int)] = [:]
        if isGroupingPlayers, let session = groupingTargetSession {
            runningProgress[session] = (groupingDoneCount, groupingTotalCount)
        }
        let nextAggregates = SessionAggregator.aggregate(
            clips: clips,
            metas: metas,
            running: runningProgress,
            queued: Set(queuedGroupingSessions)
        )
        if sessionAggregates != nextAggregates {
            sessionAggregates = nextAggregates
        }
    }

    private func rebuildPlayerStats() {
        var meta = clipManager.groupingMeta(for: selectedSession ?? "")
        var counts: [String: Int] = [:]
        var reviewCounts: [String: Int] = [:]
        var names: [String: String] = [:]
        var avatars: [String: String] = [:]
        var order: [String] = []
        for clip in sessionScopedClips {
            guard let gid = clip.playerGroupId else { continue }
            if counts[gid] == nil { order.append(gid) }
            counts[gid, default: 0] += 1
            if clip.playerNeedsReview {
                reviewCounts[gid, default: 0] += 1
            }
            if names[gid] == nil, let name = clip.displayPlayerName {
                names[gid] = name
            }
            if avatars[gid] == nil, let path = clip.playerAvatarPath {
                avatars[gid] = path
            }
        }
        var groups: [String: PlayerStat] = [:]
        for gid in order {
            groups[gid] = PlayerStat(
                groupId: gid,
                displayName: names[gid] ?? gid,
                count: counts[gid] ?? 0,
                needsReviewCount: reviewCounts[gid] ?? 0,
                avatarPath: avatars[gid]
            )
        }
        for manual in meta.manualGroups {
            if groups[manual.groupId] == nil {
                groups[manual.groupId] = PlayerStat(
                    groupId: manual.groupId,
                    displayName: manual.displayName,
                    count: 0,
                    needsReviewCount: 0,
                    avatarPath: manual.avatarPath,
                    slot: manual.slot,
                    isManual: true
                )
            } else {
                groups[manual.groupId]?.isManual = true
                groups[manual.groupId]?.slot = manual.slot
            }
        }
        for (gid, slot) in meta.slots {
            groups[gid]?.slot = slot
        }
        // 0.4.2 之前没有槽位：按 groupId 稳定排序补 1–9，保证老数据也能用数字键
        var metaChanged = false
        for gid in groups.keys.sorted() where groups[gid]?.slot == nil {
            if let slot = meta.allocateSlot(for: gid) {
                groups[gid]?.slot = slot
                metaChanged = true
            }
        }
        if metaChanged, let session = selectedSession {
            clipManager.saveGroupingMeta(meta, for: session)
        }
        let nextPlayerStats = groups.values.sorted {
            if $0.slot != $1.slot { return ($0.slot ?? 99) < ($1.slot ?? 99) }
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.groupId < $1.groupId
        }
        if playerStats != nextPlayerStats {
            playerStats = nextPlayerStats
        }
    }

    private func rebuildFilteredClips() {
        var base = sessionScopedClips
        if let playerGroup = selectedPlayerGroupId {
            base = base.filter { $0.playerGroupId == playerGroup }
        }
        if showNeedsReviewOnly {
            base = base.filter { $0.playerNeedsReview }
        }
        if filteredClips != base {
            filteredClips = base
        }
    }

    // MARK: - 端侧 AI 识别并按进球人分组（路线 1：V4 基线，全局互斥 + 场次排队）

    func runPlayerGroupingForCurrentScope(replaceManual: Bool = false) {
        guard let session = selectedSession else { return }
        enqueueGrouping(for: session, replaceManual: replaceManual)
    }

    /// 所有识别入口统一走队列：同一时间只跑一个场次，其余场次按触发顺序排队。
    func enqueueGrouping(for session: String, replaceManual: Bool = false) {
        guard !session.isEmpty else { return }
        if isGroupingPlayers {
            guard groupingTargetSession != session else { return }
            if replaceManual { replaceManualSessions.insert(session) }
            if !queuedGroupingSessions.contains(session) {
                queuedGroupingSessions.append(session)
                rebuildSessionStats()
            }
            return
        }
        if replaceManual { replaceManualSessions.insert(session) }
        startGrouping(for: session)
    }

    private func startGrouping(for session: String) {
        // 取出即清理；仅在重新入队时按原值放回
        let replaceManual = replaceManualSessions.remove(session) != nil
        guard SessionGroupingCoordinator.shared.tryAcquire() else {
            if !queuedGroupingSessions.contains(session) {
                queuedGroupingSessions.append(session)
                rebuildSessionStats()
            }
            if replaceManual { replaceManualSessions.insert(session) }
            return
        }

        let targetClips = clips.filter { $0.sessionName == session }
        guard !targetClips.isEmpty else {
            SessionGroupingCoordinator.shared.release()
            rebuildSessionStats()
            startNextQueuedGrouping()
            return
        }

        guard let detectorURL = resolveBundledModelURL(name: "best"),
              let poseURL = resolveBundledModelURL(name: "yolo11n-pose"),
              let reidURL = resolveBundledModelURL(name: "osnet_x1_0_msmt17") else {
            groupingErrorMessage = "缺少内置 CoreML 模型文件（best / yolo11n-pose / osnet_x1_0_msmt17）"
            groupingErrorSession = session
            SessionGroupingCoordinator.shared.release()
            rebuildSessionStats()
            startNextQueuedGrouping()
            return
        }

        let actionModelURL = resolveBundledModelURL(name: "shooting_action")
        let dinoModelURL = resolveBundledModelURL(name: "dinov2_vits14")
        let geminiConfig = IOSV1Policy.resolvedGeminiShooterConfig(
            SettingsService.shared.makeGeminiShooterConfig()
        )
        let localStrategy = SettingsService.shared.activeLocalShooterStrategy

        isGroupingPlayers = true
        groupingTargetSession = session
        groupingErrorMessage = nil
        groupingErrorSession = nil
        groupingDoneCount = 0
        groupingTotalCount = targetClips.count
        rebuildSessionStats()

        let inputs = targetClips.map { clip in
            ClipGroupingInput(
                clipId: clip.videoURL.path,
                videoURL: clip.videoURL,
                goalTimestampInClip: clip.leadTime,
                sourceVideoURL: clip.sourceVideoURL,
                sourceGoalTimestamp: clip.goalTimestamp,
                rotate180: clip.rotate180,
                rimAnchor: clip.rimBox.map { CGPoint(x: $0.midX, y: $0.midY) }
            )
        }

        Task.detached(priority: .userInitiated) { [weak self] in
            // 绑定为强引用 let，避免 @Sendable 闭包捕获可变的 weak self
            guard let self else { return }
            do {
                IOSV1Policy.prepareMemoryForShooterGrouping()
                let groupingConfig = IOSV1Policy.makeShooterGroupingConfig(
                    similarityThreshold: 0.78,
                    frameStride: 2,
                    overlapReviewThreshold: 0.15,
                    requestedGeminiConfig: geminiConfig,
                    localStrategy: localStrategy
                )
                let service = try ShooterGroupingService(
                    detectorModelURL: detectorURL,
                    poseModelURL: poseURL,
                    reidModelURL: reidURL,
                    actionModelURL: actionModelURL,
                    dinoModelURL: dinoModelURL,
                    config: groupingConfig
                )
                let result = await service.groupClips(inputs) { done, total in
                    Task { @MainActor in
                        self.groupingDoneCount = done
                        self.groupingTotalCount = total
                        self.throttledRebuildSessionStats()
                    }
                }
                await MainActor.run {
                    ClipManager.shared.applyPlayerGroupingResults(result.items, replaceManual: replaceManual)
                    SessionGroupingCoordinator.shared.release()
                    self.isGroupingPlayers = false
                    self.groupingTargetSession = nil
                    self.rebuildSessionStats()
                    self.startNextQueuedGrouping()
                }
            } catch {
                await MainActor.run {
                    self.groupingErrorMessage = error.localizedDescription
                    self.groupingErrorSession = session
                    SessionGroupingCoordinator.shared.release()
                    self.isGroupingPlayers = false
                    self.groupingTargetSession = nil
                    self.rebuildSessionStats()
                    self.startNextQueuedGrouping()
                }
            }
        }
    }

    private func startNextQueuedGrouping() {
        guard !isGroupingPlayers, !queuedGroupingSessions.isEmpty else { return }
        let next = queuedGroupingSessions.removeFirst()
        startGrouping(for: next)
    }

    /// 识别进度每 tick 都会回调；聚合全量重算较贵，最多每 0.25s 刷新一次。
    private func throttledRebuildSessionStats() {
        let now = Date()
        let finished = groupingTotalCount > 0 && groupingDoneCount >= groupingTotalCount
        guard finished || now.timeIntervalSince(lastGroupingProgressRebuild) >= 0.25 else { return }
        lastGroupingProgressRebuild = now
        rebuildSessionStats()
    }

    private func resolveBundledModelURL(name: String) -> URL? {
        if let compiled = Bundle.main.url(forResource: name, withExtension: "mlmodelc") {
            return compiled
        }
        if let pkg = Bundle.main.url(forResource: name, withExtension: "mlpackage") {
            return pkg
        }
        return nil
    }
}

// 扩展ClipManager以支持观察
extension ClipManager {
    func addClipObserver(_ observer: AnyObject, handler: @escaping () -> Void) {
        // 这里可以添加观察者机制，但现在我们使用简单的刷新方法
    }
}