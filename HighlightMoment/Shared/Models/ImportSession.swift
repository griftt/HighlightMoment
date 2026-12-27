//
//  ImportSession.swift
//  HighlightMoment
//
//  导入向导的共享状态：视频列表、预览帧、候选帧、旋转、篮筐标注、时间范围。
//

import SwiftUI
import AVFoundation

final class ImportSession: ObservableObject {

    struct CandidateFrame: Identifiable {
        let id: Int
        let time: TimeInterval
        var image: PlatformImage?
    }

    /// 每个视频各自的分析区间（默认整段）
    struct VideoRange: Equatable {
        var start: Double
        var end: Double

        func isFullRange(of duration: Double) -> Bool {
            start <= 0.5 && (duration <= 0 || end >= duration - 0.5)
        }
    }

    @Published var videoURLs: [URL] {
        didSet {
            guard oldValue.first != videoURLs.first else { return }
            reloadPrimaryAsset()
        }
    }
    let videoDuration: Double

    @Published var previewImage: PlatformImage?
    @Published var isLoadingPreview = true
    @Published var currentTime: TimeInterval = 0
    @Published var candidateFrames: [CandidateFrame] = []
    @Published var rotate180 = false
    /// 用户是否主动选择手动标注篮筐（默认关闭，走自动识别）
    @Published var manualRimEnabled = false
    #if os(macOS)
    @Published var rimMarks = RimMarkSet()
    #endif
    @Published var mergeAsSameGame = true
    @Published var durationsByURL: [URL: Double] = [:]
    /// 每个视频的分析区间，键为视频 URL
    @Published var rangesByURL: [URL: VideoRange] = [:]
    /// 视频列表里每行显示的预览缩略图
    @Published var thumbnailsByURL: [URL: PlatformImage] = [:]

    private var generator: AVAssetImageGenerator?
    /// 候选帧缩略图专用：小尺寸 + 多实例并行，16 张不用排队等
    private var thumbnailGenerators: [AVAssetImageGenerator] = []
    private static let thumbnailParallelism = 4
    private var previewTask: Task<Void, Never>?
    private var rangeDebounceTask: Task<Void, Never>?
    /// 候选帧批次号：范围变化后旧缩略图任务的结果直接丢弃
    private var frameGeneration = 0

    /// 手动标注的最少张数，不够不让继续
    static let minimumRimMarks = 3

    /// 篮筐步骤是否可以继续
    var canProceedFromRim: Bool {
        #if os(macOS)
        !manualRimEnabled || rimMarks.count >= Self.minimumRimMarks
        #else
        true
        #endif
    }

    /// 还差几张才够最少要求
    var remainingRimMarks: Int {
        #if os(macOS)
        max(0, Self.minimumRimMarks - rimMarks.count)
        #else
        0
        #endif
    }

    var isBatch: Bool { videoURLs.count > 1 }
    var primaryURL: URL? { videoURLs.first }
    var isChapteredSeries: Bool { Self.looksLikeChapteredSeries(videoURLs) }

    /// 标注取帧用的区间：跟随第一个视频的区间
    var analysisRange: (start: Double, end: Double) {
        // 删掉首个视频后，时长要跟着换成新的首个视频
        let duration = primaryURL.flatMap { durationsByURL[$0] } ?? videoDuration
        guard duration > 1 else { return (0, max(duration, 1)) }
        let raw = primaryURL.map { range(for: $0) } ?? VideoRange(start: 0, end: duration)
        let start = min(max(0, raw.start), max(0, duration - 1))
        let end = min(max(start + 1, raw.end), duration)
        return (start, end)
    }

    init(videoURLs: [URL], videoDuration: Double) {
        self.videoURLs = videoURLs
        self.videoDuration = videoDuration
        setup()
    }

    deinit {
        previewTask?.cancel()
        rangeDebounceTask?.cancel()
    }

    private func setup() {
        guard let first = primaryURL else { return }
        installGenerators(for: first)

        loadPreview(at: min(1.0, max(0, videoDuration * 0.05)), immediate: true)
        loadDurations()
        loadThumbnails()
        buildCandidateFrames()
    }

    /// 为指定视频准备预览与候选帧用的取帧器
    private func installGenerators(for url: URL) {
        let asset = AVURLAsset(url: url)
        let tolerance = CMTime(seconds: 2.0, preferredTimescale: 600)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 720)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        self.generator = generator

        self.thumbnailGenerators = (0..<Self.thumbnailParallelism).map { _ in
            let thumbGenerator = AVAssetImageGenerator(asset: asset)
            thumbGenerator.appliesPreferredTrackTransform = true
            thumbGenerator.maximumSize = CGSize(width: 360, height: 202)
            thumbGenerator.requestedTimeToleranceBefore = tolerance
            thumbGenerator.requestedTimeToleranceAfter = tolerance
            return thumbGenerator
        }
    }

    /// 删掉首个视频后，取帧器要换到新的首个视频上，否则预览还是已删除素材
    private func reloadPrimaryAsset() {
        previewTask?.cancel()
        guard let first = primaryURL else {
            previewImage = nil
            candidateFrames = []
            return
        }
        installGenerators(for: first)
        frameGeneration += 1
        buildCandidateFrames()
        loadPreview(at: analysisRange.start, immediate: true)
    }

    // MARK: - 每个视频的分析区间

    func range(for url: URL) -> VideoRange {
        if let existing = rangesByURL[url] { return existing }
        let duration = durationsByURL[url] ?? (url == primaryURL ? videoDuration : 0)
        return VideoRange(start: 0, end: max(0.1, duration))
    }

    func updateRange(start: Double, end: Double, for url: URL) {
        let duration = durationsByURL[url] ?? (url == primaryURL ? videoDuration : 0)
        let clampedEnd = duration > 0 ? min(end, duration) : end
        rangesByURL[url] = VideoRange(start: max(0, start), end: max(start + 1, clampedEnd))
        // 只有第一个视频的区间会影响篮筐取帧
        if url == primaryURL {
            scheduleRangeRebuild()
        }
    }

    // MARK: - 预览

    func loadPreview(at seconds: TimeInterval, immediate: Bool = false) {
        previewTask?.cancel()
        guard let generator else { return }
        currentTime = seconds
        if previewImage == nil { isLoadingPreview = true }

        previewTask = Task { [weak self] in
            if !immediate {
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
            if Task.isCancelled { return }

            let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
            let cgImage: CGImage? = await Task.detached(priority: .userInitiated) {
                try? generator.copyCGImage(at: target, actualTime: nil)
            }.value

            if Task.isCancelled { return }
            await MainActor.run {
                guard let self else { return }
                if let cgImage {
                    self.previewImage = PlatformImage.from(cgImage: cgImage)
                }
                self.isLoadingPreview = false
            }
        }
    }

    func selectFrame(_ index: Int) {
        guard candidateFrames.indices.contains(index) else { return }
        loadPreview(at: candidateFrames[index].time)
    }

    /// 候选帧只从「当前生效的分析范围」里均匀采样
    private func buildCandidateFrames() {
        guard videoDuration > 1 else { return }
        let range = analysisRange
        let span = max(0.5, range.end - range.start)
        #if os(macOS)
        let count = RimMarkSet.suggestedFrames
        #else
        let count = 16
        #endif
        var frames: [CandidateFrame] = []
        for index in 0..<count {
            let ratio = 0.06 + (0.88 * Double(index) / Double(max(1, count - 1)))
            frames.append(CandidateFrame(id: index, time: range.start + span * ratio, image: nil))
        }
        candidateFrames = frames
        frameGeneration += 1
        generateThumbnails(generation: frameGeneration)

        // 预览如果停在候选帧之外（比如刚进页面停在 1s），对齐到第一张候选帧，
        // 否则标注会落到一个不存在的帧上，缩略图也对不上
        if !frames.contains(where: { abs($0.time - currentTime) < 0.01 }), let first = frames.first {
            loadPreview(at: first.time)
        }
    }

    private func generateThumbnails(generation: Int) {
        let frames = candidateFrames
        let generators = thumbnailGenerators
        guard !frames.isEmpty, !generators.isEmpty else { return }

        // 4 个 generator 分头抽帧：52 分钟的 4K 素材也能在几秒内出满 16 张
        Task.detached(priority: .utility) { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                for (slot, generator) in generators.enumerated() {
                    let slice = frames.filter { $0.id % generators.count == slot }
                    guard !slice.isEmpty else { continue }
                    group.addTask {
                        for frame in slice {
                            let target = CMTime(seconds: frame.time, preferredTimescale: 600)
                            guard let cgImage = try? generator.copyCGImage(at: target, actualTime: nil)
                            else { continue }
                            let image = PlatformImage.from(cgImage: cgImage)
                            await MainActor.run { [weak self] in
                                guard let self,
                                      self.frameGeneration == generation,
                                      self.candidateFrames.indices.contains(frame.id) else { return }
                                self.candidateFrames[frame.id].image = image
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 分析范围变化

    /// 滑块拖动时高频触发，做去抖后再重建候选帧
    func scheduleRangeRebuild() {
        rangeDebounceTask?.cancel()
        rangeDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.applyRangeChange() }
        }
    }

    /// 重建候选帧、丢弃范围外的标注、把预览拉回范围内
    func applyRangeChange() {
        let range = analysisRange
        #if os(macOS)
        var marks = rimMarks
        marks.prune(to: range.start...range.end)
        rimMarks = marks
        #endif

        let clamped = min(max(currentTime, range.start), range.end)
        buildCandidateFrames()
        let nearest = candidateFrames.min {
            abs($0.time - clamped) < abs($1.time - clamped)
        }?.time ?? clamped
        loadPreview(at: nearest)
    }

    private func loadDurations() {
        let urls = videoURLs
        Task.detached {
            var map: [URL: Double] = [:]
            for url in urls {
                let duration = AVURLAsset(url: url).duration.seconds
                map[url] = duration.isFinite ? duration : 0
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.durationsByURL = map
                // 只为还没有区间的视频补默认整段，避免覆盖用户已拖动的范围
                var ranges = self.rangesByURL
                for (url, duration) in map where ranges[url] == nil {
                    ranges[url] = VideoRange(start: 0, end: max(0.1, duration))
                }
                self.rangesByURL = ranges
            }
        }
    }

    /// 视频列表每行的预览缩略图
    private func loadThumbnails() {
        let urls = videoURLs
        Task.detached(priority: .utility) {
            var map: [URL: PlatformImage] = [:]
            for url in urls {
                let asset = AVURLAsset(url: url)
                let duration = asset.duration.seconds
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 480, height: 270)
                let time = CMTime(
                    seconds: max(0.1, (duration.isFinite ? duration : 0) * 0.1),
                    preferredTimescale: 600
                )
                guard let cgImage = try? generator.copyCGImage(at: time, actualTime: nil) else { continue }
                map[url] = PlatformImage.from(cgImage: cgImage)
            }
            await MainActor.run { [weak self] in
                self?.thumbnailsByURL = map
            }
        }
    }

    // MARK: - 生成任务

    func buildTasks() -> [VideoTaskItem] {
        let sharedSession: String? = (isBatch && mergeAsSameGame)
            ? Self.deriveSharedSessionName(from: videoURLs)
            : nil
        #if os(macOS)
        let rawMergedRim = manualRimEnabled ? rimMarks.mergedBox?.rect : nil
        #else
        let rawMergedRim: CGRect? = nil
        #endif
        let mergedRim = IOSV1Policy.resolvedManualRimBox(rawMergedRim)

        return videoURLs.enumerated().map { index, url in
            let duration = durationsByURL[url]
                ?? (index == 0 ? videoDuration : AVURLAsset(url: url).duration.seconds)
            let safeDuration = duration.isFinite ? duration : 0
            let range = range(for: url)

            // 整段就传 nil，交给下游按默认全程处理
            let start = range.start > 0.5 ? range.start : nil
            let end = (safeDuration > 0 && range.end < safeDuration - 0.5) ? range.end : nil

            return VideoTaskItem(
                url: url,
                startTime: start,
                endTime: end,
                rotate180: rotate180,
                duration: safeDuration,
                sharedSessionName: sharedSession,
                manualRimBox: mergedRim
            )
        }
    }

    // MARK: - Helpers

    static func looksLikeChapteredSeries(_ urls: [URL]) -> Bool {
        guard urls.count >= 2 else { return false }
        let stems = urls.map { $0.deletingPathExtension().lastPathComponent.uppercased() }
        let djiOrGoPro = stems.allSatisfy {
            $0.hasPrefix("DJI_") || $0.hasPrefix("GX0") || $0.hasPrefix("GH0") || $0.hasPrefix("GP0")
        }
        if djiOrGoPro { return true }

        let prefix = String(stems[0].prefix(4))
        return prefix.count >= 4 && stems.allSatisfy { $0.hasPrefix(prefix) }
    }

    static func deriveSharedSessionName(from urls: [URL]) -> String {
        guard let first = urls.first else { return "MergedGame" }
        let rawStem = first.deletingPathExtension().lastPathComponent
        let cleaned = rawStem.replacingOccurrences(
            of: #"[_\-]\d{1,3}$"#,
            with: "",
            options: .regularExpression
        )
        let base = cleaned.isEmpty ? rawStem : cleaned
        return LocalizationManager.shared.isChinese
            ? "\(base)_同场\(urls.count)段"
            : "\(base)_Game\(urls.count)pt"
    }
}
