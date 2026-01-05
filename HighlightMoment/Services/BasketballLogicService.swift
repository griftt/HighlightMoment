//
//  BasketballLogicService.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

// Services/BasketballLogicService.swift
import Vision
import Foundation
import UIKit
class BasketballLogicService {
    private let config: DetectorConfig
    
    // 状态
    private(set) var isCalibrated = false
    private var calibrationBuffer: [CGRect] = []
    private var rimBox: CGRect?
    private var highLine: CGFloat = 0.0
    private var goalZone: CGRect?
    
    private var lastInteractionTs: TimeInterval = -10.0
    private var lastShotTs: TimeInterval = -10.0
    
    // 常量标签
    private let rimLabels = ["rim", "1", "hoop", "basket", "class_1"]
    private let ballLabels = ["ball", "0", "basketball", "sport ball", "class_0"]
    
    init(config: DetectorConfig) {
        self.config = config
    }
    
    /// 处理每一帧的检测结果，返回发生的事件（如果有）
    func processFrame(observations: [VNRecognizedObjectObservation], timestamp: TimeInterval) -> AnalysisEvent? {
        if !isCalibrated {
            return processCalibration(observations: observations)
        } else {
            return processGameLogic(observations: observations, timestamp: timestamp)
        }
    }
    
    // MARK: - Internal Logic
    
    private func processCalibration(observations: [VNRecognizedObjectObservation]) -> AnalysisEvent? {
        let rims = observations.filter { $0.confidence > config.confThresRim }
                               .filter { obs in
                                   guard !obs.labels.isEmpty else { return false }
                                   return rimLabels.contains(obs.labels[0].identifier.lowercased())
                               }
        
        if let bestRim = rims.max(by: { $0.confidence < $1.confidence }) {
            calibrationBuffer.append(bestRim.boundingBox)
            
            // 每5帧返回一次进度事件
            if calibrationBuffer.count % 5 == 0 && calibrationBuffer.count < 30 {
                return .calibrating(currentSamples: calibrationBuffer.count, targetSamples: 30)
            }
        }
        
        if calibrationBuffer.count >= 30 {
            finalizeCalibration()
            return .calibrated(box: self.rimBox ?? .zero)
        }
        
        return nil
    }
    
    private func finalizeCalibration() {
        let count = CGFloat(calibrationBuffer.count)
        let avgX = calibrationBuffer.map{$0.origin.x}.reduce(0, +) / count
        let avgY = calibrationBuffer.map{$0.origin.y}.reduce(0, +) / count
        let avgW = calibrationBuffer.map{$0.size.width}.reduce(0, +) / count
        let avgH = calibrationBuffer.map{$0.size.height}.reduce(0, +) / count
        
        let lockedBox = CGRect(x: avgX, y: avgY, width: avgW, height: avgH)
        self.rimBox = lockedBox
        self.highLine = lockedBox.maxY
        let goalOffset = 0.15
        self.goalZone = CGRect(x: lockedBox.minX - 0.05, y: lockedBox.minY - goalOffset, width: lockedBox.width + 0.1, height: goalOffset)
        
        self.isCalibrated = true
    }
    
    private func processGameLogic(observations: [VNRecognizedObjectObservation], timestamp: TimeInterval) -> AnalysisEvent? {
        if timestamp - lastShotTs < 3.0 { return nil } // Cooldown
        
        let balls = observations.filter { $0.confidence > config.confThresBall }
                                .filter { obs in
                                    guard !obs.labels.isEmpty else { return false }
                                    return ballLabels.contains(obs.labels[0].identifier.lowercased())
                                }
        
        var ballInGoal = false
        
        for ball in balls {
            let center = CGPoint(x: ball.boundingBox.midX, y: ball.boundingBox.midY)
            
            // 判定1: 接触或在上方
            if let rim = self.rimBox, (center.y > self.highLine || rim.contains(center)) {
                self.lastInteractionTs = timestamp
            }
            // 判定2: 在下方区域
            if let goal = self.goalZone, goal.contains(center) {
                ballInGoal = true
            }
        }
        
        if ballInGoal {
            let timeDiff = timestamp - lastInteractionTs
            if timeDiff > 0.05 && timeDiff < config.shotWindow {
                self.lastShotTs = timestamp
                return .goalDetected(timestamp: timestamp)
            }
        }
        
        return nil
    }
}
