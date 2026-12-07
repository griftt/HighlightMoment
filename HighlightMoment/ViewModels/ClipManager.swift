//
//  ClipManager.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

import Foundation
import AVFoundation
import VideoAnalysisSDK
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - 平台兼容性处理
#if os(macOS)
typealias PlatformImage = NSImage
#else
typealias PlatformImage = UIImage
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
        playerAvatarPath: String? = nil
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
        return lhs.videoURL == rhs.videoURL &&
               lhs.title == rhs.title &&
               lhs.goalsCount == rhs.goalsCount &&
               lhs.duration == rhs.duration &&
               lhs.timestamp == rhs.timestamp &&
               lhs.sessionName == rhs.sessionName &&
               lhs.sourceVideoURL == rhs.sourceVideoURL &&
               lhs.goalTimestamp == rhs.goalTimestamp &&
               lhs.leadTime == rhs.leadTime &&
               lhs.trailTime == rhs.trailTime &&
               lhs.rimBox == rhs.rimBox &&
               lhs.rotate180 == rhs.rotate180 &&
               lhs.playerGroupId == rhs.playerGroupId &&
               lhs.playerGroupName == rhs.playerGroupName &&
               lhs.playerNeedsReview == rhs.playerNeedsReview &&
               lhs.playerAvatarPath == rhs.playerAvatarPath &&
               (lhs.thumbnail === rhs.thumbnail)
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
        playerAvatarPath: String? = nil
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
            playerAvatarPath: playerAvatarPath
        )
    }

    func withPlayerInfo(
        groupId: String?,
        groupName: String?,
        needsReview: Bool,
        avatarPath: String?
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
            playerAvatarPath: avatarPath
        )
    }
}

class ClipManager: ObservableObject {
    static let shared = ClipManager()
    
    @Published var clips: [HighlightClip] = []
    
    // 内存缓存：避免切 tab 时重复解码缩略图和时长导致全 App 卡顿
    private var thumbnailCache: [URL: PlatformImage] = [:]
    private var durationCache: [URL: TimeInterval] = [:]
    private var clipIDCache: [URL: UUID] = [:]
    private var inFlightThumbnails: Set<URL> = []
    private var pendingThumbUpdates: [URL: PlatformImage] = [:]
    private var pendingFlushWorkItem: DispatchWorkItem?
    private let thumbnailQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.highlightmoment.thumbnail"
        q.qualityOfService = .utility
        q.maxConcurrentOperationCount = 2
        return q
    }()
    private var isReloading = false
    private let metadataLock = NSLock()
    private var metadataStore: [String: ClipMetadataEntry] = [:]
    private let metadataFileName = ".clip_metadata.json"
    
    private let defaultDocumentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
    private let clipsDirectoryName = "HighlightClips"
    
    var defaultClipsDirectory: URL {
        defaultDocumentsPath.appendingPathComponent(clipsDirectoryName)
    }
    
    var clipsDirectory: URL {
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
        createClipsDirectoryIfNeeded()
        loadMetadataFromDisk()
        reloadClips()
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

        DispatchQueue.global(qos: .utility).async {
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

        DispatchQueue.global(qos: .utility).async {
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

    func addClip(
        videoURL: URL,
        title: String = "",
        goalsCount: Int = 1,
        sourceVideoURL: URL? = nil,
        goalTimestamp: TimeInterval? = nil,
        leadTime: TimeInterval? = nil,
        trailTime: TimeInterval? = nil,
        rimBox: CGRect? = nil,
        rotate180: Bool = false
    ) {
        if sourceVideoURL != nil || goalTimestamp != nil || rimBox != nil {
            let entry = ClipMetadataEntry(
                sourceVideoPath: sourceVideoURL?.path,
                goalTimestamp: goalTimestamp,
                leadTime: leadTime,
                trailTime: trailTime,
                rimBox: rimBox,
                rotate180: rotate180
            )
            saveMetadataEntry(entry, for: videoURL)
        }

        Task { @MainActor in
            let duration = await getVideoDuration(from: videoURL)
            self.durationCache[videoURL] = duration
            let fileName = videoURL.deletingPathExtension().lastPathComponent
            let sessionName = extractSessionName(for: videoURL)
            let newClip = HighlightClip(
                title: title.isEmpty ? extractTitle(from: fileName) : title,
                videoURL: videoURL,
                thumbnail: self.thumbnailCache[videoURL],
                duration: duration,
                timestamp: Date(),
                goalsCount: goalsCount,
                sessionName: sessionName,
                sourceVideoURL: sourceVideoURL,
                goalTimestamp: goalTimestamp,
                leadTime: leadTime,
                trailTime: trailTime,
                rimBox: rimBox,
                rotate180: rotate180
            )

            clips.removeAll { $0.videoURL == videoURL }
            clips.insert(newClip, at: 0)
            updateThumbnail(for: videoURL)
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
        let newEntry = ClipMetadataEntry(
            sourceVideoPath: sourceURL.path,
            goalTimestamp: goalTime,
            leadTime: actualLead,
            trailTime: actualTrail,
            rimBox: clip.rimBox,
            rotate180: clip.rotate180
        )
        saveMetadataEntry(newEntry, for: clip.videoURL)

        let measuredDuration = await getVideoDuration(from: clip.videoURL)
        let finalDuration = measuredDuration > 0.1 ? measuredDuration : clipDuration
        let newThumb = await generateThumbnail(for: clip.videoURL)

        return await MainActor.run {
            self.durationCache[clip.videoURL] = finalDuration
            if let newThumb = newThumb {
                self.thumbnailCache[clip.videoURL] = newThumb
            } else {
                self.thumbnailCache.removeValue(forKey: clip.videoURL)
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
                playerGroupId: clip.playerGroupId,
                playerGroupName: clip.playerGroupName,
                playerNeedsReview: clip.playerNeedsReview,
                playerAvatarPath: clip.playerAvatarPath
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

        let mergePlan = Self.planMergeSegments(for: selectedClips)
        var sessionRimFallback: [String: CGRect] = [:]
        for c in selectedClips {
            if let rim = c.rimBox, sessionRimFallback[c.sessionName] == nil {
                sessionRimFallback[c.sessionName] = rim
            }
        }

        for seg in mergePlan.segments {
            let asset = AVURLAsset(url: seg.assetURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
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

            if let srcAudio = asset.tracks(withMediaType: .audio).first, let compAudioTrack = compAudioTrack {
                try? compAudioTrack.insertTimeRange(timeRange, of: srcAudio, at: cursorTime)
            }

            let naturalSize = srcVideo.naturalSize
            let preferred = srcVideo.preferredTransform
            let transformedRect = CGRect(origin: .zero, size: naturalSize).applying(preferred)
            let uprightSize = CGSize(width: abs(transformedRect.width), height: abs(transformedRect.height))

            if !firstVideoSet {
                firstVideoSet = true
                targetFPS = max(24, srcVideo.nominalFrameRate)
                switch aspectMode {
                case .original:
                    renderSize = uprightSize
                case .vertical9x16:
                    renderSize = CGSize(width: 1080, height: 1920)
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
        
        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(targetFPS.rounded()))
        videoComposition.instructions = instructions
        
        try? FileManager.default.removeItem(at: outputURL)
        
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw NSError(domain: "ClipManager", code: 4, userInfo: [NSLocalizedDescriptionKey: "无法创建合并导出会话"])
        }
        exporter.outputURL = outputURL
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = true
        exporter.videoComposition = videoComposition
        
        // 轮询进度
        let progressTask = Task {
            while !Task.isCancelled {
                let p = Double(exporter.progress)
                await MainActor.run {
                    onProgress(p)
                }
                if exporter.status == .completed || exporter.status == .failed || exporter.status == .cancelled {
                    break
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        
        await exporter.export()
        progressTask.cancel()
        
        await MainActor.run {
            onProgress(1.0)
        }
        
        switch exporter.status {
        case .completed:
            return outputURL
        case .failed:
            throw exporter.error ?? NSError(domain: "ClipManager", code: 5, userInfo: [NSLocalizedDescriptionKey: "导出合并视频失败"])
        case .cancelled:
            throw NSError(domain: "ClipManager", code: 6, userInfo: [NSLocalizedDescriptionKey: "合并已取消"])
        default:
            throw NSError(domain: "ClipManager", code: 7, userInfo: [NSLocalizedDescriptionKey: "导出状态异常"])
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
                        #if os(macOS)
                        let thumbnail = NSImage(cgImage: imageRef, size: CGSize(width: imageRef.width, height: imageRef.height))
                        #else
                        let thumbnail = UIImage(cgImage: imageRef)
                        #endif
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
                #if os(macOS)
                return NSImage(cgImage: imageRef, size: CGSize(width: imageRef.width, height: imageRef.height))
                #else
                return UIImage(cgImage: imageRef)
                #endif
            } catch {
                return nil
            }
        }
    }

    func ensureThumbnail(for videoURL: URL) {
        updateThumbnail(for: videoURL)
    }

    private func updateThumbnail(for videoURL: URL) {
        if let cached = thumbnailCache[videoURL] {
            if let index = self.clips.firstIndex(where: { $0.videoURL == videoURL }), self.clips[index].thumbnail == nil {
                self.clips[index] = self.clips[index].withThumbnail(cached)
            }
            return
        }

        guard !inFlightThumbnails.contains(videoURL) else { return }
        inFlightThumbnails.insert(videoURL)

        // 使用专用限流 OperationQueue，避免在 Swift 协作线程池上调用 DispatchSemaphore.wait 导致全 App 卡死
        thumbnailQueue.addOperation { [weak self] in
            guard let self = self else { return }
            let thumbnail = self.generateThumbnailSync(for: videoURL)
            DispatchQueue.main.async {
                self.inFlightThumbnails.remove(videoURL)
                guard let thumbnail = thumbnail else { return }
                self.thumbnailCache[videoURL] = thumbnail
                self.pendingThumbUpdates[videoURL] = thumbnail
                self.scheduleThumbnailFlush()
            }
        }
    }

    private func scheduleThumbnailFlush() {
        guard pendingFlushWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.pendingFlushWorkItem = nil
            guard !self.pendingThumbUpdates.isEmpty else { return }
            let updates = self.pendingThumbUpdates
            self.pendingThumbUpdates.removeAll()

            var updatedClips = self.clips
            var changed = false
            for idx in updatedClips.indices {
                let url = updatedClips[idx].videoURL
                if let thumb = updates[url] {
                    updatedClips[idx] = updatedClips[idx].withThumbnail(thumb)
                    changed = true
                }
            }
            if changed {
                self.clips = updatedClips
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

            let filesToLoad = Array(videoFiles.prefix(200))
            let (cachedThumbs, cachedDurs, cachedIDs) = await MainActor.run {
                (self.thumbnailCache, self.durationCache, self.clipIDCache)
            }

            var loadedClips: [HighlightClip] = []
            var newDurations: [URL: TimeInterval] = [:]
            var newIDs: [URL: UUID] = [:]

            for videoURL in filesToLoad {
                let duration: TimeInterval
                if let cached = cachedDurs[videoURL] {
                    duration = cached
                } else {
                    duration = await self.getVideoDuration(from: videoURL)
                    newDurations[videoURL] = duration
                }

                let clipID: UUID
                if let existingID = cachedIDs[videoURL] {
                    clipID = existingID
                } else {
                    let generated = UUID()
                    clipID = generated
                    newIDs[videoURL] = generated
                }

                let fileName = videoURL.deletingPathExtension().lastPathComponent
                let goalsCount = self.extractGoalsCount(from: fileName)
                let creationDate = (try? videoURL.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
                let sessionName = self.extractSessionName(for: videoURL)
                let meta = self.getMetadataEntry(for: videoURL)
                let sourceURL = meta?.sourceVideoPath.map { URL(fileURLWithPath: $0) }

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
                    playerAvatarPath: meta?.playerAvatarPath
                ))
            }

            loadedClips.sort { $0.timestamp > $1.timestamp }

            await MainActor.run {
                for (k, v) in newDurations { self.durationCache[k] = v }
                for (k, v) in newIDs { self.clipIDCache[k] = v }
                if self.clips != loadedClips {
                    self.clips = loadedClips
                }
                // 仅对尚未缓存缩略图的前 24 个片段低并发补齐缩略图
                for clip in loadedClips.prefix(24) where clip.thumbnail == nil {
                    self.updateThumbnail(for: clip.videoURL)
                }
            }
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

    @MainActor
    func applyPlayerGroupingResults(_ items: [ShooterGroupingItemResult]) {
        try? FileManager.default.createDirectory(at: playerAvatarsDirectory, withIntermediateDirectories: true)
        let byClipId = Dictionary(uniqueKeysWithValues: items.map { ($0.clipId, $0) })

        var updated = clips
        var changed = false
        for idx in updated.indices {
            let clip = updated[idx]
            guard let res = byClipId[clip.videoURL.path] else { continue }

            var avatarPath = clip.playerAvatarPath
            if let jpeg = res.avatarJPEGData {
                let safeName = clip.videoURL.deletingPathExtension().lastPathComponent + "_" + clip.id.uuidString.prefix(8) + ".jpg"
                let dst = playerAvatarsDirectory.appendingPathComponent(safeName)
                if (try? jpeg.write(to: dst, options: .atomic)) != nil {
                    avatarPath = dst.path
                }
            }

            let newGroupId = res.groupId
            let newGroupName: String? = (newGroupId != nil) ? newGroupId : nil
            updated[idx] = clip.withPlayerInfo(
                groupId: newGroupId,
                groupName: newGroupName,
                needsReview: res.needsReview,
                avatarPath: avatarPath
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
            entry.playerNeedsReview = res.needsReview
            entry.playerAvatarPath = avatarPath
            saveMetadataEntry(entry, for: clip.videoURL)
            changed = true
        }
        if changed {
            clips = updated
        }
    }

    @MainActor
    func assignPlayerGroup(for clip: HighlightClip, groupId: String?, groupName: String?) {
        guard let idx = clips.firstIndex(where: { $0.id == clip.id || $0.videoURL == clip.videoURL }) else { return }
        let current = clips[idx]
        let updatedClip = current.withPlayerInfo(
            groupId: groupId,
            groupName: groupName ?? groupId,
            needsReview: false,
            avatarPath: current.playerAvatarPath
        )
        clips[idx] = updatedClip

        var entry = getMetadataEntry(for: current.videoURL) ?? ClipMetadataEntry(
            sourceVideoPath: current.sourceVideoURL?.path,
            goalTimestamp: current.goalTimestamp,
            leadTime: current.leadTime,
            trailTime: current.trailTime,
            rimBox: current.rimBox,
            rotate180: current.rotate180
        )
        entry.playerGroupId = groupId
        entry.playerGroupName = groupName ?? groupId
        entry.playerNeedsReview = false
        entry.playerAvatarPath = current.playerAvatarPath
        saveMetadataEntry(entry, for: current.videoURL)
    }

    @MainActor
    func confirmPlayerGroup(for clip: HighlightClip) {
        assignPlayerGroup(for: clip, groupId: clip.playerGroupId, groupName: clip.displayPlayerName)
    }

    @MainActor
    func assignPlayerGroup(for targetClips: [HighlightClip], groupId: String?, groupName: String?) {
        guard !targetClips.isEmpty else { return }
        let targetURLs = Set(targetClips.map(\.videoURL))
        var updated = clips
        var changed = false
        for idx in updated.indices {
            let current = updated[idx]
            guard targetURLs.contains(current.videoURL) else { continue }
            updated[idx] = current.withPlayerInfo(
                groupId: groupId,
                groupName: groupName ?? groupId,
                needsReview: false,
                avatarPath: current.playerAvatarPath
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
            entry.playerGroupName = groupName ?? groupId
            entry.playerNeedsReview = false
            entry.playerAvatarPath = current.playerAvatarPath
            saveMetadataEntry(entry, for: current.videoURL)
            changed = true
        }
        if changed { clips = updated }
    }

    @MainActor
    func mergeMultiplePlayerGroups(inSession sessionName: String?, groupIds: [String], into targetGroupId: String) {
        let sources = Set(groupIds).subtracting([targetGroupId])
        guard !sources.isEmpty else { return }
        let targetName = clips.first(where: {
            (sessionName == nil || $0.sessionName == sessionName) && $0.playerGroupId == targetGroupId
        })?.displayPlayerName ?? targetGroupId

        var updated = clips
        var changed = false
        for idx in updated.indices {
            let clip = updated[idx]
            if let sess = sessionName, clip.sessionName != sess { continue }
            guard let gid = clip.playerGroupId, sources.contains(gid) else { continue }
            updated[idx] = clip.withPlayerInfo(
                groupId: targetGroupId,
                groupName: targetName,
                needsReview: false,
                avatarPath: clip.playerAvatarPath
            )
            var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry()
            entry.playerGroupId = targetGroupId
            entry.playerGroupName = targetName
            entry.playerNeedsReview = false
            entry.playerAvatarPath = clip.playerAvatarPath
            saveMetadataEntry(entry, for: clip.videoURL)
            changed = true
        }
        if changed { clips = updated }
    }

    @MainActor
    func renamePlayerGroup(inSession sessionName: String?, groupId: String, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = clips
        var changed = false
        for idx in updated.indices {
            let clip = updated[idx]
            if let sess = sessionName, clip.sessionName != sess { continue }
            guard clip.playerGroupId == groupId else { continue }
            updated[idx] = clip.withPlayerInfo(
                groupId: groupId,
                groupName: trimmed,
                needsReview: clip.playerNeedsReview,
                avatarPath: clip.playerAvatarPath
            )
            var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry()
            entry.playerGroupId = groupId
            entry.playerGroupName = trimmed
            entry.playerNeedsReview = clip.playerNeedsReview
            entry.playerAvatarPath = clip.playerAvatarPath
            saveMetadataEntry(entry, for: clip.videoURL)
            changed = true
        }
        if changed { clips = updated }
    }

    @MainActor
    func mergePlayerGroup(inSession sessionName: String?, from sourceGroupId: String, into targetGroupId: String) {
        guard sourceGroupId != targetGroupId else { return }
        let targetName = clips.first(where: {
            (sessionName == nil || $0.sessionName == sessionName) && $0.playerGroupId == targetGroupId
        })?.displayPlayerName ?? targetGroupId

        var updated = clips
        var changed = false
        for idx in updated.indices {
            let clip = updated[idx]
            if let sess = sessionName, clip.sessionName != sess { continue }
            guard clip.playerGroupId == sourceGroupId else { continue }
            updated[idx] = clip.withPlayerInfo(
                groupId: targetGroupId,
                groupName: targetName,
                needsReview: false,
                avatarPath: clip.playerAvatarPath
            )
            var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry()
            entry.playerGroupId = targetGroupId
            entry.playerGroupName = targetName
            entry.playerNeedsReview = false
            entry.playerAvatarPath = clip.playerAvatarPath
            saveMetadataEntry(entry, for: clip.videoURL)
            changed = true
        }
        if changed { clips = updated }
    }

    /// 删除指定球员分组：不删除视频文件，将该组内所有视频移入「待确认」且清除球员归属
    @MainActor
    func deletePlayerGroup(inSession sessionName: String?, groupId: String) {
        var updated = clips
        var changed = false
        for idx in updated.indices {
            let clip = updated[idx]
            if let sess = sessionName, clip.sessionName != sess { continue }
            guard clip.playerGroupId == groupId else { continue }
            updated[idx] = clip.withPlayerInfo(
                groupId: nil,
                groupName: nil,
                needsReview: true,
                avatarPath: clip.playerAvatarPath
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
            saveMetadataEntry(entry, for: clip.videoURL)
            changed = true
        }
        if changed { clips = updated }
    }
    
    // MARK: - 导出功能
    func exportAllClips(to destinationURL: URL) async throws {
        try await withCheckedThrowingContinuation { continuation in
            Task.detached {
                do {
                    if !FileManager.default.fileExists(atPath: destinationURL.path) {
                        try FileManager.default.createDirectory(at: destinationURL, withIntermediateDirectories: true)
                    }
                    for (index, clip) in self.clips.enumerated() {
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
