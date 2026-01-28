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
struct HighlightClip: Identifiable {
    let id = UUID()
    let title: String
    let videoURL: URL
    let thumbnail: PlatformImage?
    let duration: TimeInterval
    let timestamp: Date
    let goalsCount: Int
}

class ClipManager: ObservableObject {
    static let shared = ClipManager()
    
    @Published var clips: [HighlightClip] = []
    
    private let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
    private let clipsDirectoryName = "HighlightClips"
    
    private var clipsDirectory: URL {
        return documentsPath.appendingPathComponent(clipsDirectoryName)
    }
    
    private init() {
        createClipsDirectoryIfNeeded()
        loadExistingClips()
    }
    
    // MARK: - 目录管理
    private func createClipsDirectoryIfNeeded() {
        if !FileManager.default.fileExists(atPath: clipsDirectory.path) {
            try? FileManager.default.createDirectory(at: clipsDirectory, withIntermediateDirectories: true)
            print("📁 已创建集锦目录: \(clipsDirectory.path)")
        }
    }
    
    // MARK: - 剪辑管理
    func addClip(videoURL: URL, title: String = "", goalsCount: Int = 1) {
        Task { @MainActor in
            let duration = await getVideoDuration(from: videoURL)
            let thumbnail = await generateThumbnail(for: videoURL)
            
            let newClip = HighlightClip(
                title: title.isEmpty ? "Highlight \(clips.count + 1)" : title,
                videoURL: videoURL,
                thumbnail: thumbnail,
                duration: duration,
                timestamp: Date(),
                goalsCount: goalsCount
            )
            
            clips.insert(newClip, at: 0) // 最新的在前面
            print("✅ 新增集锦: \(newClip.title), 时长: \(String(format: "%.2f", duration))s")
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
    private func getVideoDuration(from url: URL) async -> TimeInterval {
        await withCheckedContinuation { continuation in
            Task.detached {
                let asset = AVAsset(url: url)
                let duration = asset.duration.seconds
                await MainActor.run {
                    continuation.resume(returning: duration)
                }
            }
        }
    }
    
    func generateThumbnail(for videoURL: URL) async -> PlatformImage? {
        await withCheckedContinuation { continuation in
            Task.detached {
                do {
                    let asset = AVAsset(url: videoURL)
                    let generator = AVAssetImageGenerator(asset: asset)
                    generator.appliesPreferredTrackTransform = true
                    
                    // 取视频中间位置的缩略图
                    let time = CMTime(seconds: min(asset.duration.seconds / 2, 1.0), preferredTimescale: 600)
                    
                    let imageRef = try generator.copyCGImage(at: time, actualTime: nil)
                    
                    #if os(macOS)
                    let thumbnail = NSImage(cgImage: imageRef, size: CGSize(width: imageRef.width, height: imageRef.height))
                    #else
                    let thumbnail = UIImage(cgImage: imageRef)
                    #endif
                    
                    await MainActor.run {
                        continuation.resume(returning: thumbnail)
                    }
                } catch {
                    print("⚠️ 生成缩略图失败: \(error)")
                    await MainActor.run {
                        continuation.resume(returning: nil)
                    }
                }
            }
        }
    }
    
    // MARK: - 数据持久化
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
        
        // 为每个视频文件创建Clip对象 - 使用批量处理提升性能
        Task { @MainActor in
            var newClips: [HighlightClip] = []
            
            for videoURL in videoFiles {
                let duration = await getVideoDuration(from: videoURL)
                // 仅在需要时生成缩略图，或使用预生成的缩略图
                let thumbnail = await generateThumbnail(for: videoURL)
                
                // 尝试从文件名解析进球数
                let fileName = videoURL.deletingPathExtension().lastPathComponent
                let goalsCount = extractGoalsCount(from: fileName)
                
                let clip = HighlightClip(
                    title: extractTitle(from: fileName),
                    videoURL: videoURL,
                    thumbnail: thumbnail,
                    duration: duration,
                    timestamp: Date(), // 实际时间可以从资源值获取
                    goalsCount: goalsCount
                )
                
                newClips.append(clip)
            }
            
            // 批量更新，减少UI刷新次数
            clips = newClips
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