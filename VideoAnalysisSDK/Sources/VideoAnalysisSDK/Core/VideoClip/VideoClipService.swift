//
//  VideoClipService.swift
//  VideoAnalysisSDK
//
//  视频剪辑服务实现

import Foundation
import AVFoundation

/// 视频剪辑服务实现
public final class VideoClipService: VideoClipServiceProtocol {
    
    private let config: VideoClipConfig
    private let outputDirectory: URL
    private let exportSemaphore: DispatchSemaphore
    private var activeSessions: [AVAssetExportSession] = []
    private var assetCache: [URL: AVURLAsset] = [:]
    private let sessionsLock = NSLock()
    
    public init(config: VideoClipConfig = .default) {
        self.config = config
        self.exportSemaphore = DispatchSemaphore(value: config.maxConcurrentExports)
        
        // 确定输出目录
        if let customDir = config.outputDirectory {
            self.outputDirectory = customDir
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            let baseDir = docs.appendingPathComponent("VideoClips")
            
            if let sessionName = config.sessionName {
                self.outputDirectory = baseDir.appendingPathComponent(sessionName)
            } else {
                let dateFormatter = DateFormatter()
                dateFormatter.dateFormat = "yyyyMMdd_HHmmss"
                let timestamp = dateFormatter.string(from: Date())
                self.outputDirectory = baseDir.appendingPathComponent("Session_\(timestamp)")
            }
        }
        
        // 创建输出目录
        try? FileManager.default.createDirectory(
            at: outputDirectory,
            withIntermediateDirectories: true
        )
    }
    
    public func exportClip(
        from sourceURL: URL,
        at timestamp: TimeInterval,
        index: Int,
        completion: @escaping (Result<ClipResult, Error>) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            self.exportSemaphore.wait()
            
            autoreleasepool {
                self.performExport(
                    from: sourceURL,
                    at: timestamp,
                    index: index,
                    completion: { result in
                        self.exportSemaphore.signal()
                        completion(result)
                    }
                )
            }
        }
    }
    
    public func cancelAll() {
        sessionsLock.lock()
        let sessions = activeSessions
        activeSessions.removeAll()
        assetCache.removeAll()
        sessionsLock.unlock()

        sessions.forEach { $0.cancelExport() }
    }

    // MARK: - 私有方法

    private func sharedAsset(for url: URL) -> AVURLAsset {
        let key = url.standardizedFileURL
        sessionsLock.lock()
        defer { sessionsLock.unlock() }
        if let existing = assetCache[key] {
            return existing
        }
        let created = AVURLAsset(url: key, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        assetCache[key] = created
        return created
    }

    private func performExport(
        from sourceURL: URL,
        at timestamp: TimeInterval,
        index: Int,
        completion: @escaping (Result<ClipResult, Error>) -> Void
    ) {
        let asset = sharedAsset(for: sourceURL)

        let videoDuration = asset.duration.seconds
        let start = max(0, timestamp - config.leadTime)
        let end = min(videoDuration, timestamp + config.trailTime)
        let duration = end - start

        guard duration > 0 else {
            completion(.failure(VideoAnalysisError.invalidTimeRange))
            return
        }

        let filename = config.includeTimestampInFilename
            ? "clip_\(index)_\(Int(timestamp))s.mp4"
            : "clip_\(index).mp4"
        let outputURL = outputDirectory.appendingPathComponent(filename)
        try? FileManager.default.removeItem(at: outputURL)

        let clipTimeRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 600),
            duration: CMTime(seconds: duration, preferredTimescale: 600)
        )

        // 统一使用 Passthrough 无损直通秒切！即使开启 rotate180 也仅修改 MP4 轨道 preferredTransform 矩阵，免去 4K 逐帧重编码
        let exportSession: AVAssetExportSession?
        if config.rotate180, let srcVideoTrack = asset.tracks(withMediaType: .video).first {
            let composition = AVMutableComposition()
            if let compVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try? compVideo.insertTimeRange(clipTimeRange, of: srcVideoTrack, at: .zero)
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
                try? compAudio.insertTimeRange(clipTimeRange, of: srcAudioTrack, at: .zero)
            }
            exportSession = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)
                ?? AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)
        } else {
            let s = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough)
            s?.timeRange = clipTimeRange
            exportSession = s
        }

        guard let session = exportSession else {
            completion(.failure(VideoAnalysisError.exportFailed(
                VideoAnalysisLocalization.string("video_clip.error.create_export_session_failed", default: "Unable to create export session")
            )))
            return
        }

        // 添加到活动会话列表
        sessionsLock.lock()
        activeSessions.append(session)
        sessionsLock.unlock()

        session.outputURL = outputURL
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true

        // 设置超时（通过 activeSessions 引用取消，避免闭包跨隔离捕获非 Sendable 对象警告）
        let sessionID = ObjectIdentifier(session)
        let timeoutWorkItem = DispatchWorkItem { [weak self] in
            self?.cancelSession(withID: sessionID)
        }
        DispatchQueue.global(qos: .background).asyncAfter(
            deadline: .now() + config.exportTimeout,
            execute: timeoutWorkItem
        )

        session.exportAsynchronously { [weak self] in
            timeoutWorkItem.cancel()

            let finalState = self?.takeFinishedSessionState(withID: sessionID)
            let status = finalState?.status ?? .completed
            let sessionError = finalState?.error
            let leadUsed = timestamp - start
            let trailUsed = end - timestamp
            let isRotated = self?.config.rotate180 ?? false

            DispatchQueue.main.async {
                switch status {
                case .completed:
                    do {
                        let attributes = try FileManager.default.attributesOfItem(atPath: outputURL.path)
                        let fileSize = attributes[.size] as? Int64 ?? 0
                        let result = ClipResult(
                            url: outputURL,
                            index: index,
                            timestamp: timestamp,
                            duration: duration,
                            fileSize: fileSize,
                            sourceVideoURL: sourceURL,
                            leadTime: leadUsed,
                            trailTime: trailUsed,
                            rimBox: nil,
                            rotate180: isRotated
                        )
                        completion(.success(result))
                    } catch {
                        completion(.failure(error))
                    }

                case .failed:
                    let error = sessionError ?? VideoAnalysisError.exportFailed(
                        VideoAnalysisLocalization.string("video_analysis.error.unknown_reason", default: "Unknown error")
                    )
                    completion(.failure(error))

                case .cancelled:
                    completion(.failure(VideoAnalysisError.cancelled))

                default:
                    completion(.failure(VideoAnalysisError.unknown(
                        VideoAnalysisLocalization.string("video_clip.error.unexpected_export_status", default: "Unexpected export status")
                    )))
                }
            }
        }
    }

    private func cancelSession(withID id: ObjectIdentifier) {
        sessionsLock.lock()
        let match = activeSessions.first { ObjectIdentifier($0) == id }
        sessionsLock.unlock()
        match?.cancelExport()
    }

    private func takeFinishedSessionState(withID id: ObjectIdentifier) -> (status: AVAssetExportSession.Status, error: Error?)? {
        sessionsLock.lock()
        defer { sessionsLock.unlock() }
        guard let idx = activeSessions.firstIndex(where: { ObjectIdentifier($0) == id }) else {
            return nil
        }
        let finished = activeSessions.remove(at: idx)
        return (finished.status, finished.error)
    }
}
