//
//  ClipManager.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

import Foundation
import AVFoundation
import CryptoKit
import VideoAnalysisSDK
#if os(macOS)
import AppKit
#endif

// MARK: - 合并导出画面比例
enum MergeAspectMode: String, CaseIterable, Identifiable {
    case original
    case vertical9x16
    
    var id: String { rawValue }
}

// MARK: - 切片持久化元数据（支持无损重切、9:16 篮筐锚点与重叠去重）
struct ClipMetadataEntry: Codable, Equatable {
    var sourceVideoPath: String?
    var goalTimestamp: TimeInterval?
    var leadTime: TimeInterval?
    var trailTime: TimeInterval?
    var rimX: Double?
    var rimY: Double?
    var rimW: Double?
    var rimH: Double?
    var rotate180: Bool = false
    var playerGroupId: String?
    var playerGroupName: String?
    var playerNeedsReview: Bool = false
    var playerAvatarPath: String?
    var clipNumber: Int?
    var verdict: GoalVerdict = .made
    var selectionStatus: ClipSelectionStatus = .keep
    var selectionStatusBeforeExclusion: ClipSelectionStatus?
    var evidence: GoalEvidence?
    var playerAssignmentSource: PlayerAssignmentSource = .auto
    var sessionNameOverride: String?
    var duration: TimeInterval?
    var tags: [String] = []

    var rimBox: CGRect? {
        guard let x = rimX, let y = rimY, let w = rimW, let h = rimH, w > 0.005, h > 0.005 else {
            return nil
        }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    init(
        sourceVideoPath: String? = nil,
        goalTimestamp: TimeInterval? = nil,
        leadTime: TimeInterval? = nil,
        trailTime: TimeInterval? = nil,
        rimBox: CGRect? = nil,
        rotate180: Bool = false,
        playerGroupId: String? = nil,
        playerGroupName: String? = nil,
        playerNeedsReview: Bool = false,
        playerAvatarPath: String? = nil,
        clipNumber: Int? = nil,
        verdict: GoalVerdict = .made,
        selectionStatus: ClipSelectionStatus = .keep,
        selectionStatusBeforeExclusion: ClipSelectionStatus? = nil,
        evidence: GoalEvidence? = nil,
        playerAssignmentSource: PlayerAssignmentSource = .auto,
        sessionNameOverride: String? = nil,
        duration: TimeInterval? = nil,
        tags: [String] = []
    ) {
        self.sourceVideoPath = sourceVideoPath
        self.goalTimestamp = goalTimestamp
        self.leadTime = leadTime
        self.trailTime = trailTime
        if let box = rimBox {
            self.rimX = Double(box.origin.x)
            self.rimY = Double(box.origin.y)
            self.rimW = Double(box.size.width)
            self.rimH = Double(box.size.height)
        }
        self.rotate180 = rotate180
        self.playerGroupId = playerGroupId
        self.playerGroupName = playerGroupName
        self.playerNeedsReview = playerNeedsReview
        self.playerAvatarPath = playerAvatarPath
        self.clipNumber = clipNumber
        self.verdict = verdict
        self.selectionStatus = selectionStatus
        self.selectionStatusBeforeExclusion = selectionStatusBeforeExclusion
        self.evidence = evidence
        self.playerAssignmentSource = playerAssignmentSource
        self.sessionNameOverride = sessionNameOverride
        self.duration = duration
        self.tags = tags
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sourceVideoPath = try c.decodeIfPresent(String.self, forKey: .sourceVideoPath)
        goalTimestamp = try c.decodeIfPresent(TimeInterval.self, forKey: .goalTimestamp)
        leadTime = try c.decodeIfPresent(TimeInterval.self, forKey: .leadTime)
        trailTime = try c.decodeIfPresent(TimeInterval.self, forKey: .trailTime)
        rimX = try c.decodeIfPresent(Double.self, forKey: .rimX)
        rimY = try c.decodeIfPresent(Double.self, forKey: .rimY)
        rimW = try c.decodeIfPresent(Double.self, forKey: .rimW)
        rimH = try c.decodeIfPresent(Double.self, forKey: .rimH)
        rotate180 = try c.decodeIfPresent(Bool.self, forKey: .rotate180) ?? false
        playerGroupId = try c.decodeIfPresent(String.self, forKey: .playerGroupId)
        playerGroupName = try c.decodeIfPresent(String.self, forKey: .playerGroupName)
        playerNeedsReview = try c.decodeIfPresent(Bool.self, forKey: .playerNeedsReview) ?? false
        playerAvatarPath = try c.decodeIfPresent(String.self, forKey: .playerAvatarPath)
        clipNumber = try c.decodeIfPresent(Int.self, forKey: .clipNumber)
        verdict = try c.decodeIfPresent(GoalVerdict.self, forKey: .verdict) ?? .made
        selectionStatus = try c.decodeIfPresent(ClipSelectionStatus.self, forKey: .selectionStatus) ?? .keep
        selectionStatusBeforeExclusion = try c.decodeIfPresent(ClipSelectionStatus.self, forKey: .selectionStatusBeforeExclusion)
        evidence = try c.decodeIfPresent(GoalEvidence.self, forKey: .evidence)
        playerAssignmentSource = try c.decodeIfPresent(PlayerAssignmentSource.self, forKey: .playerAssignmentSource) ?? .auto
        sessionNameOverride = try c.decodeIfPresent(String.self, forKey: .sessionNameOverride)
        duration = try c.decodeIfPresent(TimeInterval.self, forKey: .duration)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
    }
}

// MARK: - 数据模型
struct HighlightClip: Identifiable, Equatable {
    let id: UUID
    let title: String
    let videoURL: URL
    let thumbnail: PlatformImage?
    let duration: TimeInterval
    let timestamp: Date
    let goalsCount: Int
    let sessionName: String
    let sourceVideoURL: URL?
    let goalTimestamp: TimeInterval?
    let leadTime: TimeInterval?
    let trailTime: TimeInterval?
    let rimBox: CGRect?
    let rotate180: Bool
    let playerGroupId: String?
    let playerGroupName: String?
    let playerNeedsReview: Bool
    let playerAvatarPath: String?
    let clipNumber: Int?
    let verdict: GoalVerdict
    let selectionStatus: ClipSelectionStatus
    let selectionStatusBeforeExclusion: ClipSelectionStatus?
    let evidence: GoalEvidence?
    let playerAssignmentSource: PlayerAssignmentSource
    let tags: [String]

    var displayPlayerName: String? {
        if let custom = playerGroupName?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        return playerGroupId
    }

    var canRetrimFromSource: Bool {
        guard let src = sourceVideoURL, goalTimestamp != nil else { return false }
        return FileManager.default.fileExists(atPath: src.path)
    }

    static func == (lhs: HighlightClip, rhs: HighlightClip) -> Bool {
        lhs.id == rhs.id &&
        lhs.duration == rhs.duration &&
        (lhs.thumbnail === rhs.thumbnail) &&
        lhs.isSameContentIgnoringThumbnailAndDuration(as: rhs)
    }

    /// 内容比较（忽略缩略图与时长），用于识别仅媒体元数据变化，避免重触发选中/滚动。
    func isSameContentIgnoringThumbnailAndDuration(as other: HighlightClip) -> Bool {
        id == other.id &&
        videoURL == other.videoURL &&
        title == other.title &&
        goalsCount == other.goalsCount &&
        timestamp == other.timestamp &&
        sessionName == other.sessionName &&
        sourceVideoURL == other.sourceVideoURL &&
        goalTimestamp == other.goalTimestamp &&
        leadTime == other.leadTime &&
        trailTime == other.trailTime &&
        rimBox == other.rimBox &&
        rotate180 == other.rotate180 &&
        playerGroupId == other.playerGroupId &&
        playerGroupName == other.playerGroupName &&
        playerNeedsReview == other.playerNeedsReview &&
        playerAvatarPath == other.playerAvatarPath &&
        clipNumber == other.clipNumber &&
        verdict == other.verdict &&
        selectionStatus == other.selectionStatus &&
        selectionStatusBeforeExclusion == other.selectionStatusBeforeExclusion &&
        evidence == other.evidence &&
        playerAssignmentSource == other.playerAssignmentSource &&
        tags == other.tags
    }

    init(
        id: UUID = UUID(),
        title: String,
        videoURL: URL,
        thumbnail: PlatformImage?,
        duration: TimeInterval,
        timestamp: Date,
        goalsCount: Int,
        sessionName: String = "",
        sourceVideoURL: URL? = nil,
        goalTimestamp: TimeInterval? = nil,
        leadTime: TimeInterval? = nil,
        trailTime: TimeInterval? = nil,
        rimBox: CGRect? = nil,
        rotate180: Bool = false,
        playerGroupId: String? = nil,
        playerGroupName: String? = nil,
        playerNeedsReview: Bool = false,
        playerAvatarPath: String? = nil,
        clipNumber: Int? = nil,
        verdict: GoalVerdict = .made,
        selectionStatus: ClipSelectionStatus = .keep,
        selectionStatusBeforeExclusion: ClipSelectionStatus? = nil,
        evidence: GoalEvidence? = nil,
        playerAssignmentSource: PlayerAssignmentSource = .auto,
        tags: [String] = []
    ) {
        self.id = id
        self.title = title
        self.videoURL = videoURL
        self.thumbnail = thumbnail
        self.duration = duration
        self.timestamp = timestamp
        self.goalsCount = goalsCount
        self.sessionName = sessionName
        self.sourceVideoURL = sourceVideoURL
        self.goalTimestamp = goalTimestamp
        self.leadTime = leadTime
        self.trailTime = trailTime
        self.rimBox = rimBox
        self.rotate180 = rotate180
        self.playerGroupId = playerGroupId
        self.playerGroupName = playerGroupName
        self.playerNeedsReview = playerNeedsReview
        self.playerAvatarPath = playerAvatarPath
        self.clipNumber = clipNumber
        self.verdict = verdict
        self.selectionStatus = selectionStatus
        self.selectionStatusBeforeExclusion = selectionStatusBeforeExclusion
        self.evidence = evidence
        self.playerAssignmentSource = playerAssignmentSource
        self.tags = tags
    }

    func withThumbnail(_ newThumbnail: PlatformImage?) -> HighlightClip {
        HighlightClip(
            id: id,
            title: title,
            videoURL: videoURL,
            thumbnail: newThumbnail,
            duration: duration,
            timestamp: timestamp,
            goalsCount: goalsCount,
            sessionName: sessionName,
            sourceVideoURL: sourceVideoURL,
            goalTimestamp: goalTimestamp,
            leadTime: leadTime,
            trailTime: trailTime,
            rimBox: rimBox,
            rotate180: rotate180,
            playerGroupId: playerGroupId,
            playerGroupName: playerGroupName,
            playerNeedsReview: playerNeedsReview,
            playerAvatarPath: playerAvatarPath,
            clipNumber: clipNumber,
            verdict: verdict,
            selectionStatus: selectionStatus,
            selectionStatusBeforeExclusion: selectionStatusBeforeExclusion,
            evidence: evidence,
            playerAssignmentSource: playerAssignmentSource,
            tags: tags
        )
    }

    func withPlayerInfo(
        groupId: String?,
        groupName: String?,
        needsReview: Bool,
        avatarPath: String?,
        source: PlayerAssignmentSource = .auto
    ) -> HighlightClip {
        HighlightClip(
            id: id,
            title: title,
            videoURL: videoURL,
            thumbnail: thumbnail,
            duration: duration,
            timestamp: timestamp,
            goalsCount: goalsCount,
            sessionName: sessionName,
            sourceVideoURL: sourceVideoURL,
            goalTimestamp: goalTimestamp,
            leadTime: leadTime,
            trailTime: trailTime,
            rimBox: rimBox,
            rotate180: rotate180,
            playerGroupId: groupId,
            playerGroupName: groupName,
            playerNeedsReview: needsReview,
            playerAvatarPath: avatarPath,
            clipNumber: clipNumber,
            verdict: verdict,
            selectionStatus: selectionStatus,
            selectionStatusBeforeExclusion: selectionStatusBeforeExclusion,
            evidence: evidence,
            playerAssignmentSource: source,
            tags: tags
        )
    }

    func withClipNumber(_ value: Int?) -> HighlightClip {
        HighlightClip(
            id: id, title: title, videoURL: videoURL, thumbnail: thumbnail,
            duration: duration, timestamp: timestamp, goalsCount: goalsCount,
            sessionName: sessionName, sourceVideoURL: sourceVideoURL,
            goalTimestamp: goalTimestamp, leadTime: leadTime, trailTime: trailTime,
            rimBox: rimBox, rotate180: rotate180, playerGroupId: playerGroupId,
            playerGroupName: playerGroupName, playerNeedsReview: playerNeedsReview,
            playerAvatarPath: playerAvatarPath, clipNumber: value, verdict: verdict,
            selectionStatus: selectionStatus,
            selectionStatusBeforeExclusion: selectionStatusBeforeExclusion,
            evidence: evidence, playerAssignmentSource: playerAssignmentSource,
            tags: tags
        )
    }

    func withSelectionStatus(_ value: ClipSelectionStatus, before: ClipSelectionStatus?) -> HighlightClip {
        HighlightClip(
            id: id, title: title, videoURL: videoURL, thumbnail: thumbnail,
            duration: duration, timestamp: timestamp, goalsCount: goalsCount,
            sessionName: sessionName, sourceVideoURL: sourceVideoURL,
            goalTimestamp: goalTimestamp, leadTime: leadTime, trailTime: trailTime,
            rimBox: rimBox, rotate180: rotate180, playerGroupId: playerGroupId,
            playerGroupName: playerGroupName, playerNeedsReview: playerNeedsReview,
            playerAvatarPath: playerAvatarPath, clipNumber: clipNumber, verdict: verdict,
            selectionStatus: value, selectionStatusBeforeExclusion: before,
            evidence: evidence, playerAssignmentSource: playerAssignmentSource,
            tags: tags
        )
    }

    func withDuration(_ value: TimeInterval) -> HighlightClip {
        HighlightClip(
            id: id, title: title, videoURL: videoURL, thumbnail: thumbnail,
            duration: value, timestamp: timestamp, goalsCount: goalsCount,
            sessionName: sessionName, sourceVideoURL: sourceVideoURL,
            goalTimestamp: goalTimestamp, leadTime: leadTime, trailTime: trailTime,
            rimBox: rimBox, rotate180: rotate180, playerGroupId: playerGroupId,
            playerGroupName: playerGroupName, playerNeedsReview: playerNeedsReview,
            playerAvatarPath: playerAvatarPath, clipNumber: clipNumber, verdict: verdict,
            selectionStatus: selectionStatus,
            selectionStatusBeforeExclusion: selectionStatusBeforeExclusion,
            evidence: evidence, playerAssignmentSource: playerAssignmentSource,
            tags: tags
        )
    }

    func withSessionName(_ value: String) -> HighlightClip {
        HighlightClip(
            id: id, title: title, videoURL: videoURL, thumbnail: thumbnail,
            duration: duration, timestamp: timestamp, goalsCount: goalsCount,
            sessionName: value, sourceVideoURL: sourceVideoURL,
            goalTimestamp: goalTimestamp, leadTime: leadTime, trailTime: trailTime,
            rimBox: rimBox, rotate180: rotate180, playerGroupId: playerGroupId,
            playerGroupName: playerGroupName, playerNeedsReview: playerNeedsReview,
            playerAvatarPath: playerAvatarPath, clipNumber: clipNumber, verdict: verdict,
            selectionStatus: selectionStatus,
            selectionStatusBeforeExclusion: selectionStatusBeforeExclusion,
            evidence: evidence, playerAssignmentSource: playerAssignmentSource,
            tags: tags
        )
    }

    func withTags(_ value: [String]) -> HighlightClip {
        HighlightClip(
            id: id, title: title, videoURL: videoURL, thumbnail: thumbnail,
            duration: duration, timestamp: timestamp, goalsCount: goalsCount,
            sessionName: sessionName, sourceVideoURL: sourceVideoURL,
            goalTimestamp: goalTimestamp, leadTime: leadTime, trailTime: trailTime,
            rimBox: rimBox, rotate180: rotate180, playerGroupId: playerGroupId,
            playerGroupName: playerGroupName, playerNeedsReview: playerNeedsReview,
            playerAvatarPath: playerAvatarPath, clipNumber: clipNumber, verdict: verdict,
            selectionStatus: selectionStatus,
            selectionStatusBeforeExclusion: selectionStatusBeforeExclusion,
            evidence: evidence, playerAssignmentSource: playerAssignmentSource,
            tags: value
        )
    }
}

/// 有上限的缩略图内存缓存：滚完 1000 个片段也不会让解码图无限常驻内存。
/// 该缓存不做内部加锁，所有访问必须在主线程 / 主 actor 上进行。
final class ThumbnailMemoryCache {
    private var storage: [URL: PlatformImage] = [:]
    private var order: [URL] = []
    private let limit = 200

    subscript(_ url: URL) -> PlatformImage? {
        get { storage[url] }
        set {
            if let image = newValue {
                if storage[url] == nil { order.append(url) }
                storage[url] = image
                if order.count > limit {
                    storage[order.removeFirst()] = nil
                }
            } else {
                storage[url] = nil
                order.removeAll { $0 == url }
            }
        }
    }

    func removeAll() {
        storage.removeAll()
        order.removeAll()
    }

    /// 返回缓存的只读值拷贝；只能在主 actor 上调用（loadExistingClips 在 MainActor.run 内取快照）。
    func snapshot() -> [URL: PlatformImage] {
        storage
    }
}

class ClipManager: ObservableObject {
    static let shared = ClipManager()

    @Published var clips: [HighlightClip] = []

    // 内存缓存：避免切 tab 时重复解码缩略图和时长导致全 App 卡顿
    private let thumbnailCache = ThumbnailMemoryCache()
    private var durationCache: [URL: TimeInterval] = [:]
    private var clipIDCache: [URL: UUID] = [:]
    private var inFlightThumbnails: Set<URL> = []
    private var inFlightDurations: Set<URL> = []
    /// 清缓存代数：主 actor 上递增，用于丢弃清理前排队、清理后才回写的缩略图结果。
    @MainActor private var thumbnailCacheGeneration = 0
    private var pendingThumbUpdates: [URL: PlatformImage] = [:]
    private var pendingFlushWorkItem: DispatchWorkItem?
    private let thumbnailQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.highlightmoment.thumbnail"
        q.qualityOfService = .utility
        q.maxConcurrentOperationCount = 3
        return q
    }()
    private var isReloading = false
    private let metadataLock = NSLock()
    private var metadataStore: [String: ClipMetadataEntry] = [:]
    private let metadataFileName = ".clip_metadata.json"
    private let metadataWriteQueue = DispatchQueue(
        label: "com.highlightmoment.metadata-write",
        qos: .utility
    )
    private let groupingFileName = ".session_grouping.json"
    private var groupingMetaCache: [String: SessionGroupingMeta] = [:]
    
    private let defaultDocumentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
    private let clipsDirectoryName = "HighlightClips"
    /// 测试注入目录；生产实例为 nil，沿用设置中的输出目录。
    private let clipsDirectoryOverride: URL?

    var defaultClipsDirectory: URL {
        defaultDocumentsPath.appendingPathComponent(clipsDirectoryName)
    }

    var clipsDirectory: URL {
        if let clipsDirectoryOverride {
            return clipsDirectoryOverride
        }
        let customPath = SettingsService.shared.customOutputDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !customPath.isEmpty {
            return URL(fileURLWithPath: customPath, isDirectory: true)
        }
        return defaultClipsDirectory
    }
    
    /// 在 Finder 中打开集锦目录
    func openClipsDirectory() {
        createClipsDirectoryIfNeeded()
        #if os(macOS)
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: clipsDirectory.path)
        #endif
    }
    
    private init() {
        clipsDirectoryOverride = nil
        #if os(macOS)
        if !SettingsService.shared.customOutputDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            SecurityScopedBookmarkStore.shared.restoreBookmark(forKey: SecurityScopedBookmarkStore.outputDirectoryKey)
        }
        #endif
        reloadClips()
    }

    /// 单测用：指向临时目录且不自动扫描，避免读写真实集锦目录。
    init(clipsDirectory: URL) {
        clipsDirectoryOverride = clipsDirectory.standardizedFileURL
    }

    // MARK: - 目录与元数据管理
    func createClipsDirectoryIfNeeded() {
        if !FileManager.default.fileExists(atPath: clipsDirectory.path) {
            try? FileManager.default.createDirectory(at: clipsDirectory, withIntermediateDirectories: true)
            print("📁 已创建集锦目录: \(clipsDirectory.path)")
        }
    }

    private var metadataFileURL: URL {
        clipsDirectory.appendingPathComponent(metadataFileName)
    }

    private func metadataKey(for videoURL: URL) -> String {
        let stdVideo = videoURL.standardizedFileURL.path
        let stdRoot = clipsDirectory.standardizedFileURL.path
        if stdVideo.hasPrefix(stdRoot + "/") {
            return String(stdVideo.dropFirst(stdRoot.count + 1))
        }
        return stdVideo
    }

    private func loadMetadataFromDisk() {
        let fileURL = metadataFileURL
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: ClipMetadataEntry].self, from: data) else {
            return
        }
        metadataLock.lock()
        metadataStore = decoded
        metadataLock.unlock()
    }

    private func getMetadataEntry(for videoURL: URL) -> ClipMetadataEntry? {
        let key = metadataKey(for: videoURL)
        metadataLock.lock()
        defer { metadataLock.unlock() }
        return metadataStore[key]
    }

    private func saveMetadataEntry(_ entry: ClipMetadataEntry, for videoURL: URL) {
        let key = metadataKey(for: videoURL)
        let fileURL = metadataFileURL
        metadataLock.lock()
        metadataStore[key] = entry
        let snapshot = metadataStore
        metadataLock.unlock()

        metadataWriteQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: fileURL, options: .atomic)
            }
        }
    }

    /// 批量更新多条元数据，只编码/写盘一次
    private func saveMetadataEntries(_ updates: [(url: URL, entry: ClipMetadataEntry)]) {
        guard !updates.isEmpty else { return }
        let fileURL = metadataFileURL
        metadataLock.lock()
        for update in updates {
            metadataStore[metadataKey(for: update.url)] = update.entry
        }
        let snapshot = metadataStore
        metadataLock.unlock()

        metadataWriteQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: fileURL, options: .atomic)
            }
        }
    }

    private func removeMetadataEntries(for urls: [URL]) {
        guard !urls.isEmpty else { return }
        let fileURL = metadataFileURL
        metadataLock.lock()
        for url in urls {
            metadataStore.removeValue(forKey: metadataKey(for: url))
        }
        let snapshot = metadataStore
        metadataLock.unlock()

        metadataWriteQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: fileURL, options: .atomic)
            }
        }
    }

    // MARK: - 剪辑管理

    func reloadClips() {
        createClipsDirectoryIfNeeded()
        loadMetadataFromDisk()
        loadExistingClips()
    }

    // MARK: - 片段列表合并 / 稳定 ID（可单测纯逻辑）

    static func normalizedClipURL(_ url: URL) -> URL {
        url.standardizedFileURL
    }

    /// 优先复用内存中已有片段的 id，其次磁盘缓存，最后才生成新 id。
    static func resolvedClipIDs(
        videoURLs: [URL],
        inMemoryIDs: [URL: UUID],
        cachedIDs: [URL: UUID],
        makeID: () -> UUID = UUID.init
    ) -> (ids: [URL: UUID], newlyGenerated: [URL: UUID]) {
        var normalizedInMemory: [URL: UUID] = [:]
        for (url, id) in inMemoryIDs {
            normalizedInMemory[normalizedClipURL(url)] = id
        }
        var normalizedCached: [URL: UUID] = [:]
        for (url, id) in cachedIDs {
            normalizedCached[normalizedClipURL(url)] = id
        }
        var ids: [URL: UUID] = [:]
        var newlyGenerated: [URL: UUID] = [:]
        for url in videoURLs {
            let key = normalizedClipURL(url)
            if let id = normalizedInMemory[key] {
                ids[key] = id
            } else if let id = normalizedCached[key] {
                ids[key] = id
            } else {
                let id = makeID()
                ids[key] = id
                newlyGenerated[key] = id
            }
        }
        return (ids, newlyGenerated)
    }

    /// 合并扫描结果与当前内存片段：
    /// - 同 URL 优先保留内存片段（id / 缩略图 / 时长等更新不被覆盖）；
    /// - 扫描开始后新增的内存片段（不在 baseline 中）保留下来；
    /// - 扫描前就存在但磁盘已删的片段仍按磁盘结果移除。
    static func mergeLoadedClips(
        scanned: [HighlightClip],
        current: [HighlightClip],
        baselineURLs: Set<URL>
    ) -> [HighlightClip] {
        var currentByURL: [URL: HighlightClip] = [:]
        for clip in current {
            let key = normalizedClipURL(clip.videoURL)
            if currentByURL[key] == nil { currentByURL[key] = clip }
        }
        var normalizedBaseline = Set<URL>()
        for url in baselineURLs {
            normalizedBaseline.insert(normalizedClipURL(url))
        }

        var merged: [HighlightClip] = []
        var seen = Set<URL>()
        for clip in scanned {
            let key = normalizedClipURL(clip.videoURL)
            guard seen.insert(key).inserted else { continue }
            merged.append(currentByURL[key] ?? clip)
        }
        for clip in current {
            let key = normalizedClipURL(clip.videoURL)
            guard !seen.contains(key), !normalizedBaseline.contains(key) else { continue }
            merged.append(clip)
            seen.insert(key)
        }
        return merged.sorted { $0.timestamp > $1.timestamp }
    }

    /// 在局部数组上完成「去重 + 头部插入 + 缩略图 + 场次重编号」，供 addClip 一次发布。
    static func preparingInsertedClips(
        inserting newClip: HighlightClip,
        into existingClips: [HighlightClip],
        cachedThumbnail: PlatformImage?
    ) -> (clips: [HighlightClip], numbers: [UUID: Int]) {
        var prepared = newClip
        if prepared.thumbnail == nil, let cachedThumbnail {
            prepared = prepared.withThumbnail(cachedThumbnail)
        }
        var updated = existingClips.filter {
            normalizedClipURL($0.videoURL) != normalizedClipURL(newClip.videoURL)
        }
        updated.insert(prepared, at: 0)
        return renumberedClips(updated, inSession: newClip.sessionName)
    }

    static func renumberedClips(
        _ clips: [HighlightClip],
        inSession session: String
    ) -> (clips: [HighlightClip], numbers: [UUID: Int]) {
        let sessionClips = clips.filter { $0.sessionName == session }
        var seenSources = Set<String>()
        let sourceVideoOrder = sessionClips
            .sorted { $0.timestamp < $1.timestamp }
            .compactMap { $0.sourceVideoURL?.path }
            .filter { seenSources.insert($0).inserted }
        let numbers = ClipNumbering.numbers(for: sessionClips, sourceVideoOrder: sourceVideoOrder)
        var updated = clips
        for idx in updated.indices where updated[idx].sessionName == session {
            guard let number = numbers[updated[idx].id] else { continue }
            if updated[idx].clipNumber != number {
                updated[idx] = updated[idx].withClipNumber(number)
            }
        }
        return (updated, numbers)
    }

    func cachedClipID(for videoURL: URL) -> UUID? {
        clipIDCache[Self.normalizedClipURL(videoURL)]
    }

    @MainActor
    func addClip(
        videoURL: URL,
        title: String = "",
        goalsCount: Int = 1,
        sourceVideoURL: URL? = nil,
        goalTimestamp: TimeInterval? = nil,
        leadTime: TimeInterval? = nil,
        trailTime: TimeInterval? = nil,
        rimBox: CGRect? = nil,
        rotate180: Bool = false,
        verdict: GoalVerdict = .made,
        evidence: GoalEvidence? = nil
    ) {
        let duration = durationCache[videoURL] ?? 0
        let fileName = videoURL.deletingPathExtension().lastPathComponent
        let folderName = extractSessionName(for: videoURL)
        // 场次被重命名过：同目录已有片段带 override，新片段要跟过去，不能按文件夹名拆回旧场次
        let renamedSession = clips.first {
            extractSessionName(for: $0.videoURL) == folderName && $0.sessionName != folderName
        }?.sessionName
        let sessionName = renamedSession ?? folderName
        let initialStatus: ClipSelectionStatus = verdict == .ambiguous ? .pending : .keep
        let clipID = UUID()
        let newClip = HighlightClip(
            id: clipID,
            title: title.isEmpty ? extractTitle(from: fileName) : title,
            videoURL: videoURL,
            thumbnail: thumbnailCache[videoURL],
            duration: duration,
            timestamp: Date(),
            goalsCount: goalsCount,
            sessionName: sessionName,
            sourceVideoURL: sourceVideoURL,
            goalTimestamp: goalTimestamp,
            leadTime: leadTime,
            trailTime: trailTime,
            rimBox: rimBox,
            rotate180: rotate180,
            verdict: verdict,
            selectionStatus: initialStatus,
            evidence: evidence
        )
        clipIDCache[Self.normalizedClipURL(videoURL)] = clipID

        let prepared = Self.preparingInsertedClips(
            inserting: newClip,
            into: clips,
            cachedThumbnail: thumbnailCache[videoURL]
        )
        let updatedClips = prepared.clips

        var metadataUpdates: [URL: ClipMetadataEntry] = [:]
        if sourceVideoURL != nil || goalTimestamp != nil || rimBox != nil {
            var entry = getMetadataEntry(for: videoURL) ?? ClipMetadataEntry()
            entry.sourceVideoPath = sourceVideoURL?.path
            entry.goalTimestamp = goalTimestamp
            entry.leadTime = leadTime
            entry.trailTime = trailTime
            if let rimBox {
                entry.rimX = Double(rimBox.origin.x)
                entry.rimY = Double(rimBox.origin.y)
                entry.rimW = Double(rimBox.size.width)
                entry.rimH = Double(rimBox.size.height)
            }
            entry.rotate180 = rotate180
            entry.verdict = verdict
            entry.selectionStatus = initialStatus
            entry.evidence = evidence
            entry.duration = duration
            entry.sessionNameOverride = renamedSession
            metadataUpdates[videoURL] = entry
        }
        for clip in updatedClips where clip.sessionName == sessionName {
            guard let number = prepared.numbers[clip.id] else { continue }
            let currentEntry = metadataUpdates[clip.videoURL]
                ?? getMetadataEntry(for: clip.videoURL)
                ?? ClipMetadataEntry()
            guard currentEntry.clipNumber != number else { continue }
            var entry = currentEntry
            entry.clipNumber = number
            metadataUpdates[clip.videoURL] = entry
        }
        saveMetadataEntries(metadataUpdates.map { (url: $0.key, entry: $0.value) })

        // 一次发布最终数组，避免 remove/insert/renumber/thumbnail 多次触发 UI 刷新
        if clips != updatedClips {
            clips = updatedClips
        }
        updateThumbnail(for: videoURL)
        Task { @MainActor in
            let realDuration = await self.getVideoDuration(from: videoURL)
            // 探测失败（0/非有限值）不写缓存和元数据，留给 requestDuration 稍后重试。
            guard realDuration.isFinite, realDuration > 0 else { return }
            self.durationCache[videoURL] = realDuration
            if let idx = self.clips.firstIndex(where: { $0.videoURL == videoURL }),
               self.clips[idx].duration != realDuration {
                self.clips[idx] = self.clips[idx].withDuration(realDuration)
            }
            var entry = self.getMetadataEntry(for: videoURL) ?? ClipMetadataEntry()
            entry.duration = realDuration
            self.saveMetadataEntry(entry, for: videoURL)
        }
    }

    func removeClip(_ clip: HighlightClip) {
        if let index = clips.firstIndex(where: { $0.id == clip.id || $0.videoURL == clip.videoURL }) {
            clips.remove(at: index)
            removeMetadataEntries(for: [clip.videoURL])
            Task {
                try? await deleteFile(at: clip.videoURL)
            }
            print("🗑️ 删除集锦: \(clip.title)")
        }
    }

    func removeAllClips() {
        let urlsToDelete = clips.map { $0.videoURL }
        clips.removeAll()
        removeMetadataEntries(for: urlsToDelete)
        Task {
            for url in urlsToDelete {
                try? await deleteFile(at: url)
            }
        }
    }

    // MARK: - 片段无损微调时长（基于源视频 Passthrough 重切）

    func retrimClip(
        _ clip: HighlightClip,
        leadTime: TimeInterval,
        trailTime: TimeInterval
    ) async throws -> HighlightClip {
        guard let sourceURL = clip.sourceVideoURL,
              let goalTime = clip.goalTimestamp,
              FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw NSError(
                domain: "ClipManager",
                code: 10,
                userInfo: [NSLocalizedDescriptionKey: LocalizationManager.shared.isChinese ? "原视频文件不存在或已移动，无法重切" : "Source video file not found"]
            )
        }

        let asset = AVURLAsset(url: sourceURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let videoDuration = asset.duration.seconds
        let start = max(0, goalTime - leadTime)
        let end = min(videoDuration, goalTime + trailTime)
        let clipDuration = end - start
        guard clipDuration > 0.2 else {
            throw NSError(
                domain: "ClipManager",
                code: 11,
                userInfo: [NSLocalizedDescriptionKey: LocalizationManager.shared.isChinese ? "有效剪辑区间过短" : "Clip time range too short"]
            )
        }

        let timeRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 600),
            duration: CMTime(seconds: clipDuration, preferredTimescale: 600)
        )

        let parentDir = clip.videoURL.deletingLastPathComponent()
        let tempURL = parentDir.appendingPathComponent(".retrim_\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: tempURL)

        let exportSession: AVAssetExportSession?
        if clip.rotate180, let srcVideoTrack = asset.tracks(withMediaType: .video).first {
            let composition = AVMutableComposition()
            if let compVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try compVideo.insertTimeRange(timeRange, of: srcVideoTrack, at: .zero)
                let naturalSize = srcVideoTrack.naturalSize
                let preferred = srcVideoTrack.preferredTransform
                let transformedRect = CGRect(origin: .zero, size: naturalSize).applying(preferred)
                let renderSize = CGSize(width: abs(transformedRect.width), height: abs(transformedRect.height))
                let flipTransform = preferred
                    .concatenating(CGAffineTransform(translationX: -transformedRect.origin.x, y: -transformedRect.origin.y))
                    .concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: renderSize.width, ty: renderSize.height))
                compVideo.preferredTransform = flipTransform
            }
            if let srcAudioTrack = asset.tracks(withMediaType: .audio).first,
               let compAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try? compAudio.insertTimeRange(timeRange, of: srcAudioTrack, at: .zero)
            }
            exportSession = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)
                ?? AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)
        } else {
            let s = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough)
            s?.timeRange = timeRange
            exportSession = s
        }

        guard let session = exportSession else {
            throw NSError(domain: "ClipManager", code: 12, userInfo: [NSLocalizedDescriptionKey: "无法创建无损重切会话"])
        }

        session.outputURL = tempURL
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        await session.export()

        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: tempURL)
            throw session.error ?? NSError(domain: "ClipManager", code: 13, userInfo: [NSLocalizedDescriptionKey: "无损重切导出失败"])
        }

        do {
            _ = try FileManager.default.replaceItemAt(clip.videoURL, withItemAt: tempURL)
        } catch {
            try? FileManager.default.removeItem(at: clip.videoURL)
            try FileManager.default.moveItem(at: tempURL, to: clip.videoURL)
        }

        let actualLead = goalTime - start
        let actualTrail = end - goalTime
        let oldEntry = getMetadataEntry(for: clip.videoURL)
        // 重切不应清掉球员归属：优先沿用磁盘上的旧元数据，缺失时回落到内存片段
        let resolvedPlayerGroupId = oldEntry?.playerGroupId ?? clip.playerGroupId
        let resolvedPlayerGroupName = oldEntry?.playerGroupName ?? clip.playerGroupName
        let resolvedPlayerNeedsReview = oldEntry?.playerNeedsReview ?? clip.playerNeedsReview
        let resolvedPlayerAvatarPath = oldEntry?.playerAvatarPath ?? clip.playerAvatarPath

        var newEntry = ClipMetadataEntry(
            sourceVideoPath: sourceURL.path,
            goalTimestamp: goalTime,
            leadTime: actualLead,
            trailTime: actualTrail,
            rimBox: clip.rimBox,
            rotate180: clip.rotate180,
            playerGroupId: resolvedPlayerGroupId,
            playerGroupName: resolvedPlayerGroupName,
            playerNeedsReview: resolvedPlayerNeedsReview,
            playerAvatarPath: resolvedPlayerAvatarPath,
            clipNumber: oldEntry?.clipNumber ?? clip.clipNumber,
            verdict: oldEntry?.verdict ?? clip.verdict,
            selectionStatus: oldEntry?.selectionStatus ?? clip.selectionStatus,
            selectionStatusBeforeExclusion: oldEntry?.selectionStatusBeforeExclusion
                ?? clip.selectionStatusBeforeExclusion,
            evidence: oldEntry?.evidence ?? clip.evidence,
            playerAssignmentSource: oldEntry?.playerAssignmentSource
                ?? clip.playerAssignmentSource,
            sessionNameOverride: oldEntry?.sessionNameOverride
        )

        let measuredDuration = await getVideoDuration(from: clip.videoURL)
        let finalDuration = measuredDuration > 0.1 ? measuredDuration : clipDuration
        newEntry.duration = finalDuration
        saveMetadataEntry(newEntry, for: clip.videoURL)
        let newThumb = await generateThumbnail(for: clip.videoURL)
        if let newThumb {
            // 重切后视频 mtime 变化，磁盘缓存键随之变化；这里补写新键，避免下次重新解码。
            saveThumbnailToDisk(newThumb, videoURL: clip.videoURL)
        }

        return await MainActor.run {
            self.durationCache[clip.videoURL] = finalDuration
            if let newThumb = newThumb {
                self.thumbnailCache[clip.videoURL] = newThumb
            } else {
                self.thumbnailCache[clip.videoURL] = nil
            }

            let updatedClip = HighlightClip(
                id: clip.id,
                title: clip.title,
                videoURL: clip.videoURL,
                thumbnail: newThumb ?? clip.thumbnail,
                duration: finalDuration,
                timestamp: clip.timestamp,
                goalsCount: clip.goalsCount,
                sessionName: clip.sessionName,
                sourceVideoURL: sourceURL,
                goalTimestamp: goalTime,
                leadTime: actualLead,
                trailTime: actualTrail,
                rimBox: clip.rimBox,
                rotate180: clip.rotate180,
                playerGroupId: resolvedPlayerGroupId,
                playerGroupName: resolvedPlayerGroupName,
                playerNeedsReview: resolvedPlayerNeedsReview,
                playerAvatarPath: resolvedPlayerAvatarPath,
                clipNumber: clip.clipNumber,
                verdict: clip.verdict,
                selectionStatus: clip.selectionStatus,
                selectionStatusBeforeExclusion: clip.selectionStatusBeforeExclusion,
                evidence: clip.evidence,
                playerAssignmentSource: clip.playerAssignmentSource
            )

            if let idx = self.clips.firstIndex(where: { $0.id == clip.id || $0.videoURL == clip.videoURL }) {
                self.clips[idx] = updatedClip
            }
            return updatedClip
        }
    }
    
    // MARK: - 原生一键合并集锦（支持原画比例、9:16 篮筐锚点构图与相邻重叠片段无缝去重）

    struct PreparedMergeSegment {
        let assetURL: URL
        let trimStart: TimeInterval
        let trimDuration: TimeInterval?
        let applyRotate180: Bool
        let rimBox: CGRect?
        let sessionName: String
    }

    static func planMergeSegments(
        for selectedClips: [HighlightClip]
    ) -> (segments: [PreparedMergeSegment], overlapCount: Int, estimatedDuration: TimeInterval) {
        guard !selectedClips.isEmpty else { return ([], 0, 0) }

        var minDateBySource: [String: Date] = [:]
        for c in selectedClips {
            if let src = c.sourceVideoURL?.standardizedFileURL.path {
                if let prev = minDateBySource[src] {
                    if c.timestamp < prev { minDateBySource[src] = c.timestamp }
                } else {
                    minDateBySource[src] = c.timestamp
                }
            }
        }

        let orderedClips = selectedClips.sorted { a, b in
            let anchorA = a.sourceVideoURL.flatMap { minDateBySource[$0.standardizedFileURL.path] } ?? a.timestamp
            let anchorB = b.sourceVideoURL.flatMap { minDateBySource[$0.standardizedFileURL.path] } ?? b.timestamp
            if anchorA != anchorB { return anchorA < anchorB }
            let goalA = a.goalTimestamp ?? -1
            let goalB = b.goalTimestamp ?? -1
            if goalA != goalB { return goalA < goalB }
            if a.timestamp != b.timestamp { return a.timestamp < b.timestamp }
            return a.videoURL.path < b.videoURL.path
        }

        let defaultLead = SettingsService.shared.clipLeadSeconds
        func sourceBounds(for clip: HighlightClip) -> (start: TimeInterval, end: TimeInterval)? {
            guard clip.sourceVideoURL != nil, let goal = clip.goalTimestamp else { return nil }
            let lead = clip.leadTime ?? defaultLead
            let start = max(0, goal - lead)
            let end = clip.trailTime.map { goal + $0 } ?? (start + clip.duration)
            return end > start ? (start, end) : nil
        }

        var segments: [PreparedMergeSegment] = []
        var overlapCount = 0
        var estimatedDuration: TimeInterval = 0
        var i = 0

        while i < orderedClips.count {
            let first = orderedClips[i]
            guard let srcURL = first.sourceVideoURL,
                  let firstBounds = sourceBounds(for: first) else {
                segments.append(PreparedMergeSegment(
                    assetURL: first.videoURL,
                    trimStart: 0,
                    trimDuration: nil,
                    applyRotate180: false,
                    rimBox: first.rimBox,
                    sessionName: first.sessionName
                ))
                estimatedDuration += first.duration
                i += 1
                continue
            }

            var mergedEnd = firstBounds.end
            var mergedRim = first.rimBox
            var j = i + 1

            while j < orderedClips.count {
                let next = orderedClips[j]
                guard let nextSrc = next.sourceVideoURL,
                      nextSrc.standardizedFileURL == srcURL.standardizedFileURL,
                      next.rotate180 == first.rotate180,
                      let nextBounds = sourceBounds(for: next),
                      nextBounds.start < mergedEnd - 0.05 else {
                    break
                }
                overlapCount += 1
                mergedEnd = max(mergedEnd, nextBounds.end)
                if mergedRim == nil {
                    mergedRim = next.rimBox
                }
                j += 1
            }

            if j == i + 1 {
                segments.append(PreparedMergeSegment(
                    assetURL: first.videoURL,
                    trimStart: 0,
                    trimDuration: nil,
                    applyRotate180: false,
                    rimBox: first.rimBox,
                    sessionName: first.sessionName
                ))
                estimatedDuration += first.duration
            } else if FileManager.default.fileExists(atPath: srcURL.path) {
                // 源视频仍在本地：直接从源视频无缝提取整段连续区间，彻底消除拼接跳帧
                let span = max(0.2, mergedEnd - firstBounds.start)
                segments.append(PreparedMergeSegment(
                    assetURL: srcURL,
                    trimStart: firstBounds.start,
                    trimDuration: span,
                    applyRotate180: first.rotate180,
                    rimBox: mergedRim,
                    sessionName: first.sessionName
                ))
                estimatedDuration += span
            } else {
                // 源视频已离线（如拔出相机存储卡）：从后一段导出切片头部精确裁掉重叠秒数
                segments.append(PreparedMergeSegment(
                    assetURL: first.videoURL,
                    trimStart: 0,
                    trimDuration: nil,
                    applyRotate180: false,
                    rimBox: first.rimBox ?? mergedRim,
                    sessionName: first.sessionName
                ))
                estimatedDuration += first.duration
                var runningEnd = firstBounds.end

                for k in (i + 1)..<j {
                    let sub = orderedClips[k]
                    if let subBounds = sourceBounds(for: sub) {
                        let overlap = max(0, runningEnd - subBounds.start)
                        let remain = sub.duration - overlap
                        if remain > 0.15 {
                            segments.append(PreparedMergeSegment(
                                assetURL: sub.videoURL,
                                trimStart: overlap,
                                trimDuration: remain,
                                applyRotate180: false,
                                rimBox: sub.rimBox ?? mergedRim,
                                sessionName: sub.sessionName
                            ))
                            estimatedDuration += remain
                        }
                        runningEnd = max(runningEnd, subBounds.end)
                    }
                }
            }

            i = j
        }

        return (segments, overlapCount, estimatedDuration)
    }

    func mergeClips(
        _ selectedClips: [HighlightClip],
        aspectMode: MergeAspectMode,
        outputURL: URL,
        onProgress: @escaping (Double) -> Void
    ) async throws -> URL {
        let aspectMode = IOSV1Policy.resolvedMergeAspectMode(aspectMode)
        guard !selectedClips.isEmpty else {
            throw NSError(domain: "ClipManager", code: 1, userInfo: [NSLocalizedDescriptionKey: "请至少选择一个片段"])
        }

        let composition = AVMutableComposition()
        guard let compVideoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw NSError(domain: "ClipManager", code: 2, userInfo: [NSLocalizedDescriptionKey: "无法创建合成视频轨道"])
        }
        let compAudioTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        )

        var cursorTime = CMTime.zero
        var renderSize: CGSize = CGSize(width: 1920, height: 1080)
        var targetFPS: Float = 30.0
        var instructions: [AVMutableVideoCompositionInstruction] = []
        var firstVideoSet = false
        var firstTransform: CGAffineTransform = .identity
        var firstNaturalSize: CGSize = .zero
        var firstVideoCodec: FourCharCode?
        var firstHasAudio: Bool?
        var firstAudioCodec: FourCharCode?
        var canPassthrough = (aspectMode == .original)
        var assetCache: [URL: AVURLAsset] = [:]

        let mergePlan = Self.planMergeSegments(for: selectedClips)
        var sessionRimFallback: [String: CGRect] = [:]
        for c in selectedClips {
            if let rim = c.rimBox, sessionRimFallback[c.sessionName] == nil {
                sessionRimFallback[c.sessionName] = rim
            }
        }

        for seg in mergePlan.segments {
            try Task.checkCancellation()
            let asset: AVURLAsset
            if let cached = assetCache[seg.assetURL] {
                asset = cached
            } else {
                let created = AVURLAsset(url: seg.assetURL)
                assetCache[seg.assetURL] = created
                asset = created
            }
            let assetSeconds = asset.duration.seconds
            guard assetSeconds > 0.05,
                  let srcVideo = asset.tracks(withMediaType: .video).first else {
                continue
            }

            let safeStart = min(max(0, seg.trimStart), max(0, assetSeconds - 0.05))
            let maxAvailable = assetSeconds - safeStart
            let actualDurSeconds = seg.trimDuration.map { min($0, maxAvailable) } ?? maxAvailable
            guard actualDurSeconds > 0.05 else { continue }

            let rangeStart = CMTime(seconds: safeStart, preferredTimescale: 600)
            let rangeDuration = CMTime(seconds: actualDurSeconds, preferredTimescale: 600)
            let timeRange = CMTimeRange(start: rangeStart, duration: rangeDuration)
            try compVideoTrack.insertTimeRange(timeRange, of: srcVideo, at: cursorTime)

            let srcAudio = asset.tracks(withMediaType: .audio).first
            if let srcAudio, let compAudioTrack = compAudioTrack {
                try? compAudioTrack.insertTimeRange(timeRange, of: srcAudio, at: cursorTime)
            }

            let naturalSize = srcVideo.naturalSize
            let preferred = srcVideo.preferredTransform
            let videoCodec = Self.mediaSubType(of: srcVideo)
            let hasAudio = (srcAudio != nil)
            let audioCodec = srcAudio.flatMap { Self.mediaSubType(of: $0) }
            let transformedRect = CGRect(origin: .zero, size: naturalSize).applying(preferred)
            let uprightSize = CGSize(width: abs(transformedRect.width), height: abs(transformedRect.height))

            if !firstVideoSet {
                firstVideoSet = true
                firstTransform = preferred
                firstNaturalSize = naturalSize
                firstVideoCodec = videoCodec
                firstHasAudio = hasAudio
                firstAudioCodec = audioCodec
                targetFPS = max(24, srcVideo.nominalFrameRate)
                switch aspectMode {
                case .original:
                    renderSize = uprightSize
                case .vertical9x16:
                    renderSize = CGSize(width: 1080, height: 1920)
                }
            }

            // 只有原比例、无旋转且各片段分辨率/方向/音视频编码完全一致时，才能无损直通拼接。
            if canPassthrough {
                let sameSize = abs(naturalSize.width - firstNaturalSize.width) < 0.5
                    && abs(naturalSize.height - firstNaturalSize.height) < 0.5
                let sameTransform = preferred == firstTransform
                let sameVideoCodec = (videoCodec != nil && videoCodec == firstVideoCodec)
                let sameAudio = (hasAudio == firstHasAudio) && (!hasAudio || (audioCodec != nil && audioCodec == firstAudioCodec))
                if seg.applyRotate180 || !sameSize || !sameTransform || !sameVideoCodec || !sameAudio {
                    canPassthrough = false
                }
            }

            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: cursorTime, duration: rangeDuration)
            let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: compVideoTrack)

            // 先修正源轨道自身方向到正立坐标系（若直接从源视频无缝提取且开启了 180° 翻转，则在此补齐翻转矩阵）
            var transform = preferred.concatenating(
                CGAffineTransform(translationX: -transformedRect.origin.x, y: -transformedRect.origin.y)
            )
            if seg.applyRotate180 {
                transform = transform.concatenating(
                    CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: uprightSize.width, ty: uprightSize.height)
                )
            }

            if aspectMode == .vertical9x16 {
                // Aspect Fill 智能构图裁剪至 9:16 竖屏：优先以 AI 锁定的篮筐中心为水平 C 位锚点，侧拍也不出画
                let scale = max(renderSize.width / uprightSize.width, renderSize.height / uprightSize.height)
                let scaledWidth = uprightSize.width * scale
                let scaledHeight = uprightSize.height * scale
                let effectiveRim = seg.rimBox ?? sessionRimFallback[seg.sessionName]

                let tx: CGFloat
                let ty: CGFloat
                if let rim = effectiveRim {
                    let minTx = min(0, renderSize.width - scaledWidth)
                    let desiredTx = renderSize.width * 0.5 - (rim.midX * scaledWidth)
                    tx = min(max(desiredTx, minTx), 0)

                    let minTy = min(0, renderSize.height - scaledHeight)
                    let desiredTy = renderSize.height * 0.32 - (rim.midY * scaledHeight)
                    ty = min(max(desiredTy, minTy), 0)
                } else {
                    tx = (renderSize.width - scaledWidth) / 2.0
                    ty = (renderSize.height - scaledHeight) / 2.0
                }
                transform = transform
                    .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                    .concatenating(CGAffineTransform(translationX: tx, y: ty))
            } else if uprightSize != renderSize {
                let scale = min(renderSize.width / uprightSize.width, renderSize.height / uprightSize.height)
                let tx = (renderSize.width - uprightSize.width * scale) / 2.0
                let ty = (renderSize.height - uprightSize.height * scale) / 2.0
                transform = transform
                    .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                    .concatenating(CGAffineTransform(translationX: tx, y: ty))
            }

            layerInstruction.setTransform(transform, at: cursorTime)
            instruction.layerInstructions = [layerInstruction]
            instructions.append(instruction)

            cursorTime = CMTimeAdd(cursorTime, rangeDuration)
        }
        
        guard cursorTime.seconds > 0 else {
            throw NSError(domain: "ClipManager", code: 3, userInfo: [NSLocalizedDescriptionKey: "没有可合并的有效视频轨道"])
        }

        if firstVideoSet {
            compVideoTrack.preferredTransform = firstTransform
        }

        // 优先尝试无损直通拼接（零重编码、保留原画质与原码率、速度极快）。
        if canPassthrough {
            do {
                return try await runExportSession(
                    composition: composition,
                    presetName: AVAssetExportPresetPassthrough,
                    videoComposition: nil,
                    shouldOptimizeForNetworkUse: false,
                    outputURL: outputURL,
                    onProgress: onProgress
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Passthrough 不兼容该素材组合时，自动清理并回退到重编码。
                Self.removeTempOutput(at: outputURL)
                try Task.checkCancellation()
            }
        }

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(targetFPS.rounded()))
        videoComposition.instructions = instructions

        return try await runExportSession(
            composition: composition,
            presetName: AVAssetExportPresetHighestQuality,
            videoComposition: videoComposition,
            shouldOptimizeForNetworkUse: true,
            outputURL: outputURL,
            onProgress: onProgress
        )
    }

    private func runExportSession(
        composition: AVMutableComposition,
        presetName: String,
        videoComposition: AVMutableVideoComposition?,
        shouldOptimizeForNetworkUse: Bool,
        outputURL: URL,
        onProgress: @escaping (Double) -> Void
    ) async throws -> URL {
        Self.removeTempOutput(at: outputURL)

        guard let exporter = AVAssetExportSession(asset: composition, presetName: presetName) else {
            throw NSError(domain: "ClipManager", code: 4, userInfo: [NSLocalizedDescriptionKey: "无法创建合并导出会话"])
        }
        guard exporter.supportedFileTypes.contains(.mp4) else {
            throw NSError(domain: "ClipManager", code: 4, userInfo: [NSLocalizedDescriptionKey: "当前预设不支持导出 MP4"])
        }
        exporter.outputURL = outputURL
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = shouldOptimizeForNetworkUse
        exporter.videoComposition = videoComposition

        let exporterBox = ExportSessionBox(exporter)
        let progressTask = Task {
            while !Task.isCancelled {
                if exporterBox.isCancelled {
                    exporterBox.cancel()
                    break
                }
                let p = Double(exporter.progress)
                await MainActor.run {
                    onProgress(p)
                }
                if exporter.status == .completed || exporter.status == .failed || exporter.status == .cancelled {
                    break
                }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }
        defer { progressTask.cancel() }

        try Task.checkCancellation()

        await withTaskCancellationHandler {
            await exporter.export()
        } onCancel: {
            exporterBox.cancel()
        }
        progressTask.cancel()

        if Task.isCancelled || exporterBox.isCancelled || exporter.status == .cancelled {
            Self.removeTempOutput(at: outputURL)
            throw CancellationError()
        }

        await MainActor.run {
            onProgress(1.0)
        }

        switch exporter.status {
        case .completed:
            return outputURL
        case .failed:
            Self.removeTempOutput(at: outputURL)
            throw exporter.error ?? NSError(domain: "ClipManager", code: 5, userInfo: [NSLocalizedDescriptionKey: "导出合并视频失败"])
        case .cancelled:
            Self.removeTempOutput(at: outputURL)
            throw CancellationError()
        default:
            Self.removeTempOutput(at: outputURL)
            throw NSError(domain: "ClipManager", code: 7, userInfo: [NSLocalizedDescriptionKey: "导出状态异常"])
        }
    }

    private static func mediaSubType(of track: AVAssetTrack) -> FourCharCode? {
        guard let rawDesc = track.formatDescriptions.first else { return nil }
        let desc = rawDesc as! CMFormatDescription
        return CMFormatDescriptionGetMediaSubType(desc)
    }

    /// 读取导出输出文件或 AVAssetExportSession Safe-Save `.sb-*` 临时文件的当前已写入字节数。
    static func currentOutputBytes(at outputURL: URL) -> Int64 {
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: outputURL.path),
           let size = attrs[.size] as? Int64,
           size > 0 {
            return size
        }
        let dir = outputURL.deletingLastPathComponent()
        let prefix = outputURL.lastPathComponent + ".sb-"
        guard let items = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey],
            options: []
        ) else {
            return 0
        }
        var maxSize: Int64 = 0
        for item in items where item.lastPathComponent.hasPrefix(prefix) {
            if let size = (try? item.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                maxSize = max(maxSize, Int64(size))
            }
        }
        return maxSize
    }

    private static func removeTempOutput(at outputURL: URL) {
        let fm = FileManager.default
        try? fm.removeItem(at: outputURL)
        let dir = outputURL.deletingLastPathComponent()
        let prefix = outputURL.lastPathComponent + ".sb-"
        if let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for item in items where item.lastPathComponent.hasPrefix(prefix) {
                try? fm.removeItem(at: item)
            }
        }
    }

    private final class ExportSessionBox: @unchecked Sendable {
        private let session: AVAssetExportSession
        private let lock = NSLock()
        private var cancelled = false

        init(_ session: AVAssetExportSession) { self.session = session }

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
            session.cancelExport()
        }
    }
    
    // MARK: - 文件操作
    private func deleteFile(at url: URL) async throws {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .background).async {
                do {
                    try FileManager.default.removeItem(at: url)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
    
    // MARK: - 视频处理
    
    private func getVideoDuration(from url: URL) async -> TimeInterval {
        await withCheckedContinuation { continuation in
            Task.detached {
                autoreleasepool {
                    let asset = AVAsset(url: url)
                    let duration = asset.duration.seconds
                    continuation.resume(returning: duration.isFinite ? duration : 0)
                }
            }
        }
    }
    
    func generateThumbnail(for videoURL: URL, at seconds: TimeInterval? = nil) async -> PlatformImage? {
        await withCheckedContinuation { continuation in
            Task.detached {
                autoreleasepool {
                    do {
                        let asset = AVAsset(url: videoURL)
                        let generator = AVAssetImageGenerator(asset: asset)
                        generator.appliesPreferredTrackTransform = true
                        generator.maximumSize = CGSize(width: 480, height: 270)
                        let fastTolerance = CMTime(seconds: 2.0, preferredTimescale: 600)
                        generator.requestedTimeToleranceBefore = fastTolerance
                        generator.requestedTimeToleranceAfter = fastTolerance

                        let dur = asset.duration.seconds
                        let targetSec = seconds ?? min(max(dur * 0.55, 0.5), max(dur - 0.1, 0.0))
                        let time = CMTime(seconds: max(0, targetSec), preferredTimescale: 600)

                        let imageRef = try generator.copyCGImage(at: time, actualTime: nil)
                        let thumbnail = PlatformImage.from(cgImage: imageRef)
                        continuation.resume(returning: thumbnail)
                    } catch {
                        continuation.resume(returning: nil)
                    }
                }
            }
        }
    }

    private func generateThumbnailSync(for videoURL: URL, at seconds: TimeInterval? = nil) -> PlatformImage? {
        autoreleasepool {
            do {
                let asset = AVAsset(url: videoURL)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 480, height: 270)
                let fastTolerance = CMTime(seconds: 2.0, preferredTimescale: 600)
                generator.requestedTimeToleranceBefore = fastTolerance
                generator.requestedTimeToleranceAfter = fastTolerance

                let dur = asset.duration.seconds
                let targetSec = seconds ?? min(max(dur * 0.55, 0.5), max(dur - 0.1, 0.0))
                let time = CMTime(seconds: max(0, targetSec), preferredTimescale: 600)

                let imageRef = try generator.copyCGImage(at: time, actualTime: nil)
                return PlatformImage.from(cgImage: imageRef)
            } catch {
                return nil
            }
        }
    }

    @MainActor
    func ensureThumbnail(for videoURL: URL) {
        updateThumbnail(for: videoURL)
    }

    /// 只对可见卡片调用；内部去重，已在缓存或生成中会直接返回。
    @MainActor
    func requestThumbnail(for clip: HighlightClip) {
        updateThumbnail(for: clip.videoURL)
    }

    /// 旧数据 duration 为 0 时按需补测并落盘；失败不写 0，下次出现可重试。
    @MainActor
    func requestDuration(for clip: HighlightClip) {
        let videoURL = clip.videoURL
        guard (durationCache[videoURL] ?? 0) <= 0, !inFlightDurations.contains(videoURL) else { return }
        inFlightDurations.insert(videoURL)

        Task { @MainActor in
            let real = await self.getVideoDuration(from: videoURL)
            self.inFlightDurations.remove(videoURL)
            guard real.isFinite, real > 0 else { return }

            self.durationCache[videoURL] = real
            if let idx = self.clips.firstIndex(where: { $0.videoURL == videoURL }),
               self.clips[idx].duration != real {
                self.clips[idx] = self.clips[idx].withDuration(real)
            }
            var entry = self.getMetadataEntry(for: videoURL) ?? ClipMetadataEntry()
            entry.duration = real
            self.saveMetadataEntry(entry, for: videoURL)
        }
    }

    // MARK: - 缩略图磁盘缓存

    private var thumbnailCacheDirectory: URL {
        clipsDirectory.appendingPathComponent(".thumbnails", isDirectory: true)
    }

    /// 稳定键：视频标准化路径的 SHA-256，冷启动/重新分配 clip UUID 都不变。
    private func thumbnailCacheKey(for videoURL: URL) -> String {
        let path = videoURL.standardizedFileURL.path
        let digest = SHA256.hash(data: Data(path.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// 缓存文件名 = 稳定路径键 + 视频 mtime；重切改变 mtime 后自然失效。
    private func thumbnailCacheFileName(for videoURL: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: videoURL.path)
        let mtime = (attrs?[.modificationDate] as? Date).map { Int($0.timeIntervalSince1970) } ?? 0
        return "\(thumbnailCacheKey(for: videoURL))-\(mtime).jpg"
    }

    /// 只认稳定键格式（64 位小写十六进制 + mtime + .jpg），
    /// 用于把原子写入的临时文件、目录和其它文件排除在清理之外。
    private func isThumbnailCacheFileName(_ name: String) -> Bool {
        name.range(of: "^[0-9a-f]{64}-\\d+\\.jpg$", options: .regularExpression) != nil
    }

    private func thumbnailCacheURL(for videoURL: URL) -> URL {
        thumbnailCacheDirectory.appendingPathComponent(thumbnailCacheFileName(for: videoURL))
    }

    private func loadThumbnailFromDisk(videoURL: URL) -> PlatformImage? {
        guard let data = try? Data(contentsOf: thumbnailCacheURL(for: videoURL)) else { return nil }
        guard let image = PlatformImage(data: data) else { return nil }
        #if os(macOS)
        // NSImage(data:) 延迟解码 JPEG，首次绘制会在主线程解码；这里在缩略图后台队列强制解码，
        // 避免滚动经过新卡片时主线程掉帧。
        var rect = CGRect(origin: .zero, size: image.size)
        _ = image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        #endif
        return image
    }

    private func saveThumbnailToDisk(_ image: PlatformImage, videoURL: URL) {
        try? FileManager.default.createDirectory(at: thumbnailCacheDirectory, withIntermediateDirectories: true)
        guard let data = image.jpegEncodedData(compressionQuality: 0.82) else { return }
        try? data.write(to: thumbnailCacheURL(for: videoURL), options: .atomic)
    }

    /// 启动后后台清理：只保留当前片段的稳定键，顺带清掉重切/删除产生的孤儿文件。
    private func pruneThumbnailCache(in rootDir: URL, liveVideoURLs: [URL]) {
        let directory = rootDir.appendingPathComponent(".thumbnails", isDirectory: true)
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsSubdirectoryDescendants]
        ) else {
            return
        }
        // 与写入路径共用同一个文件名生成函数，避免键格式漂移；同样只接受稳定键格式。
        let liveNames = Set(
            liveVideoURLs
                .map { thumbnailCacheFileName(for: $0) }
                .filter { isThumbnailCacheFileName($0) }
        )
        for entry in entries {
            let name = entry.lastPathComponent
            guard isThumbnailCacheFileName(name) else { continue }
            guard !liveNames.contains(name) else { continue }
            try? fileManager.removeItem(at: entry)
        }
    }

    /// 仅清理缩略图内存缓存并取消在途解码（保留磁盘缓存，供 iOS 内存警告快速降峰调用）。
    @MainActor
    func clearThumbnailMemoryCache() {
        thumbnailCacheGeneration &+= 1
        thumbnailQueue.cancelAllOperations()
        inFlightThumbnails.removeAll()
        pendingThumbUpdates.removeAll()
        pendingFlushWorkItem?.cancel()
        pendingFlushWorkItem = nil
        thumbnailCache.removeAll()
        let cleared = clips.map { $0.thumbnail == nil ? $0 : $0.withThumbnail(nil) }
        if cleared != clips {
            clips = cleared
        }
    }

    /// 清理内存缩略图缓存与磁盘缓存目录（供设置页「清理缓存」调用）。
    @MainActor
    func clearThumbnailCaches() {
        // 先取消排队中的缩略图任务并推进代数，避免清完后旧任务把目录/内存缓存写回来。
        thumbnailCacheGeneration &+= 1
        thumbnailQueue.cancelAllOperations()
        inFlightThumbnails.removeAll()
        pendingThumbUpdates.removeAll()
        thumbnailCache.removeAll()
        try? FileManager.default.removeItem(at: thumbnailCacheDirectory)
    }

    @MainActor
    private func updateThumbnail(for videoURL: URL) {
        if let cached = thumbnailCache[videoURL] {
            if let index = self.clips.firstIndex(where: { $0.videoURL == videoURL }), self.clips[index].thumbnail == nil {
                self.clips[index] = self.clips[index].withThumbnail(cached)
            }
            return
        }

        guard !inFlightThumbnails.contains(videoURL) else { return }
        inFlightThumbnails.insert(videoURL)

        // 使用专用限流 OperationQueue，避免在 Swift 协作线程池上调用 DispatchSemaphore.wait 导致全 App 卡死。
        // 显式检查取消状态，并在主线程回写前核对清缓存代数：
        // clearThumbnailCaches() 取消/清理后，旧任务的结果必须丢弃。
        let generation = thumbnailCacheGeneration
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let self = self, operation?.isCancelled != true else { return }

            // 磁盘命中时直接复用，跳过视频解码
            if let disk = self.loadThumbnailFromDisk(videoURL: videoURL) {
                Task { @MainActor in
                    guard self.thumbnailCacheGeneration == generation else {
                        self.inFlightThumbnails.remove(videoURL)
                        return
                    }
                    self.inFlightThumbnails.remove(videoURL)
                    self.thumbnailCache[videoURL] = disk
                    self.pendingThumbUpdates[videoURL] = disk
                    self.scheduleThumbnailFlush()
                }
                return
            }

            let thumbnail = self.generateThumbnailSync(for: videoURL)
            guard operation?.isCancelled != true else { return }
            if let thumbnail {
                self.saveThumbnailToDisk(thumbnail, videoURL: videoURL)
            }
            Task { @MainActor in
                guard self.thumbnailCacheGeneration == generation else {
                    self.inFlightThumbnails.remove(videoURL)
                    return
                }
                self.inFlightThumbnails.remove(videoURL)
                guard let thumbnail = thumbnail else { return }
                self.thumbnailCache[videoURL] = thumbnail
                self.pendingThumbUpdates[videoURL] = thumbnail
                self.scheduleThumbnailFlush()
            }
        }
        thumbnailQueue.addOperation(operation)
    }

    @MainActor
    private func scheduleThumbnailFlush() {
        guard pendingFlushWorkItem == nil else { return }
        let generation = thumbnailCacheGeneration
        let work = DispatchWorkItem { [weak self] in
            // 该 work item 由 DispatchQueue.main.asyncAfter 执行，隔离在主线程上。
            MainActor.assumeIsolated {
                guard let self = self else { return }
                self.pendingFlushWorkItem = nil
                guard self.thumbnailCacheGeneration == generation else { return }
                guard !self.pendingThumbUpdates.isEmpty else { return }
                let updates = self.pendingThumbUpdates
                self.pendingThumbUpdates.removeAll()

                var updatedClips = self.clips
                var changed = false
                for idx in updatedClips.indices {
                    let url = updatedClips[idx].videoURL
                    if let thumb = updates[url], updatedClips[idx].thumbnail !== thumb {
                        updatedClips[idx] = updatedClips[idx].withThumbnail(thumb)
                        changed = true
                    }
                }
                if changed {
                    self.clips = updatedClips
                }
            }
        }
        pendingFlushWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    // MARK: - 数据持久化

    private func loadExistingClips() {
        guard !isReloading else { return }
        isReloading = true
        let rootDir = clipsDirectory
        // 在主线程同步抓取基线，确保扫描期间新增的片段不会被覆盖/丢弃。
        let cachedThumbs = thumbnailCache.snapshot()
        let cachedDurs = durationCache
        var normalizedCachedIDs: [URL: UUID] = [:]
        for (url, id) in clipIDCache {
            normalizedCachedIDs[Self.normalizedClipURL(url)] = id
        }
        let currentSnapshot = clips
        let baselineURLs = Set(currentSnapshot.map { Self.normalizedClipURL($0.videoURL) })
        var inMemoryIDs: [URL: UUID] = [:]
        for clip in currentSnapshot {
            let key = Self.normalizedClipURL(clip.videoURL)
            if inMemoryIDs[key] == nil { inMemoryIDs[key] = clip.id }
        }

        Task.detached(priority: .utility) { [weak self] in
            guard let self = self else { return }
            defer {
                Task { @MainActor in self.isReloading = false }
            }

            guard let enumerator = FileManager.default.enumerator(
                at: rootDir,
                includingPropertiesForKeys: [.creationDateKey],
                options: [.skipsHiddenFiles]
            ) else {
                return
            }

            var videoFiles: [URL] = []
            for case let fileURL as URL in enumerator {
                if fileURL.pathExtension.lowercased() == "mp4" {
                    videoFiles.append(fileURL)
                }
            }

            videoFiles.sort { url1, url2 in
                let date1 = (try? url1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let date2 = (try? url2.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return date1 > date2
            }

            let resolvedIDs = Self.resolvedClipIDs(
                videoURLs: videoFiles,
                inMemoryIDs: inMemoryIDs,
                cachedIDs: normalizedCachedIDs
            )
            var loadedClips: [HighlightClip] = []

            for videoURL in videoFiles {
                let clipID = resolvedIDs.ids[Self.normalizedClipURL(videoURL)] ?? UUID()

                let fileName = videoURL.deletingPathExtension().lastPathComponent
                let goalsCount = self.extractGoalsCount(from: fileName)
                let creationDate = (try? videoURL.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
                let meta = self.getMetadataEntry(for: videoURL)
                let sessionName = SessionNameResolver.resolve(
                    sessionOverride: meta?.sessionNameOverride,
                    folderName: self.extractSessionName(for: videoURL)
                )
                let sourceURL = meta?.sourceVideoPath.map { URL(fileURLWithPath: $0) }
                let duration = cachedDurs[videoURL] ?? meta?.duration ?? 0

                loadedClips.append(HighlightClip(
                    id: clipID,
                    title: self.extractTitle(from: fileName),
                    videoURL: videoURL,
                    thumbnail: cachedThumbs[videoURL],
                    duration: duration,
                    timestamp: creationDate,
                    goalsCount: goalsCount,
                    sessionName: sessionName,
                    sourceVideoURL: sourceURL,
                    goalTimestamp: meta?.goalTimestamp,
                    leadTime: meta?.leadTime,
                    trailTime: meta?.trailTime,
                    rimBox: meta?.rimBox,
                    rotate180: meta?.rotate180 ?? false,
                    playerGroupId: meta?.playerGroupId,
                    playerGroupName: meta?.playerGroupName,
                    playerNeedsReview: meta?.playerNeedsReview ?? false,
                    playerAvatarPath: meta?.playerAvatarPath,
                    clipNumber: meta?.clipNumber,
                    verdict: meta?.verdict ?? .made,
                    selectionStatus: meta?.selectionStatus ?? .keep,
                    selectionStatusBeforeExclusion: meta?.selectionStatusBeforeExclusion,
                    evidence: meta?.evidence,
                    playerAssignmentSource: meta?.playerAssignmentSource ?? .auto,
                    tags: meta?.tags ?? []
                ))
            }

            loadedClips.sort { $0.timestamp > $1.timestamp }

            let liveURLs = await MainActor.run { () -> [URL] in
                for (url, id) in resolvedIDs.ids {
                    self.clipIDCache[url] = id
                }
                let merged = Self.mergeLoadedClips(
                    scanned: loadedClips,
                    current: self.clips,
                    baselineURLs: baselineURLs
                )
                for clip in merged {
                    self.clipIDCache[Self.normalizedClipURL(clip.videoURL)] = clip.id
                }
                if self.clips != merged {
                    self.clips = merged
                }
                self.migrateMetadataIfNeeded()
                // 仅对尚未缓存缩略图的片段低并发补齐，最多预取 ClipLoadingPolicy.thumbnailLimit 张
                for clip in merged.prefix(ClipLoadingPolicy.prefetchThumbnailCount(for: merged.count))
                where clip.thumbnail == nil {
                    self.updateThumbnail(for: clip.videoURL)
                }
                return merged.map(\.videoURL)
            }

            // 首屏发布后再在后台清理孤儿缩略图，不阻塞加载。
            Task.detached(priority: .background) { [weak self] in
                self?.pruneThumbnailCache(in: rootDir, liveVideoURLs: liveURLs)
            }
        }
    }
    
    // MARK: - 场次内重编号与旧数据迁移

    @MainActor
    private func renumberSession(_ session: String) {
        let result = Self.renumberedClips(clips, inSession: session)
        var updates: [(url: URL, entry: ClipMetadataEntry)] = []
        for (idx, clip) in result.clips.enumerated() where clip.sessionName == session {
            guard let number = result.numbers[clip.id] else { continue }
            guard clips[idx].clipNumber != number else { continue }
            var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry()
            entry.clipNumber = number
            updates.append((clip.videoURL, entry))
        }
        saveMetadataEntries(updates)
        if clips != result.clips {
            clips = result.clips
        }
    }

    @MainActor
    private func migrateMetadataIfNeeded() {
        let grouped = Dictionary(grouping: clips, by: \.sessionName)
        var updatedClips = clips
        var updates: [(url: URL, entry: ClipMetadataEntry)] = []
        for (_, sessionClips) in grouped {
            guard sessionClips.contains(where: { $0.clipNumber == nil }) else { continue }
            // 旧数据没有 taskQueue 顺序，用「该源视频最早片段创建时间」近似源视频顺序；
            // 批量分析按队列顺序逐条落盘，创建时间与源视频顺序一致。
            var seenSources = Set<String>()
            let sourceVideoOrder = sessionClips
                .sorted { $0.timestamp < $1.timestamp }
                .compactMap { $0.sourceVideoURL?.path }
                .filter { seenSources.insert($0).inserted }
            let numbers = ClipNumbering.numbers(
                for: sessionClips,
                sourceVideoOrder: sourceVideoOrder
            )
            for clip in sessionClips {
                guard let number = numbers[clip.id] else { continue }
                if let idx = updatedClips.firstIndex(where: { $0.id == clip.id }) {
                    updatedClips[idx] = updatedClips[idx].withClipNumber(number)
                }
                var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry()
                entry.clipNumber = number
                updates.append((clip.videoURL, entry))
            }
        }
        saveMetadataEntries(updates)
        if updatedClips != clips {
            clips = updatedClips
        }
    }

    private func extractSessionName(for videoURL: URL) -> String {
        let parent = videoURL.deletingLastPathComponent().standardizedFileURL
        let root = clipsDirectory.standardizedFileURL
        if parent.path == root.path {
            return LocalizationManager.shared.isChinese ? "默认场次" : "Default"
        }
        return parent.lastPathComponent
    }
    
    private func extractGoalsCount(from fileName: String) -> Int {
        let components = fileName.components(separatedBy: "_")
        if components.count >= 2, let goals = Int(components[1]) {
            return goals
        }
        return 1
    }
    
    private func extractTitle(from fileName: String) -> String {
        return fileName
    }

    // MARK: - 按进球人分组持久化与手动校准

    private var playerAvatarsDirectory: URL {
        clipsDirectory.appendingPathComponent(".player_avatars", isDirectory: true)
    }

    private var groupingStore: SessionGroupingStore {
        SessionGroupingStore(fileURL: clipsDirectory.appendingPathComponent(groupingFileName))
    }

    func groupingMeta(for session: String) -> SessionGroupingMeta {
        if let cached = groupingMetaCache[session] { return cached }
        let loaded = groupingStore.load()[session] ?? SessionGroupingMeta()
        groupingMetaCache[session] = loaded
        return loaded
    }

    func groupingMetas(for sessions: Set<String>) -> [String: SessionGroupingMeta] {
        let missing = sessions.filter { groupingMetaCache[$0] == nil }
        if !missing.isEmpty {
            let all = groupingStore.load()
            for session in missing {
                groupingMetaCache[session] = all[session] ?? SessionGroupingMeta()
            }
        }
        return Dictionary(uniqueKeysWithValues: sessions.map { ($0, groupingMeta(for: $0)) })
    }

    func saveGroupingMeta(_ meta: SessionGroupingMeta, for session: String) {
        groupingMetaCache[session] = meta
        var all = groupingStore.load()
        all[session] = meta
        groupingStore.save(all)
    }

    /// 记录场次的分析源视频与篮筐标记（用于后续「重新识别进球」沿用或重标）
    func recordSessionAnalysisSource(
        sessionName: String,
        sourceVideoPaths: [String],
        rimBox: CGRect?,
        isManualRim: Bool,
        rotate180: Bool
    ) {
        var meta = groupingMeta(for: sessionName)
        if !sourceVideoPaths.isEmpty {
            meta.sourceVideoPaths = sourceVideoPaths
        }
        if let rimBox {
            meta.savedRimBox = rimBox
        }
        meta.isManualRim = isManualRim
        meta.rotate180 = rotate180
        saveGroupingMeta(meta, for: sessionName)
    }

    /// 查询场次的分析源信息；若旧场次尚未写入场次元数据，则回退读取其片段里的源路径与篮筐坐标
    func sessionAnalysisSource(for sessionName: String) -> SessionAnalysisSource? {
        let meta = groupingMeta(for: sessionName)
        let sessionClips = clips.filter { $0.sessionName == sessionName }

        var paths = meta.sourceVideoPaths
        if paths.isEmpty {
            var seen = Set<String>()
            for clip in sessionClips {
                if let p = clip.sourceVideoURL?.path, seen.insert(p).inserted {
                    paths.append(p)
                }
            }
        }
        guard !paths.isEmpty else { return nil }

        let rimBox = meta.savedRimBox ?? sessionClips.compactMap(\.rimBox).first
        let rotate180 = meta.sourceVideoPaths.isEmpty
            ? (sessionClips.first?.rotate180 ?? false)
            : meta.rotate180

        return SessionAnalysisSource(
            sessionName: sessionName,
            sourceVideoURLs: paths.map { URL(fileURLWithPath: $0) },
            savedRimBox: rimBox,
            isManualRim: meta.isManualRim,
            rotate180: rotate180
        )
    }

    /// 方案 A：对已有场次重新运行进球识别前，清理旧的 clip_*.mp4、旧片段元数据与旧球员分组
    /// （保留源视频路径、手动篮筐标框等场次分析源记录）
    @MainActor
    func clearSessionClipsForReanalysis(sessionName: String) {
        let sessionDir = clipsDirectory.appendingPathComponent(sessionName)
        let fm = FileManager.default
        var removedURLs: [URL] = []

        if let files = try? fm.contentsOfDirectory(at: sessionDir, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension.lowercased() == "mp4" && file.lastPathComponent.hasPrefix("clip_") {
                try? fm.removeItem(at: file)
                removedURLs.append(file)
            }
        }

        // 同时清理内存 clips 与持久化元数据中属于该场次的旧切片
        let staleClips = clips.filter { $0.sessionName == sessionName }
        for clip in staleClips {
            if !removedURLs.contains(clip.videoURL) {
                try? fm.removeItem(at: clip.videoURL)
                removedURLs.append(clip.videoURL)
            }
        }
        clips.removeAll { $0.sessionName == sessionName }
        removeMetadataEntries(for: removedURLs)

        // 重置分组槽位与手动球员组，但保留源视频与手动篮筐记录
        var meta = groupingMeta(for: sessionName)
        meta.lastGroupedAt = nil
        meta.slots = [:]
        meta.nextSlot = 0
        meta.manualGroups = []
        saveGroupingMeta(meta, for: sessionName)
    }

    private func manualGroupAvatar(groupId: String, inSession session: String) -> String? {
        groupingMeta(for: session).manualGroups.first(where: { $0.groupId == groupId })?.avatarPath
    }

    /// 头像优先取显式路径；未显式给出时，手动组从分组元数据补齐，否则保留片段当前头像。
    private func resolvedAvatarPath(for clip: HighlightClip, groupId: String?, explicit: String?) -> String? {
        if let explicit { return explicit }
        if let groupId, let avatar = manualGroupAvatar(groupId: groupId, inSession: clip.sessionName) {
            return avatar
        }
        return clip.playerAvatarPath
    }

    private func targetAvatarPath(groupId: String, sessionName: String?) -> String? {
        let targetClips = clips.filter {
            (sessionName == nil || $0.sessionName == sessionName) && $0.playerGroupId == groupId
        }
        if let avatar = targetClips.compactMap(\.playerAvatarPath).first(where: { !$0.isEmpty }) {
            return avatar
        }
        var sessions = Set(targetClips.map(\.sessionName))
        if let sessionName { sessions.insert(sessionName) }
        if sessionName == nil { sessions.formUnion(groupingStore.load().keys) }
        for session in sessions {
            if let avatar = manualGroupAvatar(groupId: groupId, inSession: session) {
                return avatar
            }
        }
        return nil
    }

    private func targetDisplayName(groupId: String, sessionName: String?) -> String {
        if let name = clips.first(where: {
            (sessionName == nil || $0.sessionName == sessionName) && $0.playerGroupId == groupId
        })?.displayPlayerName {
            return name
        }
        var sessions = Set(clips.filter {
            sessionName == nil || $0.sessionName == sessionName
        }.map(\.sessionName))
        if let sessionName { sessions.insert(sessionName) }
        for session in sessions {
            if let group = groupingMeta(for: session).manualGroups.first(where: { $0.groupId == groupId }) {
                return group.displayName
            }
        }
        return groupId
    }

    /// 合并后清理来源手动组。组本身可零片段存在，这里只在确认是手动组时移除。
    private func removeManualGroups(_ groupIds: Set<String>, inSessions sessions: Set<String>) {
        guard !groupIds.isEmpty, !sessions.isEmpty else { return }
        var all = groupingStore.load()
        var changed = false
        for session in sessions {
            guard var meta = all[session] ?? groupingMetaCache[session] else { continue }
            var sessionChanged = false
            for gid in groupIds where meta.manualGroups.contains(where: { $0.groupId == gid }) {
                meta.removeManualGroup(gid)
                sessionChanged = true
            }
            if sessionChanged {
                all[session] = meta
                groupingMetaCache[session] = meta
                changed = true
            }
        }
        if changed { groupingStore.save(all) }
    }

    @MainActor
    func applyPlayerGroupingResults(_ items: [ShooterGroupingItemResult], replaceManual: Bool = false) {
        try? FileManager.default.createDirectory(at: playerAvatarsDirectory, withIntermediateDirectories: true)
        let byClipId = Dictionary(uniqueKeysWithValues: items.map { ($0.clipId, $0) })
        let clipByPath = Dictionary(uniqueKeysWithValues: clips.map { ($0.videoURL.path, $0) })
        let sessions = Set(items.compactMap { clipByPath[$0.clipId]?.sessionName })

        var updated = clips
        var changed = false
        var updates: [(url: URL, entry: ClipMetadataEntry)] = []
        for idx in updated.indices {
            let clip = updated[idx]
            guard sessions.contains(clip.sessionName) else { continue }
            guard PlayerGroupingPolicy.shouldApply(
                source: clip.playerAssignmentSource,
                replaceManual: replaceManual
            ) else { continue }

            let res = byClipId[clip.videoURL.path]

            // 每次识别彻底抛弃旧头像与旧分组名，避免旧数据残留或撞名
            var avatarPath: String?
            if let jpeg = res?.avatarJPEGData {
                let safeName = clip.videoURL.deletingPathExtension().lastPathComponent + "_" + clip.id.uuidString.prefix(8) + ".jpg"
                let dst = playerAvatarsDirectory.appendingPathComponent(safeName)
                if (try? jpeg.write(to: dst, options: .atomic)) != nil {
                    avatarPath = dst.path
                }
            }

            let newGroupId = res?.groupId
            let newGroupName = newGroupId
            let newNeedsReview = res?.needsReview ?? true

            updated[idx] = clip.withPlayerInfo(
                groupId: newGroupId,
                groupName: newGroupName,
                needsReview: newNeedsReview,
                avatarPath: avatarPath,
                source: .auto
            )

            var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry(
                sourceVideoPath: clip.sourceVideoURL?.path,
                goalTimestamp: clip.goalTimestamp,
                leadTime: clip.leadTime,
                trailTime: clip.trailTime,
                rimBox: clip.rimBox,
                rotate180: clip.rotate180
            )
            entry.playerGroupId = newGroupId
            entry.playerGroupName = newGroupName
            entry.playerNeedsReview = newNeedsReview
            entry.playerAvatarPath = avatarPath
            entry.playerAssignmentSource = .auto
            updates.append((clip.videoURL, entry))
            changed = true
        }
        saveMetadataEntries(updates)
        if changed {
            clips = updated
        }

        // 彻底重置旧分组槽位，按本轮新分组重新顺序分配 0...9 槽位
        for session in sessions {
            var meta = groupingMeta(for: session)
            let sessionGroupIds = Set(
                clips.filter {
                    $0.sessionName == session &&
                    $0.playerAssignmentSource == .auto
                }.compactMap(\.playerGroupId)
            )
            if replaceManual {
                meta.slots = [:]
                meta.nextSlot = 0
                meta.manualGroups = []
            } else {
                let preserved = Set(
                    clips.filter {
                        $0.sessionName == session &&
                        !PlayerGroupingPolicy.shouldApply(
                            source: $0.playerAssignmentSource,
                            replaceManual: false
                        )
                    }.compactMap(\.playerGroupId)
                )
                let kept = preserved.union(meta.manualGroups.map(\.groupId))
                meta.pruneSlots(keeping: kept)
                meta.nextSlot = max(0, (meta.slots.values.max() ?? -1) + 1)
            }

            for gid in sessionGroupIds.sorted() {
                if meta.slots[gid] == nil {
                    _ = meta.allocateSlot(for: gid)
                }
            }
            meta.lastGroupedAt = Date()
            saveGroupingMeta(meta, for: session)
        }
    }

    @MainActor
    func assignPlayerGroup(
        for clip: HighlightClip,
        groupId: String?,
        groupName: String?,
        avatarPath: String? = nil,
        source: PlayerAssignmentSource = .manual
    ) {
        assignPlayerGroup(
            for: [clip],
            groupId: groupId,
            groupName: groupName,
            avatarPath: avatarPath,
            source: source
        )
    }

    @MainActor
    func confirmPlayerGroup(for clip: HighlightClip) {
        assignPlayerGroup(for: clip, groupId: clip.playerGroupId, groupName: clip.displayPlayerName)
    }

    @MainActor
    func assignPlayerGroup(
        for targetClips: [HighlightClip],
        groupId: String?,
        groupName: String?,
        avatarPath: String? = nil,
        source: PlayerAssignmentSource = .manual
    ) {
        guard !targetClips.isEmpty else { return }
        // 清除归属一律视为自动状态，避免下次重新识别被人工标记挡住
        let effectiveSource: PlayerAssignmentSource = groupId == nil ? .auto : source
        let resolvedGroupName = groupId == nil ? nil : (groupName ?? groupId)
        let targetURLs = Set(targetClips.map(\.videoURL))
        var updated = clips
        var changed = false
        var updates: [(url: URL, entry: ClipMetadataEntry)] = []
        for idx in updated.indices {
            let current = updated[idx]
            guard targetURLs.contains(current.videoURL) else { continue }
            let resolvedAvatar = resolvedAvatarPath(for: current, groupId: groupId, explicit: avatarPath)
            updated[idx] = current.withPlayerInfo(
                groupId: groupId,
                groupName: resolvedGroupName,
                needsReview: false,
                avatarPath: resolvedAvatar,
                source: effectiveSource
            )
            var entry = getMetadataEntry(for: current.videoURL) ?? ClipMetadataEntry(
                sourceVideoPath: current.sourceVideoURL?.path,
                goalTimestamp: current.goalTimestamp,
                leadTime: current.leadTime,
                trailTime: current.trailTime,
                rimBox: current.rimBox,
                rotate180: current.rotate180
            )
            entry.playerGroupId = groupId
            entry.playerGroupName = resolvedGroupName
            entry.playerNeedsReview = false
            entry.playerAvatarPath = resolvedAvatar
            entry.playerAssignmentSource = effectiveSource
            updates.append((current.videoURL, entry))
            changed = true
        }
        saveMetadataEntries(updates)
        if changed { clips = updated }
    }

    /// 为指定片段批量切换某个全局标签（全部已打则统一移除，否则统一添加）
    @MainActor
    func toggleTag(_ rawTag: String, for targetClips: [HighlightClip]) {
        let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty, !targetClips.isEmpty else { return }
        let targetURLs = Set(targetClips.map(\.videoURL))
        let matched = clips.filter { targetURLs.contains($0.videoURL) }
        guard !matched.isEmpty else { return }
        let shouldRemove = matched.allSatisfy { $0.tags.contains(tag) }
        applyTagMutation(for: targetURLs) { currentTags in
            var next = currentTags
            if shouldRemove {
                next.removeAll { $0 == tag }
            } else if !next.contains(tag) {
                next.append(tag)
            }
            return next
        }
    }

    /// 为指定片段批量添加某个全局标签
    @MainActor
    func addTag(_ rawTag: String, for targetClips: [HighlightClip]) {
        let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty, !targetClips.isEmpty else { return }
        let targetURLs = Set(targetClips.map(\.videoURL))
        applyTagMutation(for: targetURLs) { currentTags in
            var next = currentTags
            if !next.contains(tag) { next.append(tag) }
            return next
        }
    }

    @MainActor
    private func applyTagMutation(for targetURLs: Set<URL>, transform: ([String]) -> [String]) {
        var updated = clips
        var changed = false
        var updates: [(url: URL, entry: ClipMetadataEntry)] = []
        for idx in updated.indices {
            let current = updated[idx]
            guard targetURLs.contains(current.videoURL) else { continue }
            let nextTags = transform(current.tags)
            guard nextTags != current.tags else { continue }
            updated[idx] = current.withTags(nextTags)
            var entry = getMetadataEntry(for: current.videoURL) ?? ClipMetadataEntry(
                sourceVideoPath: current.sourceVideoURL?.path,
                goalTimestamp: current.goalTimestamp,
                leadTime: current.leadTime,
                trailTime: current.trailTime,
                rimBox: current.rimBox,
                rotate180: current.rotate180
            )
            entry.tags = nextTags
            updates.append((current.videoURL, entry))
            changed = true
        }
        if !updates.isEmpty {
            saveMetadataEntries(updates)
        }
        if changed {
            clips = updated
        }
    }

    /// 重新识别前清空指定场次的人工指派（手动球员组本身保留）
    @MainActor
    func clearManualAssignments(inSession session: String) {
        let targets = clips.filter {
            $0.sessionName == session && $0.playerAssignmentSource == .manual
        }
        guard !targets.isEmpty else { return }
        assignPlayerGroup(
            for: targets,
            groupId: nil,
            groupName: nil,
            avatarPath: nil,
            source: .auto
        )
    }

    @MainActor
    func mergeMultiplePlayerGroups(inSession sessionName: String?, groupIds: [String], into targetGroupId: String) {
        let sources = Set(groupIds).subtracting([targetGroupId])
        guard !sources.isEmpty else { return }
        let targetName = targetDisplayName(groupId: targetGroupId, sessionName: sessionName)
        let targetAvatar = targetAvatarPath(groupId: targetGroupId, sessionName: sessionName)

        var updated = clips
        var changed = false
        var updates: [(url: URL, entry: ClipMetadataEntry)] = []
        var mergedSessions = Set<String>()
        for idx in updated.indices {
            let clip = updated[idx]
            if let sess = sessionName, clip.sessionName != sess { continue }
            guard let gid = clip.playerGroupId, sources.contains(gid) else { continue }
            mergedSessions.insert(clip.sessionName)
            updated[idx] = clip.withPlayerInfo(
                groupId: targetGroupId,
                groupName: targetName,
                needsReview: false,
                avatarPath: targetAvatar ?? clip.playerAvatarPath,
                source: .manual
            )
            var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry()
            entry.playerGroupId = targetGroupId
            entry.playerGroupName = targetName
            entry.playerNeedsReview = false
            entry.playerAvatarPath = targetAvatar ?? clip.playerAvatarPath
            entry.playerAssignmentSource = .manual
            updates.append((clip.videoURL, entry))
            changed = true
        }
        // 合并是人工决定：目标组内原有片段也一并标记为人工指派并清除待确认
        for idx in updated.indices {
            let clip = updated[idx]
            if let sess = sessionName, clip.sessionName != sess { continue }
            guard clip.playerGroupId == targetGroupId else { continue }
            guard clip.playerAssignmentSource != .manual || clip.playerNeedsReview else { continue }
            let avatar = targetAvatar ?? clip.playerAvatarPath
            updated[idx] = clip.withPlayerInfo(
                groupId: targetGroupId,
                groupName: targetName,
                needsReview: false,
                avatarPath: avatar,
                source: .manual
            )
            var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry()
            entry.playerGroupId = targetGroupId
            entry.playerGroupName = targetName
            entry.playerNeedsReview = false
            entry.playerAvatarPath = avatar
            entry.playerAssignmentSource = .manual
            updates.append((clip.videoURL, entry))
            changed = true
        }
        saveMetadataEntries(updates)
        if changed { clips = updated }
        removeManualGroups(sources, inSessions: mergedSessions)
    }

    @MainActor
    func renamePlayerGroup(inSession sessionName: String?, groupId: String, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = clips
        var changed = false
        var updates: [(url: URL, entry: ClipMetadataEntry)] = []
        for idx in updated.indices {
            let clip = updated[idx]
            if let sess = sessionName, clip.sessionName != sess { continue }
            guard clip.playerGroupId == groupId else { continue }
            updated[idx] = clip.withPlayerInfo(
                groupId: groupId,
                groupName: trimmed,
                needsReview: clip.playerNeedsReview,
                avatarPath: clip.playerAvatarPath,
                source: .manual
            )
            var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry()
            entry.playerGroupId = groupId
            entry.playerGroupName = trimmed
            entry.playerNeedsReview = clip.playerNeedsReview
            entry.playerAvatarPath = clip.playerAvatarPath
            entry.playerAssignmentSource = .manual
            updates.append((clip.videoURL, entry))
            changed = true
        }
        saveMetadataEntries(updates)
        if changed { clips = updated }

        // 手动球员组即使零片段也要同步展示名，避免 updateManualPlayer 从旧 meta 回填旧名
        let resolvedSessions: [String]
        if let sessionName {
            resolvedSessions = [sessionName]
        } else if let first = clips.first(where: { $0.playerGroupId == groupId })?.sessionName {
            resolvedSessions = [first]
        } else {
            resolvedSessions = []
        }
        for session in resolvedSessions {
            var meta = groupingMeta(for: session)
            guard let groupIndex = meta.manualGroups.firstIndex(where: { $0.groupId == groupId }) else { continue }
            guard meta.manualGroups[groupIndex].displayName != trimmed else { continue }
            meta.manualGroups[groupIndex].displayName = trimmed
            saveGroupingMeta(meta, for: session)
        }
    }

    @MainActor
    func mergePlayerGroup(inSession sessionName: String?, from sourceGroupId: String, into targetGroupId: String) {
        mergeMultiplePlayerGroups(
            inSession: sessionName,
            groupIds: [sourceGroupId],
            into: targetGroupId
        )
    }

    /// 删除指定球员分组：不删除视频文件，将该组内所有视频移入「待确认」且清除球员归属
    @MainActor
    func deletePlayerGroup(inSession sessionName: String?, groupId: String) {
        var updated = clips
        var changed = false
        var updates: [(url: URL, entry: ClipMetadataEntry)] = []
        var affectedSessions = Set<String>()
        for idx in updated.indices {
            let clip = updated[idx]
            if let sess = sessionName, clip.sessionName != sess { continue }
            guard clip.playerGroupId == groupId else { continue }
            affectedSessions.insert(clip.sessionName)
            // 删除分组后允许下次识别重新分配，因此写回自动来源
            updated[idx] = clip.withPlayerInfo(
                groupId: nil,
                groupName: nil,
                needsReview: true,
                avatarPath: clip.playerAvatarPath,
                source: .auto
            )
            var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry(
                sourceVideoPath: clip.sourceVideoURL?.path,
                goalTimestamp: clip.goalTimestamp,
                leadTime: clip.leadTime,
                trailTime: clip.trailTime,
                rimBox: clip.rimBox,
                rotate180: clip.rotate180
            )
            entry.playerGroupId = nil
            entry.playerGroupName = nil
            entry.playerNeedsReview = true
            entry.playerAvatarPath = clip.playerAvatarPath
            entry.playerAssignmentSource = .auto
            updates.append((clip.videoURL, entry))
            changed = true
        }
        saveMetadataEntries(updates)
        if changed { clips = updated }
        if let sessionName { affectedSessions.insert(sessionName) }
        removeManualGroups([groupId], inSessions: affectedSessions)
    }

    // MARK: - 场次元数据、手动球员与场次重命名

    @MainActor
    func renameSession(from oldName: String, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != oldName else { return }
        // 不允许改成已有场次名，否则两场会被合并；元数据里已有同名场次（可能暂时零片段）也不覆盖
        guard !clips.contains(where: { $0.sessionName == trimmed }) else { return }
        guard !groupingStore.load().keys.contains(trimmed) else { return }
        var updates: [(url: URL, entry: ClipMetadataEntry)] = []
        for idx in clips.indices where clips[idx].sessionName == oldName {
            let clip = clips[idx]
            clips[idx] = clip.withSessionName(trimmed)
            var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry(
                sourceVideoPath: clip.sourceVideoURL?.path,
                goalTimestamp: clip.goalTimestamp,
                leadTime: clip.leadTime,
                trailTime: clip.trailTime,
                rimBox: clip.rimBox,
                rotate180: clip.rotate180
            )
            entry.sessionNameOverride = trimmed
            updates.append((clip.videoURL, entry))
        }
        saveMetadataEntries(updates)

        var allMeta = groupingStore.load()
        if let meta = allMeta.removeValue(forKey: oldName) {
            allMeta[trimmed] = meta
            groupingStore.save(allMeta)
        }
        groupingMetaCache.removeValue(forKey: oldName)
        groupingMetaCache[trimmed] = allMeta[trimmed] ?? SessionGroupingMeta()
    }

    @MainActor
    func createManualPlayer(
        inSession session: String,
        name: String,
        avatarSourceURL: URL?,
        assignClip: HighlightClip?
    ) -> ManualPlayerGroup? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var meta = groupingMeta(for: session)
        let groupId = "manual-\(UUID().uuidString)"
        var avatarPath: String?
        if let source = avatarSourceURL {
            try? FileManager.default.createDirectory(at: playerAvatarsDirectory, withIntermediateDirectories: true)
            let dst = playerAvatarsDirectory.appendingPathComponent("\(groupId).jpg")
            if (try? FileManager.default.copyItem(at: source, to: dst)) != nil {
                avatarPath = dst.path
            }
        }
        let slot = meta.allocateSlot(for: groupId)
        let group = ManualPlayerGroup(
            groupId: groupId,
            displayName: trimmed,
            avatarPath: avatarPath,
            slot: slot
        )
        meta.manualGroups.append(group)
        saveGroupingMeta(meta, for: session)
        if let clip = assignClip {
            assignPlayerGroup(
                for: clip,
                groupId: groupId,
                groupName: trimmed,
                avatarPath: avatarPath,
                source: .manual
            )
        }
        return group
    }

    @MainActor
    func updateManualPlayer(
        inSession session: String,
        groupId: String,
        name: String? = nil,
        avatarSourceURL: URL? = nil
    ) {
        var meta = groupingMeta(for: session)
        guard let groupIndex = meta.manualGroups.firstIndex(where: { $0.groupId == groupId }) else { return }

        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let newName = (trimmed?.isEmpty == false) ? trimmed : nil
        var newAvatarPath: String?
        if let source = avatarSourceURL {
            try? FileManager.default.createDirectory(at: playerAvatarsDirectory, withIntermediateDirectories: true)
            let dst = playerAvatarsDirectory.appendingPathComponent("\(groupId).jpg")
            // 先复制到临时文件，安装成功后才替换旧头像，失败时保留原路径
            let staged = playerAvatarsDirectory.appendingPathComponent("\(groupId)-\(UUID().uuidString).tmp.jpg")
            if (try? FileManager.default.copyItem(at: source, to: staged)) != nil {
                var installed = false
                if FileManager.default.fileExists(atPath: dst.path) {
                    installed = (try? FileManager.default.replaceItemAt(dst, withItemAt: staged)) != nil
                } else {
                    installed = (try? FileManager.default.moveItem(at: staged, to: dst)) != nil
                }
                if installed && FileManager.default.fileExists(atPath: dst.path) {
                    newAvatarPath = dst.path
                } else {
                    try? FileManager.default.removeItem(at: staged)
                }
            }
        }
        guard newName != nil || newAvatarPath != nil else { return }

        if let newName { meta.manualGroups[groupIndex].displayName = newName }
        if let newAvatarPath { meta.manualGroups[groupIndex].avatarPath = newAvatarPath }
        let effectiveName = meta.manualGroups[groupIndex].displayName
        let effectiveAvatar = meta.manualGroups[groupIndex].avatarPath

        var updated = clips
        var updates: [(url: URL, entry: ClipMetadataEntry)] = []
        for idx in updated.indices where updated[idx].sessionName == session && updated[idx].playerGroupId == groupId {
            let clip = updated[idx]
            updated[idx] = clip.withPlayerInfo(
                groupId: groupId,
                groupName: effectiveName,
                needsReview: clip.playerNeedsReview,
                avatarPath: effectiveAvatar,
                source: .manual
            )
            var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry(
                sourceVideoPath: clip.sourceVideoURL?.path,
                goalTimestamp: clip.goalTimestamp,
                leadTime: clip.leadTime,
                trailTime: clip.trailTime,
                rimBox: clip.rimBox,
                rotate180: clip.rotate180
            )
            entry.playerGroupId = groupId
            entry.playerGroupName = effectiveName
            entry.playerAvatarPath = effectiveAvatar
            entry.playerAssignmentSource = .manual
            updates.append((clip.videoURL, entry))
        }
        saveGroupingMeta(meta, for: session)
        saveMetadataEntries(updates)
        if !updates.isEmpty { clips = updated }
    }

    @MainActor
    func deleteEmptyManualPlayer(inSession session: String, groupId: String) {
        guard !clips.contains(where: { $0.playerGroupId == groupId }) else { return }
        var meta = groupingMeta(for: session)
        meta.removeManualGroup(groupId)
        saveGroupingMeta(meta, for: session)
    }

    /// 撤销分配后回收「自动组」残留的槽位：组已无片段且不是手动组时释放槽位。
    /// 手动组即使零片段也保留，不能在此清理。
    @MainActor
    func pruneEmptyAutoSlots(inSession session: String) {
        var meta = groupingMeta(for: session)
        let manualIds = Set(meta.manualGroups.map(\.groupId))
        let usedGroupIds = Set(
            clips.lazy
                .filter { $0.sessionName == session }
                .compactMap(\.playerGroupId)
        )
        let staleGroupIds = meta.slots.keys.filter {
            !manualIds.contains($0) && !usedGroupIds.contains($0)
        }
        guard !staleGroupIds.isEmpty else { return }
        for groupId in staleGroupIds {
            meta.releaseSlot(for: groupId)
        }
        saveGroupingMeta(meta, for: session)
    }

    @MainActor
    func restoreManualPlayer(inSession session: String, group: ManualPlayerGroup) {
        var meta = groupingMeta(for: session)
        var restored = group
        restored.slot = nil
        if let existing = meta.slots[group.groupId] {
            restored.slot = existing
        } else if let requested = group.slot {
            if (0...9).contains(requested), !meta.slots.values.contains(requested) {
                meta.slots[group.groupId] = requested
                meta.nextSlot = max(meta.nextSlot, requested + 1)
                restored.slot = requested
            } else if (0...9).contains(requested) {
                // 请求的槽位已被占用时改分配最低空闲槽位
                if let allocated = meta.allocateSlot(for: group.groupId) {
                    restored.slot = allocated
                }
            }
        }
        if !meta.manualGroups.contains(where: { $0.groupId == group.groupId }) {
            meta.manualGroups.append(restored)
        } else if let index = meta.manualGroups.firstIndex(where: { $0.groupId == group.groupId }) {
            meta.manualGroups[index].slot = restored.slot
        }
        saveGroupingMeta(meta, for: session)
    }
    
    // MARK: - 审核台选择状态与撤销还原

    /// 修改片段的保留/待确认/已排除状态。立即写盘，保证内存与磁盘一致，
    /// 避免撤销时读到的元数据落后于 UI。
    @MainActor
    func setSelectionStatus(
        _ status: ClipSelectionStatus,
        for clip: HighlightClip,
        before: ClipSelectionStatus?
    ) {
        guard let idx = clips.firstIndex(where: { $0.id == clip.id }) else { return }
        clips[idx] = clips[idx].withSelectionStatus(status, before: before)
        var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry()
        entry.selectionStatus = status
        entry.selectionStatusBeforeExclusion = before
        saveMetadataEntry(entry, for: clip.videoURL)
    }

    /// 撤销球员分配：把整条归属快照（含来源、待确认、槽位）原样写回并立即持久化。
    @MainActor
    func restoreAssignment(_ snapshot: AssignmentSnapshot, inSession session: String) {
        guard let idx = clips.firstIndex(where: { $0.id == snapshot.clipId }) else { return }
        let clip = clips[idx]
        clips[idx] = clip.withPlayerInfo(
            groupId: snapshot.groupId,
            groupName: snapshot.groupName,
            needsReview: snapshot.needsReview,
            avatarPath: snapshot.avatarPath,
            source: snapshot.source
        )
        var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry()
        entry.playerGroupId = snapshot.groupId
        entry.playerGroupName = snapshot.groupName
        entry.playerNeedsReview = snapshot.needsReview
        entry.playerAvatarPath = snapshot.avatarPath
        entry.playerAssignmentSource = snapshot.source
        saveMetadataEntry(entry, for: clip.videoURL)

        var meta = groupingMeta(for: session)
        if let groupId = snapshot.groupId, let slot = snapshot.slot {
            meta.slots[groupId] = slot
            meta.nextSlot = max(meta.nextSlot, slot + 1)
            saveGroupingMeta(meta, for: session)
        }
    }

    /// 撤销合并：一次性恢复槽位与来源手动组，再批量写回片段归属。
    @MainActor
    func restoreMerge(
        snapshot: [AssignmentSnapshot],
        removedManualGroups: [ManualPlayerGroup],
        previousSlots: [String: Int],
        inSession session: String
    ) {
        var meta = groupingMeta(for: session)
        meta.slots = previousSlots
        meta.nextSlot = max(meta.nextSlot, (previousSlots.values.max() ?? -1) + 1)
        for group in removedManualGroups
        where !meta.manualGroups.contains(where: { $0.groupId == group.groupId }) {
            meta.manualGroups.append(group)
        }
        saveGroupingMeta(meta, for: session)

        guard !snapshot.isEmpty else { return }
        var updated = clips
        var updates: [(url: URL, entry: ClipMetadataEntry)] = []
        for item in snapshot {
            guard let idx = updated.firstIndex(where: { $0.id == item.clipId }) else { continue }
            let clip = updated[idx]
            updated[idx] = clip.withPlayerInfo(
                groupId: item.groupId,
                groupName: item.groupName,
                needsReview: item.needsReview,
                avatarPath: item.avatarPath,
                source: item.source
            )
            var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry()
            entry.playerGroupId = item.groupId
            entry.playerGroupName = item.groupName
            entry.playerNeedsReview = item.needsReview
            entry.playerAvatarPath = item.avatarPath
            entry.playerAssignmentSource = item.source
            updates.append((clip.videoURL, entry))
        }
        saveMetadataEntries(updates)
        if !updates.isEmpty { clips = updated }
    }

    /// 撤销「新建球员」：只删手动组，不把组内片段标成待确认；
    /// 创建时若分配过片段，由调用方用快照再还原整条归属。
    @MainActor
    func removeManualPlayerGroup(inSession session: String, groupId: String) {
        let targets = clips.filter { $0.playerGroupId == groupId }
        if !targets.isEmpty {
            assignPlayerGroup(
                for: targets,
                groupId: nil,
                groupName: nil,
                avatarPath: nil,
                source: .auto
            )
        }
        var meta = groupingMeta(for: session)
        meta.removeManualGroup(groupId)
        saveGroupingMeta(meta, for: session)
        // 撤销新建时顺手删掉创建时复制的头像，避免留下孤儿文件
        try? FileManager.default.removeItem(
            at: playerAvatarsDirectory.appendingPathComponent("\(groupId).jpg")
        )
    }

    // MARK: - 导出功能

    /// 导出进度快照：包含当前文件序号、总数、文件名、整体进度（0...1）、已用时间、预计剩余时间与已写入字节数。
    struct ExportProgress: Equatable {
        let currentFileIndex: Int
        let totalFiles: Int
        let currentFileName: String
        let fraction: Double
        var elapsedSeconds: TimeInterval = 0
        var estimatedRemainingSeconds: TimeInterval? = nil
        var bytesWritten: Int64 = 0
    }

    /// 导出结果：保留原始跳过编号，测试与调用方不再依赖本地化摘要文本。
    struct ExportResult: Equatable {
        let produced: Int
        /// nil 表示该片段没有编号。
        let skippedNumbers: [Int?]
        let summary: String
    }

    /// 按导出计划生成文件；不覆盖已有同名文件，缺失源视频的片段会跳过并在摘要里列出编号。
    func export(
        plan: ExportPlan,
        to directory: URL,
        onDetail: ((ExportProgress) -> Void)? = nil,
        onProgress: @escaping (Double) -> Void
    ) async throws -> ExportResult {
        let fileManager = FileManager.default
        let sessionDir = directory.appendingPathComponent(plan.sessionName, isDirectory: true)
        try fileManager.createDirectory(at: sessionDir, withIntermediateDirectories: true)
        let totalFiles = max(1, plan.files.count)
        let startTime = Date()
        var completedBytes: Int64 = 0
        var produced = 0
        var skippedNumbers: [Int?] = []

        func report(index: Int, fileName: String, fraction: Double, currentTempBytes: Int64) {
            let clamped = min(max(fraction, 0), 1)
            let elapsed = max(0, Date().timeIntervalSince(startTime))
            let eta: TimeInterval? = (clamped >= 0.02 && elapsed >= 0.5)
                ? max(0, elapsed * (1.0 - clamped) / clamped)
                : nil
            onDetail?(ExportProgress(
                currentFileIndex: index,
                totalFiles: totalFiles,
                currentFileName: fileName,
                fraction: clamped,
                elapsedSeconds: elapsed,
                estimatedRemainingSeconds: eta,
                bytesWritten: completedBytes + max(0, currentTempBytes)
            ))
            onProgress(clamped)
        }

        for (index, file) in plan.files.enumerated() {
            try Task.checkCancellation()
            let baseFraction = Double(index) / Double(totalFiles)
            report(index: index, fileName: file.name, fraction: baseFraction, currentTempBytes: 0)

            defer {
                if !Task.isCancelled {
                    let doneFraction = Double(index + 1) / Double(totalFiles)
                    report(index: index, fileName: file.name, fraction: doneFraction, currentTempBytes: 0)
                }
            }
            // 防御性过滤：计划里若混入待确认/已排除片段，既不导出也不计跳过。
            let keepClips = file.clips.filter { $0.selectionStatus == .keep }
            guard !keepClips.isEmpty else { continue }
            let playable = keepClips.filter { fileManager.fileExists(atPath: $0.videoURL.path) }
            skippedNumbers.append(contentsOf: keepClips.filter { !playable.contains($0) }.map(\.clipNumber))
            guard !playable.isEmpty else { continue }

            let finalURL = uniqueOutputURL(
                for: file.name,
                in: sessionDir,
                fileManager: fileManager
            )
            // 先写临时文件，成功后再改名，失败不会留下半截成品。
            let tempURL = sessionDir.appendingPathComponent(".tmp-\(UUID().uuidString).mp4")
            do {
                if playable.count == 1 {
                    let sourceURL = playable[0].videoURL
                    try await Task.detached(priority: .userInitiated) {
                        try FileManager.default.copyItem(at: sourceURL, to: tempURL)
                    }.value
                } else {
                    _ = try await mergeClips(
                        playable,
                        aspectMode: .original,
                        outputURL: tempURL,
                        onProgress: { fileProgress in
                            let clamped = min(max(fileProgress, 0), 1)
                            let overall = (Double(index) + clamped) / Double(totalFiles)
                            let tempBytes = Self.currentOutputBytes(at: tempURL)
                            report(index: index, fileName: file.name, fraction: overall, currentTempBytes: tempBytes)
                        }
                    )
                }
                try Task.checkCancellation()
                try fileManager.moveItem(at: tempURL, to: finalURL)
                if let size = (try? fileManager.attributesOfItem(atPath: finalURL.path))?[.size] as? Int64 {
                    completedBytes += size
                }
            } catch {
                Self.removeTempOutput(at: tempURL)
                throw error
            }
            produced += 1
        }
        let skippedText = skippedNumbers.isEmpty
            ? ""
            : "library_export_skipped".localized(
                skippedNumbers
                    .map { $0.map { String(format: "#%02d", $0) } ?? "library_export_unnumbered".localized }
                    .joined(separator: " ")
            )
        let summary = "library_export_summary".localized(produced) + skippedText
        return ExportResult(produced: produced, skippedNumbers: skippedNumbers, summary: summary)
    }

    /// 目标目录已有同名文件（或本次已写过）时，依次改用 `_2`、`_3`。
    private func uniqueOutputURL(
        for name: String,
        in directory: URL,
        fileManager: FileManager
    ) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = name
        var index = 2
        while fileManager.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(base)_\(index)" : "\(base)_\(index).\(ext)"
            index += 1
        }
        return directory.appendingPathComponent(candidate)
    }

    func exportAllClips(to destinationURL: URL) async throws {
        try await withCheckedThrowingContinuation { continuation in
            Task.detached {
                do {
                    if !FileManager.default.fileExists(atPath: destinationURL.path) {
                        try FileManager.default.createDirectory(at: destinationURL, withIntermediateDirectories: true)
                    }
                    let keepClips = self.clips.filter { $0.selectionStatus == .keep }
                    for (index, clip) in keepClips.enumerated() {
                        let destinationFileURL = destinationURL.appendingPathComponent(
                            "highlight_\(index + 1)_\(clip.title.replacingOccurrences(of: "/", with: "_")).mp4"
                        )
                        try? FileManager.default.removeItem(at: destinationFileURL)
                        try FileManager.default.copyItem(at: clip.videoURL, to: destinationFileURL)
                    }
                    await MainActor.run { continuation.resume() }
                } catch {
                    await MainActor.run { continuation.resume(throwing: error) }
                }
            }
        }
    }
}
