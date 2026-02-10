//
//  AnalysisLogicService.swift
//  VideoAnalysisSDK
//
//  分析逻辑服务（可扩展为不同的检测逻辑）

import Foundation
import CoreGraphics

/// 分析逻辑服务
/// 负责处理检测逻辑，可以扩展为不同的场景（篮球、足球、其他运动等）
public class AnalysisLogicService {
    
    private let config: VideoAnalysisConfig
    
    // 校准状态
    private(set) var isCalibrated = false
    private var calibrationBuffer: [CGRect] = []
    private var targetBox: CGRect?
    private var targetZone: CGRect?
    
    // 事件检测状态
    private var lastInteractionTime: TimeInterval = -10.0
    private var lastEventTime: TimeInterval = -10.0
    
    // 标签配置（可扩展）
    private let targetLabels: Set<String>
    private let objectLabels: Set<String>
    
    public init(config: VideoAnalysisConfig, targetLabels: Set<String> = ["rim", "hoop", "basket"], objectLabels: Set<String> = ["ball", "basketball"]) {
        self.config = config
        self.targetLabels = targetLabels
        self.objectLabels = objectLabels
    }
    
    /// 处理每一帧的检测结果
    public func processFrame(objects: [DetectedObject], timestamp: TimeInterval) -> AnalysisEvent? {
        if !isCalibrated {
            return processCalibration(objects: objects)
        } else {
            return processEventDetection(objects: objects, timestamp: timestamp)
        }
    }
    
    // MARK: - 校准逻辑
    
    private func processCalibration(objects: [DetectedObject]) -> AnalysisEvent? {
        let targets = objects.filter { targetLabels.contains($0.label.lowercased()) }
        
        if let bestTarget = targets.max(by: { $0.confidence < $1.confidence }) {
            calibrationBuffer.append(bestTarget.boundingBox.rect)
            
            if calibrationBuffer.count % 5 == 0 && calibrationBuffer.count < config.calibrationFrames {
                return .calibrating(
                    currentSamples: calibrationBuffer.count,
                    targetSamples: config.calibrationFrames
                )
            }
        }
        
        if calibrationBuffer.count >= config.calibrationFrames {
            finalizeCalibration()
            return .calibrated(box: self.targetBox ?? .zero)
        }
        
        return nil
    }
    
    private func finalizeCalibration() {
        let count = CGFloat(calibrationBuffer.count)
        let avgX = calibrationBuffer.map { $0.origin.x }.reduce(0, +) / count
        let avgY = calibrationBuffer.map { $0.origin.y }.reduce(0, +) / count
        let avgW = calibrationBuffer.map { $0.size.width }.reduce(0, +) / count
        let avgH = calibrationBuffer.map { $0.size.height }.reduce(0, +) / count
        
        let lockedBox = CGRect(x: avgX, y: avgY, width: avgW, height: avgH)
        self.targetBox = lockedBox
        
        // 计算目标区域
        self.targetZone = CGRect(
            x: lockedBox.minX - config.targetZoneHorizontalExpansion,
            y: lockedBox.minY - config.targetZoneHeight,
            width: lockedBox.width + (config.targetZoneHorizontalExpansion * 2),
            height: config.targetZoneHeight
        )
        
        self.isCalibrated = true
        self.calibrationBuffer.removeAll()
    }
    
    // MARK: - 事件检测逻辑
    
    private func processEventDetection(objects: [DetectedObject], timestamp: TimeInterval) -> AnalysisEvent? {
        // 冷却时间检查
        if timestamp - lastEventTime < config.eventCooldown {
            return nil
        }
        
        let detectedObjects = objects.filter { objectLabels.contains($0.label.lowercased()) }
        
        var objectInTargetZone = false
        var hasInteraction = false
        
        for object in detectedObjects {
            let center = CGPoint(x: object.boundingBox.centerX, y: object.boundingBox.centerY)
            
            // 检测交互
            if let target = self.targetBox {
                let targetCenter = CGPoint(x: target.midX, y: target.midY)
                let distance = sqrt(pow(center.x - targetCenter.x, 2) + pow(center.y - targetCenter.y, 2))
                
                if distance < config.interactionDistanceThreshold {
                    self.lastInteractionTime = timestamp
                    hasInteraction = true
                }
                
                // 扩展区域检测
                let expandedRect = CGRect(
                    x: target.minX - config.expansionFactor,
                    y: target.minY - config.expansionFactor,
                    width: target.width + (config.expansionFactor * 2),
                    height: target.height + (config.expansionFactor * 2)
                )
                
                if expandedRect.contains(center) {
                    self.lastInteractionTime = timestamp
                    hasInteraction = true
                }
            }
            
            // 检测目标区域
            if let zone = self.targetZone, zone.contains(center) {
                objectInTargetZone = true
            }
        }
        
        // 事件判定
        if objectInTargetZone && hasInteraction {
            let timeDiff = abs(timestamp - lastInteractionTime)
            if timeDiff >= config.minInteractionInterval && timeDiff <= config.eventWindow {
                self.lastEventTime = timestamp
                return .eventDetected(timestamp: timestamp, metadata: nil)
            }
        }
        
        return nil
    }
}
