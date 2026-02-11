//
//  ClipManager.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

import Foundation
import AVFoundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif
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

// MARK: - 数据模型
struct HighlightClip: Identifiable, Equatable {
    let id: UUID
    let title: String
    let videoURL: URL
    let thumbnail: PlatformImage?
    let duration: TimeInterval
    let timestamp: Date
    let goalsCount: Int
    
    // 自定义 Equatable 实现，忽略 id，因为 id 是随机生成的
    // 同时也需要处理 PlatformImage 的比较，因为 UIImage/NSImage 默认不遵循 Equatable
    static func == (lhs: HighlightClip, rhs: HighlightClip) -> Bool {
        return lhs.videoURL == rhs.videoURL &&
               lhs.title == rhs.title &&
               lhs.goalsCount == rhs.goalsCount &&
               lhs.duration == rhs.duration &&
               lhs.timestamp == rhs.timestamp
    }
    
    init(id: UUID = UUID(), title: String, videoURL: URL, thumbnail: PlatformImage?, duration: TimeInterval, timestamp: Date, goalsCount: Int) {
        self.id = id
        self.title = title
        self.videoURL = videoURL
        self.thumbnail = thumbnail
        self.duration = duration
        self.timestamp = timestamp
        self.goalsCount = goalsCount
    }
}

class ClipManager: ObservableObject {
    static let shared = ClipManager()
    
    @Published var clips: [HighlightClip] = []
    
    private let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
    private let clipsDirectoryName = "HighlightClips"
    
    var clipsDirectory: URL {
        return documentsPath.appendingPathComponent(clipsDirectoryName)
    }
    
    /// 在 Finder 中打开集锦目录
    func openClipsDirectory() {
        #if os(macOS)
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: clipsDirectory.path)
        #endif
    }
    
    private init() {
        createClipsDirectoryIfNeeded()
        reloadClips()
    }
    
    // MARK: - 目录管理
    private func createClipsDirectoryIfNeeded() {
        if !FileManager.default.fileExists(atPath: clipsDirectory.path) {
            try? FileManager.default.createDirectory(at: clipsDirectory, withIntermediateDirectories: true)
            print("📁 已创建集锦目录: \(clipsDirectory.path)")
        }
    }
    
    // MARK: - 剪辑管理
    
    /// 重新加载所有剪辑
    func reloadClips() {
        loadExistingClips()
    }
    
    /// 添加新剪辑到列表
    /// - Parameters:
    ///   - videoURL: 视频文件 URL
    ///   - title: 剪辑标题（可选）
    ///   - goalsCount: 进球数量
    func addClip(videoURL: URL, title: String = "", goalsCount: Int = 1) {
        Task { @MainActor in
            // 内存优化：在后台线程获取视频信息，避免阻塞主线程
            let duration = await getVideoDuration(from: videoURL)
            
            // 内存优化：延迟生成缩略图，只在需要显示时才生成
            // 这里先传 nil，在 UI 需要时再异步加载
            let newClip = HighlightClip(
                title: title.isEmpty ? "Highlight \(clips.count + 1)" : title,
                videoURL: videoURL,
                thumbnail: nil, // 延迟加载缩略图
                duration: duration,
                timestamp: Date(),
                goalsCount: goalsCount
            )
            
            clips.insert(newClip, at: 0) // 最新的在前面
            print("✅ 新增集锦: \(newClip.title), 时长: \(String(format: "%.2f", duration))s")
            
            updateThumbnail(for: videoURL)
        }
    }
    
    func removeClip(_ clip: HighlightClip) {
        if let index = clips.firstIndex(where: { $0.id == clip.id }) {
            clips.remove(at: index)
            
            // 同时删除文件
            Task {
                try? await deleteFile(at: clip.videoURL)
            }
            
            print("🗑️ 删除集锦: \(clip.title)")
        }
    }
    
    func removeAllClips() {
        let urlsToDelete = clips.map { $0.videoURL }
        clips.removeAll()
        
        Task {
            for url in urlsToDelete {
                try? await deleteFile(at: url)
            }
        }
        
        print("🗑️ 删除所有集锦")
    }
    
    // MARK: - 文件操作
    private func deleteFile(at url: URL) async throws {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .background).async {
                do {
                    try FileManager.default.removeItem(at: url)
                    print("🗑️ 已删除文件: \(url.lastPathComponent)")
                    continuation.resume()
                } catch {
                    print("❌ 删除文件失败: \(error)")
                    continuation.resume(throwing: error)
                }
            }
        }
    }
    
    // MARK: - 视频处理
    
    /// 获取视频时长
    /// - Parameter url: 视频文件 URL
    /// - Returns: 视频时长（秒）
    private func getVideoDuration(from url: URL) async -> TimeInterval {
        await withCheckedContinuation { continuation in
            Task.detached {
                // 内存优化：在 autoreleasepool 中处理 AVAsset
                autoreleasepool {
                    let asset = AVAsset(url: url)
                    let duration = asset.duration.seconds
                    continuation.resume(returning: duration)
                }
            }
        }
    }
    
    /// 生成视频缩略图
    /// - Parameter videoURL: 视频文件 URL
    /// - Returns: 缩略图图片（可选）
    func generateThumbnail(for videoURL: URL) async -> PlatformImage? {
        await withCheckedContinuation { continuation in
            Task.detached {
                // 内存优化：在 autoreleasepool 中处理缩略图生成
                autoreleasepool {
                    do {
                        let asset = AVAsset(url: videoURL)
                        let generator = AVAssetImageGenerator(asset: asset)
                        generator.appliesPreferredTrackTransform = true
                        
                        // 内存优化：降低缩略图质量，减少内存占用
                        generator.maximumSize = CGSize(width: 320, height: 180) // 限制缩略图大小
                        
                        // 取视频中间位置的缩略图
                        let time = CMTime(seconds: min(asset.duration.seconds / 2, 1.0), preferredTimescale: 600)
                        
                        let imageRef = try generator.copyCGImage(at: time, actualTime: nil)
                        
                        #if os(macOS)
                        let thumbnail = NSImage(cgImage: imageRef, size: CGSize(width: imageRef.width, height: imageRef.height))
                        #else
                        let thumbnail = UIImage(cgImage: imageRef)
                        #endif
                        
                        continuation.resume(returning: thumbnail)
                    } catch {
                        print("⚠️ 生成缩略图失败: \(error)")
                        continuation.resume(returning: nil)
                    }
                }
            }
        }
    }

    private func generateThumbnailWithRetry(for videoURL: URL, maxRetries: Int) async -> PlatformImage? {
        var attempt = 0
        
        while attempt <= maxRetries {
            if let thumbnail = await generateThumbnail(for: videoURL) {
                return thumbnail
            }
            
            attempt += 1
            if attempt <= maxRetries {
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
        
        return nil
    }
    
    private func updateThumbnail(for videoURL: URL) {
        Task.detached(priority: .background) { [weak self] in
            guard let self = self else { return }
            
            if let thumbnail = await self.generateThumbnailWithRetry(for: videoURL, maxRetries: 2) {
                await MainActor.run {
                    if let index = self.clips.firstIndex(where: { $0.videoURL == videoURL }) {
                        let updatedClip = self.clips[index]
                        let newClipWithThumbnail = HighlightClip(
                            id: updatedClip.id,
                            title: updatedClip.title,
                            videoURL: updatedClip.videoURL,
                            thumbnail: thumbnail,
                            duration: updatedClip.duration,
                            timestamp: updatedClip.timestamp,
                            goalsCount: updatedClip.goalsCount
                        )
                        self.clips[index] = newClipWithThumbnail
                    }
                }
            }
        }
    }
    
    // MARK: - 数据持久化
    
    /// 从文件系统加载现有剪辑
    private func loadExistingClips() {
        // 从文件系统加载现有集锦
        guard let enumerator = FileManager.default.enumerator(at: clipsDirectory,
                                                             includingPropertiesForKeys: [.creationDateKey, .fileSizeKey],
                                                             options: [.skipsHiddenFiles]) else {
            return
        }
        
        var videoFiles: [URL] = []
        for case let fileURL as URL in enumerator {
            if fileURL.pathExtension.lowercased() == "mp4" {
                videoFiles.append(fileURL)
            }
        }
        
        // 按创建时间排序（最新的在前）
        videoFiles.sort { url1, url2 in
            guard let date1 = try? url1.resourceValues(forKeys: [.creationDateKey]).creationDate,
                  let date2 = try? url2.resourceValues(forKeys: [.creationDateKey]).creationDate else {
                return url1.lastPathComponent > url2.lastPathComponent
            }
            return date1 > date2
        }
        
        // 内存优化：批量处理，先加载基本信息，延迟加载缩略图
        Task { @MainActor in
            var loadedClips: [HighlightClip] = []
            
            // 限制一次性加载的数量，避免内存爆炸
            let maxClipsToLoad = min(videoFiles.count, 50) // 最多加载50个
            let filesToLoad = Array(videoFiles.prefix(maxClipsToLoad))
            
            // 使用 TaskGroup 并发获取每个视频的信息
            await withTaskGroup(of: HighlightClip?.self) { group in
                for videoURL in filesToLoad {
                    group.addTask {
                        // 在后台线程获取时长等信息
                        let duration = await self.getVideoDuration(from: videoURL)
                        
                        // 尝试从文件名解析进球数
                        let fileName = videoURL.deletingPathExtension().lastPathComponent
                        let goalsCount = self.extractGoalsCount(from: fileName)
                        
                        // 获取创建时间
                        let creationDate = (try? videoURL.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
                        
                        // 先不加载缩略图，延迟到需要显示时再加载
                        return HighlightClip(
                            title: self.extractTitle(from: fileName),
                            videoURL: videoURL,
                            thumbnail: nil, // 延迟加载
                            duration: duration,
                            timestamp: creationDate,
                            goalsCount: goalsCount
                        )
                    }
                }
                
                // 收集结果
                for await clip in group {
                    if let clip = clip {
                        loadedClips.append(clip)
                    }
                }
            }
            
            // 重新按时间排序（因为并行执行可能打乱顺序）
            loadedClips.sort { $0.timestamp > $1.timestamp }
            
            // 更新 UI
            self.clips = loadedClips
            
            for clip in loadedClips {
                if clip.thumbnail == nil {
                    self.updateThumbnail(for: clip.videoURL)
                }
            }
            
            print("📚 已加载 \(loadedClips.count) 个剪辑（共 \(videoFiles.count) 个文件）")
        }
    }
    
    private func extractGoalsCount(from fileName: String) -> Int {
        // 从文件名中提取进球数，例如 "goal_3_120s.mp4" 中的 3
        let components = fileName.components(separatedBy: "_")
        if components.count >= 2,
           let goals = Int(components[1]) {
            return goals
        }
        return 1
    }
    
    private func extractTitle(from fileName: String) -> String {
        // 从文件名生成标题
        return "Highlight \(fileName)"
    }
    
    // MARK: - 导出功能
    func exportAllClips(to destinationURL: URL) async throws {
        try await withCheckedThrowingContinuation { continuation in
            Task.detached {
                do {
                    // 创建导出目录
                    if !FileManager.default.fileExists(atPath: destinationURL.path) {
                        try FileManager.default.createDirectory(at: destinationURL, withIntermediateDirectories: true)
                    }
                    
                    // 复制所有视频文件
                    for (index, clip) in self.clips.enumerated() {
                        let destinationFileURL = destinationURL.appendingPathComponent(
                            "highlight_\(index + 1)_\(clip.title.replacingOccurrences(of: "/", with: "_")).mp4"
                        )
                        
                        try FileManager.default.copyItem(at: clip.videoURL, to: destinationFileURL)
                    }
                    
                    await MainActor.run {
                        continuation.resume()
                    }
                } catch {
                    await MainActor.run {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }
}
