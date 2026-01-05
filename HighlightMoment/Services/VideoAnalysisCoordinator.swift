//
//  VideoAnalysisCoordinator.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

// Services/VideoAnalysisCoordinator.swift
import Foundation
import AVFoundation
import CoreML
import UIKit
class VideoAnalysisCoordinator: NSObject {
    
    // Callbacks
    var onLog: ((String) -> Void)?
    var onProgress: ((Double) -> Void)?
    var onGoalClipCreated: ((URL) -> Void)?
    var onCompletion: (() -> Void)?
    
    // Sub-Services
    private let inferenceService: InferenceService
    private let logicService: BasketballLogicService
    private let clipService: VideoClipService
    
    // State
    private let config: DetectorConfig
    private var isRunning = false
    private var shotCount = 0
    private let exportGroup = DispatchGroup() // 保持对剪辑任务的追踪
    
    init(config: DetectorConfig, model: MLModel) {
        self.config = config
        self.inferenceService = InferenceService(model: model)
        self.logicService = BasketballLogicService(config: config)
        self.clipService = VideoClipService()
    }
    
    func stop() {
        self.isRunning = false
    }
    
    func startAnalysis(videoURL: URL) {
        self.isRunning = true
        onLog?("🎬 开始分析: \(videoURL.lastPathComponent)")
        
        // 1. 准备读取器
        let asset = AVAsset(url: videoURL)
        guard let reader = try? AVAssetReader(asset: asset),
              let track = asset.tracks(withMediaType: .video).first else {
            onLog?("❌ 无法读取视频流")
            return
        }
        
        // 获取方向
        let orientation = getOrientation(from: track)
        
        let outputSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        reader.add(readerOutput)
        reader.startReading()
        
        var frameIndex = 0
        let totalDuration = asset.duration.seconds
        
        // 2. 主循环
        while let sampleBuffer = readerOutput.copyNextSampleBuffer() {
            if !isRunning { break }
            
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }
            let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
            
            // 跳帧逻辑: 询问逻辑服务是否已经校准
            if logicService.isCalibrated && frameIndex % config.frameSkip != 0 {
                frameIndex += 1; continue
            }
            
            // A. 调用推理服务
            let observations = inferenceService.performInference(pixelBuffer: pixelBuffer, orientation: orientation)
            
            // B. 调用逻辑服务
            if let event = logicService.processFrame(observations: observations, timestamp: timestamp) {
                handleEvent(event, videoURL: videoURL)
            }
            
            frameIndex += 1
            if frameIndex % 30 == 0 { onProgress?(timestamp / totalDuration) }
        }
        
        onLog?("⏳ 等待剪辑任务完成...")
        exportGroup.wait()
        onLog?("✅ 分析流程结束")
        onProgress?(1.0)
        onCompletion?()
    }
    
    // 处理业务事件
    private func handleEvent(_ event: AnalysisEvent, videoURL: URL) {
        switch event {
        case .calibrating(let current, let target):
            if current % 5 == 0 { onLog?("🟢 校准中: \(current)/\(target)") }
            
        case .calibrated(let box):
            onLog?("✅ 篮筐锁定: \(box)")
            
        case .goalDetected(let timestamp):
            self.shotCount += 1
            onLog?("🏀 [进球!] 时间: \(String(format: "%.2f", timestamp))s")
            
            // C. 调用剪辑服务
            exportGroup.enter()
            clipService.exportClip(from: videoURL, at: timestamp, index: shotCount) { [weak self] url, error in
                if let url = url {
                    self?.onGoalClipCreated?(url)
                } else if let error = error {
                    self?.onLog?("❌ 剪辑失败: \(error)")
                }
                self?.exportGroup.leave()
            }
        }
    }
    
    private func getOrientation(from track: AVAssetTrack) -> CGImagePropertyOrientation {
        let t = track.preferredTransform
        if t.a == 0 && t.b == 1.0 && t.c == -1.0 { return .right }
        if t.a == 0 && t.b == -1.0 && t.c == 1.0 { return .left }
        if t.a == 1.0 && t.b == 0 && t.c == 0 { return .up }
        if t.a == -1.0 && t.b == 0 && t.c == 0 { return .down }
        return .up
    }
}
