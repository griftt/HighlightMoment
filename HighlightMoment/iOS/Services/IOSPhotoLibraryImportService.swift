#if os(iOS)
//
//  IOSPhotoLibraryImportService.swift
//  HighlightMoment
//

import Foundation
import SwiftUI
import PhotosUI
import AVFoundation
import UniformTypeIdentifiers
import UIKit

/// 流式文件拷贝 Transferable：将 PhotosPicker 视频直接落盘到沙盒，绝不把 4K 视频整段读入 RAM
struct IOSMovieFileTransferable: Transferable {
    let fileURL: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { item in
            SentTransferredFile(item.fileURL)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let destURL = IOSAppPaths.importsDirectory
                .appendingPathComponent("\(UUID().uuidString).\(ext)", isDirectory: false)
            try? FileManager.default.removeItem(at: destURL)
            try FileManager.default.copyItem(at: received.file, to: destURL)
            return Self(fileURL: destURL)
        }
    }
}

enum IOSImportError: LocalizedError {
    case cancelled
    case iCloudDownloadFailed(String)
    case unreadableVideo(String)
    case securityScopedAccessDenied(String)
    case copyFailed(String)

    var errorDescription: String? {
        switch self {
        case .cancelled:
            return IOSLocalization.t("ios_studio_import_err_cancelled")
        case .iCloudDownloadFailed:
            return IOSLocalization.t("ios_studio_import_err_icloud")
        case .unreadableVideo:
            return IOSLocalization.t("ios_studio_import_err_empty")
        case .securityScopedAccessDenied:
            return IOSLocalization.t("ios_studio_import_err_access")
        case .copyFailed(let detail):
            return IOSLocalization.t("ios_studio_import_err_copy", detail)
        }
    }
}

/// 视频首帧缩略图采样器（用于 180° 翻转实时预览与列表封面）
enum IOSPreviewFrameGenerator {
    static func generateThumbnail(
        for url: URL,
        at seconds: TimeInterval = 0.5,
        maxSize: CGSize = CGSize(width: 960, height: 540)
    ) async -> UIImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maxSize
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)

        let durationSeconds = (try? await asset.load(.duration).seconds) ?? 0
        let targetSeconds: TimeInterval
        if durationSeconds > 0 {
            targetSeconds = min(max(0, seconds), max(0, durationSeconds - 0.1))
        } else {
            targetSeconds = 0
        }
        let targetTime = CMTime(seconds: targetSeconds, preferredTimescale: 600)
        if let cgImage = try? await generator.image(at: targetTime).image {
            return UIImage(cgImage: cgImage)
        }
        return nil
    }
}

/// iOS 导入服务：逐段流式导入相册与文件 App 视频至 non-purgeable Application Support 目录
@MainActor
final class IOSPhotoLibraryImportService: ObservableObject {
    static let shared = IOSPhotoLibraryImportService()

    @Published private(set) var isImporting: Bool = false
    @Published private(set) var currentSegmentIndex: Int = 0
    @Published private(set) var totalSegments: Int = 0
    @Published private(set) var segmentProgress: Double = 0
    @Published private(set) var overallProgress: Double = 0
    @Published private(set) var statusMessage: String = ""
    @Published var errorMessage: String?

    private var activeTask: Task<[IOSVideoSegment], Error>?
    private var activeImportToken: UUID?
    private var isCancelled: Bool = false

    init() {}

    /// 严格逐段（1-by-1）从 PhotosPickerItem 流式拷贝至 Application Support/HighlightMomentIOS/Imports/
    func importPhotosPickerItems(_ items: [PhotosPickerItem]) async throws -> [IOSVideoSegment] {
        guard !items.isEmpty else { return [] }
        cancelImport()

        let token = UUID()
        activeImportToken = token
        isCancelled = false
        isImporting = true
        errorMessage = nil
        currentSegmentIndex = 0
        totalSegments = items.count
        segmentProgress = 0
        overallProgress = 0
        statusMessage = IOSLocalization.t("ios_studio_importing_progress", 1, items.count)

        let task = Task<[IOSVideoSegment], Error> { [weak self] in
            guard let self else { throw IOSImportError.cancelled }
            var copiedURLs: [URL] = []
            var segments: [IOSVideoSegment] = []

            do {
                for (index, item) in items.enumerated() {
                    if Task.isCancelled || self.isCancelled || self.activeImportToken != token {
                        throw IOSImportError.cancelled
                    }

                    if self.activeImportToken == token {
                        self.currentSegmentIndex = index + 1
                        self.segmentProgress = 0.05
                        self.overallProgress = Double(index) / Double(items.count)
                        self.statusMessage = IOSLocalization.t("ios_studio_importing_progress", index + 1, items.count)
                    }

                    let transferable: IOSMovieFileTransferable?
                    do {
                        transferable = try await item.loadTransferable(type: IOSMovieFileTransferable.self)
                    } catch {
                        if Self.isICloudOrNetworkError(error) {
                            throw IOSImportError.iCloudDownloadFailed(error.localizedDescription)
                        }
                        throw IOSImportError.copyFailed(error.localizedDescription)
                    }

                    if Task.isCancelled || self.isCancelled || self.activeImportToken != token {
                        if let url = transferable?.fileURL {
                            try? FileManager.default.removeItem(at: url)
                        }
                        throw IOSImportError.cancelled
                    }

                    guard let fileURL = transferable?.fileURL else {
                        throw IOSImportError.unreadableVideo(IOSLocalization.t("ios_studio_import_err_empty"))
                    }
                    copiedURLs.append(fileURL)
                    if self.activeImportToken == token {
                        self.segmentProgress = 0.75
                    }

                    let duration = try await Self.inspectVideoDuration(at: fileURL)
                    if Task.isCancelled || self.isCancelled || self.activeImportToken != token {
                        throw IOSImportError.cancelled
                    }

                    let displayName = Self.resolvedPhotosDisplayName(item: item, fallbackURL: fileURL, index: index)
                    let segment = IOSVideoSegment(
                        relativePath: IOSAppPaths.relativePath(for: fileURL),
                        fileName: displayName,
                        duration: duration,
                        startTime: 0,
                        endTime: duration,
                        sourceKind: .photos
                    )
                    segments.append(segment)

                    if self.activeImportToken == token {
                        self.segmentProgress = 1.0
                        self.overallProgress = Double(index + 1) / Double(items.count)
                    }
                }

                if self.activeImportToken == token {
                    self.statusMessage = IOSLocalization.t("ios_common_done")
                }
                return segments
            } catch {
                // 若取消或失败，清理本次未提交的临时拷贝文件，避免占满存储
                for url in copiedURLs {
                    try? FileManager.default.removeItem(at: url)
                }
                throw error
            }
        }

        activeTask = task
        defer {
            if activeImportToken == token {
                activeTask = nil
                activeImportToken = nil
                isImporting = false
            }
        }

        do {
            return try await task.value
        } catch {
            if activeImportToken == token {
                if case IOSImportError.cancelled = error {
                    errorMessage = nil
                } else {
                    errorMessage = error.localizedDescription
                }
            }
            throw error
        }
    }

    /// 逐段从 fileImporter URL 拷贝至 Application Support/HighlightMomentIOS/Imports/，严格配对安全作用域释放
    func importFileURLs(_ urls: [URL]) async throws -> [IOSVideoSegment] {
        guard !urls.isEmpty else { return [] }
        cancelImport()

        let token = UUID()
        activeImportToken = token
        isCancelled = false
        isImporting = true
        errorMessage = nil
        currentSegmentIndex = 0
        totalSegments = urls.count
        segmentProgress = 0
        overallProgress = 0
        statusMessage = IOSLocalization.t("ios_studio_importing_progress", 1, urls.count)

        let task = Task<[IOSVideoSegment], Error> { [weak self] in
            guard let self else { throw IOSImportError.cancelled }
            var copiedURLs: [URL] = []
            var segments: [IOSVideoSegment] = []

            do {
                for (index, sourceURL) in urls.enumerated() {
                    if Task.isCancelled || self.isCancelled || self.activeImportToken != token {
                        throw IOSImportError.cancelled
                    }

                    if self.activeImportToken == token {
                        self.currentSegmentIndex = index + 1
                        self.segmentProgress = 0.05
                        self.overallProgress = Double(index) / Double(urls.count)
                        self.statusMessage = IOSLocalization.t("ios_studio_importing_progress", index + 1, urls.count)
                    }

                    let copiedURL = try await Task.detached(priority: .userInitiated) {
                        try Self.copySecurityScopedFile(from: sourceURL)
                    }.value

                    if Task.isCancelled || self.isCancelled || self.activeImportToken != token {
                        try? FileManager.default.removeItem(at: copiedURL)
                        throw IOSImportError.cancelled
                    }

                    copiedURLs.append(copiedURL)
                    if self.activeImportToken == token {
                        self.segmentProgress = 0.75
                    }

                    let duration = try await Self.inspectVideoDuration(at: copiedURL)
                    if Task.isCancelled || self.isCancelled || self.activeImportToken != token {
                        throw IOSImportError.cancelled
                    }

                    let segment = IOSVideoSegment(
                        relativePath: IOSAppPaths.relativePath(for: copiedURL),
                        fileName: sourceURL.lastPathComponent,
                        duration: duration,
                        startTime: 0,
                        endTime: duration,
                        sourceKind: .files
                    )
                    segments.append(segment)

                    if self.activeImportToken == token {
                        self.segmentProgress = 1.0
                        self.overallProgress = Double(index + 1) / Double(urls.count)
                    }
                }

                if self.activeImportToken == token {
                    self.statusMessage = IOSLocalization.t("ios_common_done")
                }
                return segments
            } catch {
                for url in copiedURLs {
                    try? FileManager.default.removeItem(at: url)
                }
                throw error
            }
        }

        activeTask = task
        defer {
            if activeImportToken == token {
                activeTask = nil
                activeImportToken = nil
                isImporting = false
            }
        }

        do {
            return try await task.value
        } catch {
            if activeImportToken == token {
                if case IOSImportError.cancelled = error {
                    errorMessage = nil
                } else {
                    errorMessage = error.localizedDescription
                }
            }
            throw error
        }
    }

    func cancelImport() {
        isCancelled = true
        activeImportToken = nil
        activeTask?.cancel()
        activeTask = nil
        isImporting = false
    }

    func importCacheSizeBytes() -> Int64 {
        let dir = IOSAppPaths.importsDirectory
        guard let enumerator = FileManager.default.enumerator(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }

    @discardableResult
    func clearImportCache() throws -> Int64 {
        let freed = importCacheSizeBytes()
        let dir = IOSAppPaths.importsDirectory
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return freed
    }

    // MARK: - Private Helpers

    private nonisolated static func copySecurityScopedFile(from sourceURL: URL) throws -> URL {
        let hasSecurityScope = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if hasSecurityScope {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let isReachable = (try? sourceURL.checkResourceIsReachable()) ?? FileManager.default.fileExists(atPath: sourceURL.path)
        guard isReachable else {
            throw IOSImportError.securityScopedAccessDenied(sourceURL.lastPathComponent)
        }

        let ext = sourceURL.pathExtension.isEmpty ? "mov" : sourceURL.pathExtension
        let destURL = IOSAppPaths.importsDirectory
            .appendingPathComponent("\(UUID().uuidString).\(ext)", isDirectory: false)
        try? FileManager.default.removeItem(at: destURL)
        do {
            try FileManager.default.copyItem(at: sourceURL, to: destURL)
            return destURL
        } catch {
            if isICloudOrNetworkError(error) {
                throw IOSImportError.iCloudDownloadFailed(error.localizedDescription)
            }
            throw IOSImportError.copyFailed(error.localizedDescription)
        }
    }

    private nonisolated static func inspectVideoDuration(at url: URL) async throws -> TimeInterval {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard !tracks.isEmpty else {
            throw IOSImportError.unreadableVideo(url.lastPathComponent)
        }
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else {
            throw IOSImportError.unreadableVideo(url.lastPathComponent)
        }
        return duration
    }

    private static func resolvedPhotosDisplayName(item: PhotosPickerItem, fallbackURL: URL, index: Int) -> String {
        let ext = fallbackURL.pathExtension.isEmpty ? "mov" : fallbackURL.pathExtension
        if let identifier = item.itemIdentifier, !identifier.isEmpty {
            let clean = identifier.split(separator: "/").first.map(String.init) ?? identifier
            return "Clip_\(clean.prefix(8)).\(ext)"
        }
        return "Video_\(index + 1).\(ext)"
    }

    private nonisolated static func isICloudOrNetworkError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == "PHPhotosErrorDomain" || nsError.domain == "CloudPhotoLibraryErrorDomain" || nsError.domain == NSURLErrorDomain {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isICloudOrNetworkError(underlying)
        }
        let desc = nsError.localizedDescription.lowercased()
        return desc.contains("icloud") || desc.contains("network") || desc.contains("offline")
    }
}
#endif
