//
//  ClipManager.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

import Foundation
import UIKit
import AVFoundation

class ClipManager: ObservableObject {
    static let shared = ClipManager()
    
    @Published var clips: [VideoClip] = []
    
    // 🔒 1. 增加加载锁，防止重复触发
    private var isLoading = false
    private let folderName = "HighlightClips"
    
    struct VideoClip: Identifiable, Equatable {
        let id = UUID()
        let url: URL
        let creationDate: Date
        var thumbnail: UIImage?
        
        var title: String {
            return url.lastPathComponent
        }
        
        static func == (lhs: VideoClip, rhs: VideoClip) -> Bool {
            return lhs.url == rhs.url
        }
    }
    
    init() {
        // 启动时加载一次即可
        loadClips()
    }
    
    private func getDirectory() -> URL? {
        guard let docDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        return docDir.appendingPathComponent(folderName)
    }
    
    func loadClips() {
        // 🔒 2. 如果正在加载，直接返回，别凑热闹
        if isLoading { return }
        
        guard let dir = getDirectory() else { return }
        if !FileManager.default.fileExists(atPath: dir.path) { return }
        
        isLoading = true
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            do {
                let fileURLs = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles)
                let videoURLs = fileURLs.filter { $0.pathExtension.lowercased() == "mp4" }
                
                // 🔒 3. 简单对比：如果文件数量没变，大概率不需要重新生成缩略图 (轻量级缓存策略)
                // 注意：这里是在后台线程判断，不卡 UI
                if videoURLs.count == self.clips.count {
                    // 这里可以做得更细致，比如对比文件名，但数量对比最快
                    self.finishLoading()
                    return
                }
                
                let sortedURLs = videoURLs.sorted { url1, url2 in
                    let date1 = (try? url1.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date.distantPast
                    let date2 = (try? url2.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date.distantPast
                    return date1 > date2
                }
                
                var newClips: [VideoClip] = []
                
                for url in sortedURLs {
                    if self.isFileReady(at: url) {
                        let date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
                        // 生成缩略图比较耗时
                        let thumb = self.generateThumbnail(for: url)
                        newClips.append(VideoClip(url: url, creationDate: date, thumbnail: thumb))
                    }
                }
                
                DispatchQueue.main.async {
                    self.clips = newClips
                    self.isLoading = false
                }
            } catch {
                print("❌ 读取视频列表失败: \(error)")
                self.finishLoading()
            }
        }
    }
    
    private func finishLoading() {
        DispatchQueue.main.async { self.isLoading = false }
    }
    
    /// 检查文件是否准备就绪
    /// - Parameter url: 文件 URL
    /// - Returns: 文件是否准备就绪
    private func isFileReady(at url: URL) -> Bool {
        do {
            // 检查文件是否存在
            if !FileManager.default.fileExists(atPath: url.path) {
                print("❌ 文件不存在: \(url.lastPathComponent)")
                return false
            }
            
            // 检查文件大小
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let size = attributes[.size] as? Int64 else {
                print("❌ 无法获取文件大小: \(url.lastPathComponent)")
                return false
            }
            
            // 文件大小必须大于0
            if size <= 0 {
                print("❌ 文件大小为0: \(url.lastPathComponent)")
                return false
            }
            
            // 检查文件是否为有效的视频文件
            let asset = AVAsset(url: url)
            let tracks = asset.tracks(withMediaType: .video)
            if tracks.isEmpty {
                print("❌ 不是有效的视频文件: \(url.lastPathComponent)")
                return false
            }
            
            // 检查视频时长
            let duration = asset.duration.seconds
            if duration <= 0 {
                print("❌ 视频时长为0: \(url.lastPathComponent)")
                return false
            }
            
            return true
        } catch {
            print("❌ 文件检查失败: \(error) - \(url.lastPathComponent)")
            return false
        }
    }

    /// 生成视频缩略图
    /// - Parameter url: 视频文件 URL
    /// - Returns: 生成的缩略图或 nil
    private func generateThumbnail(for url: URL) -> UIImage? {
        let asset = AVAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        
        // 配置生成器
        generator.appliesPreferredTrackTransform = true // 应用视频的自然方向
        generator.maximumSize = CGSize(width: 300, height: 169) // 限制缩略图大小
        generator.requestedTimeToleranceBefore = .zero // 精确到指定时间点
        generator.requestedTimeToleranceAfter = .zero
        generator.apertureMode = AVAssetImageGenerator.ApertureMode.encodedPixels // 使用编码像素，避免元数据
        
        // 尝试在视频中间位置生成缩略图
        let time = CMTime(seconds: min(asset.duration.seconds / 2, 1.0), preferredTimescale: 600)
        
        do {
            let imageRef = try generator.copyCGImage(at: time, actualTime: nil)
            let thumbnail = UIImage(cgImage: imageRef)
            
            // 进一步优化：将图像转换为JPEG数据，然后再转换回UIImage，确保移除所有元数据
            // 这是最彻底的方法，可以确保生成的图像不会包含任何可能触发VisionKit的元数据
            if let jpegData = thumbnail.jpegData(compressionQuality: 0.8),
               let processedThumbnail = UIImage(data: jpegData) {
                
                // 再次绘制图像，确保完全清除任何剩余的元数据
                UIGraphicsBeginImageContextWithOptions(processedThumbnail.size, false, processedThumbnail.scale)
                processedThumbnail.draw(in: CGRect(origin: .zero, size: processedThumbnail.size))
                let finalThumbnail = UIGraphicsGetImageFromCurrentImageContext()
                UIGraphicsEndImageContext()
                
                return finalThumbnail
            } else {
                // 如果JPEG转换失败，使用原始的重新绘制方法
                UIGraphicsBeginImageContextWithOptions(thumbnail.size, false, thumbnail.scale)
                thumbnail.draw(in: CGRect(origin: .zero, size: thumbnail.size))
                let processedThumbnail = UIGraphicsGetImageFromCurrentImageContext()
                UIGraphicsEndImageContext()
                
                return processedThumbnail
            }
        } catch {
            print("❌ 生成缩略图失败: \(error) - \(url.lastPathComponent)")
            // 返回一个默认图像而不是nil，避免UI问题
            UIGraphicsBeginImageContext(CGSize(width: 300, height: 169))
            let defaultImage = UIGraphicsGetImageFromCurrentImageContext()
            UIGraphicsEndImageContext()
            return defaultImage
        }
    }
}
