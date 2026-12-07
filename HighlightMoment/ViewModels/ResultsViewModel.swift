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

/// 全局进球人识别互斥锁，确保任意线程/页面切换下同一时间最多只有 1 个识别任务运行
private final class GroupingExecutionLock: @unchecked Sendable {
    static let shared = GroupingExecutionLock()
    private let lock = NSLock()
    private var isRunning = false

    func tryAcquire() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !isRunning else { return false }
        isRunning = true
        return true
    }

    func release() {
        lock.lock()
        isRunning = false
        lock.unlock()
    }
}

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
        var id: String { groupId }
    }

    @Published private(set) var clips: [HighlightClip] = []
    @Published private(set) var sessionStats: [SessionStat] = []
    @Published private(set) var playerStats: [PlayerStat] = []
    @Published private(set) var filteredClips: [HighlightClip] = []

    @Published var isGroupingPlayers: Bool = false
    @Published var groupingDoneCount: Int = 0
    @Published var groupingTotalCount: Int = 0
    @Published var groupingErrorMessage: String? = nil
    /// 记忆精彩库当前是否停留在「人物相册」页，切走再回来时保持进度视图可见
    @Published var isPeopleWallActive: Bool = false
    /// 正在执行识别的场次范围（nil 表示「全部场次」）
    @Published private(set) var groupingTargetSession: String? = nil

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
        sessionStats = order.map { SessionStat(name: $0, count: counts[$0] ?? 0) }
    }

    private func rebuildPlayerStats() {
        var counts: [String: Int] = [:]
        var reviewCounts: [String: Int] = [:]
        var names: [String: String] = [:]
        var avatars: [String: String] = [:]
        var order: [String] = []

        for clip in sessionScopedClips {
            guard let gid = clip.playerGroupId else { continue }
            if counts[gid] == nil {
                order.append(gid)
            }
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

        playerStats = order
            .map { gid in
                PlayerStat(
                    groupId: gid,
                    displayName: names[gid] ?? gid,
                    count: counts[gid] ?? 0,
                    needsReviewCount: reviewCounts[gid] ?? 0,
                    avatarPath: avatars[gid]
                )
            }
            .sorted {
                if $0.count != $1.count { return $0.count > $1.count }
                return $0.groupId < $1.groupId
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
        filteredClips = base
    }

    // MARK: - 端侧 AI 识别并按进球人分组（路线 1：V4 基线，全局加锁防并发）

    func runPlayerGroupingForCurrentScope() {
        guard GroupingExecutionLock.shared.tryAcquire() else { return }

        let targetClips = sessionScopedClips
        guard !targetClips.isEmpty else {
            GroupingExecutionLock.shared.release()
            return
        }

        guard let detectorURL = resolveBundledModelURL(name: "best"),
              let poseURL = resolveBundledModelURL(name: "yolo11n-pose"),
              let reidURL = resolveBundledModelURL(name: "osnet_x1_0_msmt17") else {
            groupingErrorMessage = "缺少内置 CoreML 模型文件（best / yolo11n-pose / osnet_x1_0_msmt17）"
            GroupingExecutionLock.shared.release()
            return
        }

        isGroupingPlayers = true
        groupingTargetSession = selectedSession
        groupingErrorMessage = nil
        groupingDoneCount = 0
        groupingTotalCount = targetClips.count

        let inputs = targetClips.map { clip in
            ClipGroupingInput(
                clipId: clip.videoURL.path,
                videoURL: clip.videoURL,
                goalTimestampInClip: clip.leadTime
            )
        }

        Task.detached(priority: .userInitiated) { [weak self] in
            defer { GroupingExecutionLock.shared.release() }
            do {
                let service = try ShooterGroupingService(
                    detectorModelURL: detectorURL,
                    poseModelURL: poseURL,
                    reidModelURL: reidURL,
                    config: ShooterGroupingConfig(similarityThreshold: 0.78, frameStride: 2, overlapReviewThreshold: 0.15)
                )
                let result = await service.groupClips(inputs) { done, total in
                    Task { @MainActor in
                        self?.groupingDoneCount = done
                        self?.groupingTotalCount = total
                    }
                }
                await MainActor.run {
                    ClipManager.shared.applyPlayerGroupingResults(result.items)
                    self?.isGroupingPlayers = false
                    self?.groupingTargetSession = nil
                }
            } catch {
                await MainActor.run {
                    self?.groupingErrorMessage = error.localizedDescription
                    self?.isGroupingPlayers = false
                    self?.groupingTargetSession = nil
                }
            }
        }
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