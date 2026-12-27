#if os(iOS)
//
//  IOSPhotoLibraryExportService.swift
//  HighlightMoment
//
//  iOS V1 原比例导出与系统相册写入服务（禁止竖屏裁剪与重复 180° 旋转）
//

import Foundation
import AVFoundation
import CoreMedia
import Photos
import SwiftUI

enum IOSExportError: LocalizedError, Equatable {
    case noClipsToExport
    case noValidVideoTracks
    case exportSessionCreationFailed
    case exportFailed(String)
    case photoLibraryPermissionDenied
    case photoLibrarySaveFailed(String)

    var errorDescription: String? {
        switch self {
        case .noClipsToExport:
            return IOSLocalization.t("ios_export_no_clips")
        case .noValidVideoTracks:
            return IOSLocalization.t("ios_export_err_failed", "No valid video track")
        case .exportSessionCreationFailed:
            return IOSLocalization.t("ios_export_err_failed", "Export session unavailable")
        case .exportFailed(let reason):
            return IOSLocalization.t("ios_export_err_failed", reason)
        case .photoLibraryPermissionDenied:
            return IOSLocalization.t("ios_export_photos_denied")
        case .photoLibrarySaveFailed(let reason):
            return IOSLocalization.t("ios_export_err_failed", reason)
        }
    }
}

struct IOSExportPlan: Equatable, Sendable {
    let scope: IOSExportScope
    let sessionName: String
    let aspectMode: MergeAspectMode
    let clips: [IOSClipItem]
}

/// 单条极速转发解析结果：严格保持原画幅比例，优先直通本地切片文件，避免多余导出弹窗。
enum IOSSingleClipShareResolution: Equatable, Sendable {
    case directFile(url: URL, aspectMode: MergeAspectMode)
    case unavailable(aspectMode: MergeAspectMode)

    var aspectMode: MergeAspectMode {
        switch self {
        case .directFile(_, let mode), .unavailable(let mode):
            return mode
        }
    }

    var shareURL: URL? {
        if case .directFile(let url, _) = self {
            return url
        }
        return nil
    }
}

enum IOSSingleClipShareResolver {
    static func resolve(
        clip: IOSClipItem,
        requestedAspectMode: MergeAspectMode = .original,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> IOSSingleClipShareResolution {
        let enforcedAspect = IOSV1Policy.resolvedMergeAspectMode(requestedAspectMode)
        let url = clip.videoURL
        if !clip.relativeVideoPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           fileExists(url) {
            return .directFile(url: url, aspectMode: enforcedAspect)
        }
        return .unavailable(aspectMode: enforcedAspect)
    }
}

/// iOS V1 导出计划器：强制原比例、跳过已剔除片段、按时间/编号顺序排列。
enum IOSExportPlanner {
    static func makePlan(
        clips: [IOSClipItem],
        scope: IOSExportScope,
        sessionName: String,
        selectedClip: IOSClipItem? = nil,
        playerGroupId: String? = nil,
        requestedAspectMode: MergeAspectMode = .original
    ) -> IOSExportPlan {
        let resolvedAspect = IOSV1Policy.resolvedMergeAspectMode(requestedAspectMode)
        let sessionClips = clips
            .filter { $0.sessionName == sessionName }
            .sorted(by: chronologicalOrder)

        let plannedClips: [IOSClipItem]
        switch scope {
        case .singleClip:
            if let selectedClip {
                if selectedClip.sessionName == sessionName,
                   selectedClip.selectionStatus != .excluded {
                    plannedClips = [selectedClip]
                } else {
                    plannedClips = []
                }
            } else if let firstKeep = sessionClips.first(where: { $0.selectionStatus == .keep }) {
                plannedClips = [firstKeep]
            } else {
                plannedClips = []
            }
        case .fullGame:
            plannedClips = sessionClips.filter { $0.selectionStatus == .keep }
        case .perPlayer:
            plannedClips = sessionClips.filter { clip in
                clip.selectionStatus == .keep && clip.playerGroupId == playerGroupId
            }
        }

        return IOSExportPlan(
            scope: scope,
            sessionName: sessionName,
            aspectMode: resolvedAspect,
            clips: plannedClips
        )
    }

    static func chronologicalOrder(_ lhs: IOSClipItem, _ rhs: IOSClipItem) -> Bool {
        if lhs.clipNumber != rhs.clipNumber {
            return lhs.clipNumber < rhs.clipNumber
        }
        if lhs.goalTimestamp != rhs.goalTimestamp {
            return lhs.goalTimestamp < rhs.goalTimestamp
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}

@MainActor
final class IOSPhotoLibraryExportService: ObservableObject {
    static let shared = IOSPhotoLibraryExportService()

    @Published private(set) var isExporting: Bool = false
    @Published private(set) var exportProgress: Double = 0
    @Published private(set) var lastExportedURL: URL?
    @Published private(set) var lastErrorMessage: String?

    private nonisolated static let cacheRetentionSeconds: TimeInterval = 24 * 60 * 60

    private init() {
        pruneExpiredExports()
    }

    // MARK: - Scope Filtering Helpers

    func makeExportPlan(
        for scope: IOSExportScope,
        sessionName: String,
        selectedClip: IOSClipItem?,
        playerGroupId: String?,
        requestedAspectMode: MergeAspectMode = .original,
        in store: IOSLibraryStore? = nil
    ) -> IOSExportPlan {
        let libraryStore = store ?? IOSLibraryStore.shared
        return IOSExportPlanner.makePlan(
            clips: libraryStore.clips,
            scope: scope,
            sessionName: sessionName,
            selectedClip: selectedClip,
            playerGroupId: playerGroupId,
            requestedAspectMode: requestedAspectMode
        )
    }

    func clips(
        for scope: IOSExportScope,
        sessionName: String,
        selectedClip: IOSClipItem?,
        playerGroupId: String?,
        in store: IOSLibraryStore? = nil
    ) -> [IOSClipItem] {
        makeExportPlan(
            for: scope,
            sessionName: sessionName,
            selectedClip: selectedClip,
            playerGroupId: playerGroupId,
            requestedAspectMode: .original,
            in: store
        ).clips
    }

    // MARK: - Cache Pruning (> 24h)

    /// 仅清理超过 24 小时的历史临时导出文件，绝不删除当前 ExportHighlightSheet / ShareLink 正在使用的文件。
    func pruneExpiredExports(olderThan maxAge: TimeInterval = cacheRetentionSeconds) {
        let dir = IOSAppPaths.exportsCacheDirectory
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        let cutoff = Date().addingTimeInterval(-maxAge)
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
            let modified = values?.contentModificationDate ?? values?.creationDate ?? Date()
            if modified < cutoff {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    // MARK: - Async Export Preparation (ShareLink & Preview & Photos)

    func prepareExportURL(
        clips: [IOSClipItem],
        fileNamePrefix: String? = nil,
        onProgress: (@MainActor (Double) -> Void)? = nil
    ) async throws -> URL {
        pruneExpiredExports()

        let existingClips = clips.filter { FileManager.default.fileExists(atPath: $0.videoURL.path) }
        guard !existingClips.isEmpty else {
            lastErrorMessage = IOSExportError.noClipsToExport.localizedDescription
            throw IOSExportError.noClipsToExport
        }

        isExporting = true
        exportProgress = 0
        lastErrorMessage = nil
        onProgress?(0)

        defer {
            isExporting = false
        }

        let exportsDir = IOSAppPaths.exportsCacheDirectory
        try? FileManager.default.createDirectory(at: exportsDir, withIntermediateDirectories: true)

        let prefix = Self.sanitizeFilename(
            fileNamePrefix ?? existingClips.first?.sessionName ?? "HighlightMoment"
        )
        let timestampTag = Int(Date().timeIntervalSince1970)
        let shortId = UUID().uuidString.prefix(6)
        let outputURL = exportsDir.appendingPathComponent("\(prefix)_\(timestampTag)_\(shortId).mp4")

        do {
            let clipURLs = existingClips.map(\.videoURL)
            let resultURL = try await Self.exportOriginalAspectRatio(
                clipURLs: clipURLs,
                outputURL: outputURL
            ) { progress in
                Task { @MainActor [weak self] in
                    self?.exportProgress = progress
                    onProgress?(progress)
                }
            }
            exportProgress = 1.0
            lastExportedURL = resultURL
            onProgress?(1.0)
            return resultURL
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            let message = (error as? IOSExportError)?.localizedDescription
                ?? IOSExportError.exportFailed(error.localizedDescription).localizedDescription
            lastErrorMessage = message
            throw error
        }
    }

    // MARK: - Single-Clip Instant Share (1-Tap Original Aspect)

    /// 单条极速转发：若切片文件已在本地就绪则立即返回原比例文件 URL，零弹窗直呼系统 Share Sheet。
    func prepareSingleClipForInstantShare(_ clip: IOSClipItem) async throws -> URL {
        let resolution = IOSSingleClipShareResolver.resolve(clip: clip)
        if let directURL = resolution.shareURL {
            return directURL
        }
        return try await prepareExportURL(
            clips: [clip],
            fileNamePrefix: "\(clip.sessionName)_Goal\(clip.clipNumber)"
        )
    }

    // MARK: - Save to Photo Library

    func saveToPhotoLibrary(url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            let err = IOSExportError.photoLibraryPermissionDenied
            lastErrorMessage = err.localizedDescription
            throw err
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
            lastErrorMessage = nil
        } catch {
            let err = IOSExportError.photoLibrarySaveFailed(error.localizedDescription)
            lastErrorMessage = err.localizedDescription
            throw err
        }
    }

    // MARK: - AVFoundation Original-Aspect Export (Off MainActor)

    private nonisolated static func exportOriginalAspectRatio(
        clipURLs: [URL],
        outputURL: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        // 单片段快速直通：保留原片编码、原画幅比例与已烘焙的 preferredTransform，绝不重复 180° 旋转
        if clipURLs.count == 1, let singleURL = clipURLs.first {
            let asset = AVURLAsset(url: singleURL)
            let duration = try await asset.load(.duration)
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            guard duration.seconds > 0.05, !videoTracks.isEmpty else {
                throw IOSExportError.noValidVideoTracks
            }

            if let passthroughURL = try? await runExportSession(
                asset: asset,
                presetName: AVAssetExportPresetPassthrough,
                videoComposition: nil,
                shouldOptimizeForNetworkUse: false,
                outputURL: outputURL,
                onProgress: onProgress
            ) {
                return passthroughURL
            }

            // 若容器参数需要规范化，则回退为只拷贝保留原文件或最高画质原比例导出
            try? FileManager.default.removeItem(at: outputURL)
            do {
                try FileManager.default.copyItem(at: singleURL, to: outputURL)
                onProgress(1.0)
                return outputURL
            } catch {
                try? FileManager.default.removeItem(at: outputURL)
            }
        }

        let composition = AVMutableComposition()
        guard let compVideoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw IOSExportError.exportSessionCreationFailed
        }
        let compAudioTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        )

        var cursorTime = CMTime.zero
        var renderSize = CGSize(width: 1920, height: 1080)
        var targetFPS: Float = 30.0
        var instructions: [AVMutableVideoCompositionInstruction] = []

        var firstVideoSet = false
        var firstTransform: CGAffineTransform = .identity
        var firstNaturalSize: CGSize = .zero
        var firstVideoCodec: FourCharCode?
        var firstHasAudio: Bool?
        var firstAudioCodec: FourCharCode?
        var canPassthrough = true

        for url in clipURLs {
            try Task.checkCancellation()

            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            let duration = try await asset.load(.duration)
            let assetSeconds = duration.seconds
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            guard assetSeconds > 0.05, let srcVideo = videoTracks.first else {
                continue
            }

            let timeRange = CMTimeRange(start: .zero, duration: duration)
            try compVideoTrack.insertTimeRange(timeRange, of: srcVideo, at: cursorTime)

            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            let srcAudio = audioTracks.first
            if let srcAudio, let compAudioTrack {
                try? compAudioTrack.insertTimeRange(timeRange, of: srcAudio, at: cursorTime)
            }

            let naturalSize = try await srcVideo.load(.naturalSize)
            let preferred = try await srcVideo.load(.preferredTransform)
            let nominalFPS = try await srcVideo.load(.nominalFrameRate)
            let videoFormats = try await srcVideo.load(.formatDescriptions)
            let videoCodec = mediaSubType(from: videoFormats)

            let hasAudio = (srcAudio != nil)
            let audioCodec: FourCharCode?
            if let srcAudio {
                let audioFormats = try await srcAudio.load(.formatDescriptions)
                audioCodec = mediaSubType(from: audioFormats)
            } else {
                audioCodec = nil
            }

            let transformedRect = CGRect(origin: .zero, size: naturalSize).applying(preferred)
            let uprightSize = CGSize(
                width: max(2, floor(abs(transformedRect.width) / 2.0) * 2.0),
                height: max(2, floor(abs(transformedRect.height) / 2.0) * 2.0)
            )

            if !firstVideoSet {
                firstVideoSet = true
                firstTransform = preferred
                firstNaturalSize = naturalSize
                firstVideoCodec = videoCodec
                firstHasAudio = hasAudio
                firstAudioCodec = audioCodec
                targetFPS = max(24, nominalFPS)
                renderSize = uprightSize
            }

            if canPassthrough {
                let sameSize = abs(naturalSize.width - firstNaturalSize.width) < 0.5
                    && abs(naturalSize.height - firstNaturalSize.height) < 0.5
                let sameTransform = preferred == firstTransform
                let sameVideoCodec = (videoCodec != nil && videoCodec == firstVideoCodec)
                let sameAudio = (hasAudio == firstHasAudio)
                    && (!hasAudio || (audioCodec != nil && audioCodec == firstAudioCodec))
                if !sameSize || !sameTransform || !sameVideoCodec || !sameAudio {
                    canPassthrough = false
                }
            }

            // 严格保持原比例与已烘焙的 preferredTransform（只做原点平移对齐，绝不再次 180° 翻转或竖屏裁剪）
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: cursorTime, duration: duration)
            let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: compVideoTrack)

            var transform = preferred.concatenating(
                CGAffineTransform(translationX: -transformedRect.origin.x, y: -transformedRect.origin.y)
            )
            let rawUprightWidth = abs(transformedRect.width)
            let rawUprightHeight = abs(transformedRect.height)
            if rawUprightWidth > 0, rawUprightHeight > 0,
               abs(rawUprightWidth - renderSize.width) > 1.0 || abs(rawUprightHeight - renderSize.height) > 1.0 {
                let scale = min(renderSize.width / rawUprightWidth, renderSize.height / rawUprightHeight)
                let tx = (renderSize.width - rawUprightWidth * scale) / 2.0
                let ty = (renderSize.height - rawUprightHeight * scale) / 2.0
                transform = transform
                    .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                    .concatenating(CGAffineTransform(translationX: tx, y: ty))
            }

            layerInstruction.setTransform(transform, at: cursorTime)
            instruction.layerInstructions = [layerInstruction]
            instructions.append(instruction)

            cursorTime = CMTimeAdd(cursorTime, duration)
        }

        guard cursorTime.seconds > 0, firstVideoSet else {
            throw IOSExportError.noValidVideoTracks
        }

        // Passthrough 仅沿用首个轨道既有 preferredTransform
        compVideoTrack.preferredTransform = firstTransform

        if canPassthrough {
            do {
                return try await runExportSession(
                    asset: composition,
                    presetName: AVAssetExportPresetPassthrough,
                    videoComposition: nil,
                    shouldOptimizeForNetworkUse: false,
                    outputURL: outputURL,
                    onProgress: onProgress
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try? FileManager.default.removeItem(at: outputURL)
                try Task.checkCancellation()
            }
        }

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(24, Int32(targetFPS.rounded()))))
        videoComposition.instructions = instructions

        return try await runExportSession(
            asset: composition,
            presetName: AVAssetExportPresetHighestQuality,
            videoComposition: videoComposition,
            shouldOptimizeForNetworkUse: true,
            outputURL: outputURL,
            onProgress: onProgress
        )
    }

    private nonisolated static func runExportSession(
        asset: AVAsset,
        presetName: String,
        videoComposition: AVMutableVideoComposition?,
        shouldOptimizeForNetworkUse: Bool,
        outputURL: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        try? FileManager.default.removeItem(at: outputURL)

        guard let exporter = AVAssetExportSession(asset: asset, presetName: presetName) else {
            throw IOSExportError.exportSessionCreationFailed
        }
        exporter.shouldOptimizeForNetworkUse = shouldOptimizeForNetworkUse
        exporter.videoComposition = videoComposition

        let progressTask = Task {
            for await state in exporter.states(updateInterval: 0.15) {
                if case .exporting(let progress) = state {
                    onProgress(min(0.99, max(0.0, progress.fractionCompleted)))
                }
            }
        }
        defer { progressTask.cancel() }

        try await exporter.export(to: outputURL, as: .mp4)
        onProgress(1.0)
        return outputURL
    }

    private nonisolated static func mediaSubType(from formatDescriptions: [CMFormatDescription]) -> FourCharCode? {
        guard let desc = formatDescriptions.first else { return nil }
        return CMFormatDescriptionGetMediaSubType(desc)
    }

    private nonisolated static func sanitizeFilename(_ value: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:*?\"<>|\\ ")
        let cleaned = value.components(separatedBy: invalid)
            .filter { !$0.isEmpty }
            .joined(separator: "_")
        guard !cleaned.isEmpty, !cleaned.allSatisfy({ $0 == "." }) else {
            return "HighlightMoment"
        }
        return String(cleaned.prefix(36))
    }
}
#endif
