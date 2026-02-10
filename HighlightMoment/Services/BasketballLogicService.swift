//
//  BasketballLogicService.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

// Services/BasketballLogicService.swift
import Vision
import Foundation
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
            if calibrationBuffer.count % 5 == 0 && calibrationBuffer.count < config.calibrationFrames {
                return .calibrating(currentSamples: calibrationBuffer.count, targetSamples: config.calibrationFrames)
            }
        }
        
        if calibrationBuffer.count >= config.calibrationFrames {
            finalizeCalibration()
            return .calibrated(box: self.rimBox ?? .zero)
        }
        
        return nil
    }
    
    /// 完成校准，计算平均篮筐位置
    private func finalizeCalibration() {
        let count = CGFloat(calibrationBuffer.count)
        let avgX = calibrationBuffer.map{$0.origin.x}.reduce(0, +) / count
        let avgY = calibrationBuffer.map{$0.origin.y}.reduce(0, +) / count
        let avgW = calibrationBuffer.map{$0.size.width}.reduce(0, +) / count
        let avgH = calibrationBuffer.map{$0.size.height}.reduce(0, +) / count
        
        let lockedBox = CGRect(x: avgX, y: avgY, width: avgW, height: avgH)
        self.rimBox = lockedBox
        self.highLine = lockedBox.midY  // 使用中心线而非底部
        
        // 使用配置的参数计算目标区域
        let goalOffset = config.goalZoneHeight
        self.goalZone = CGRect(
            x: lockedBox.minX - config.goalZoneHorizontalExpansion,
            y: lockedBox.minY - goalOffset,
            width: lockedBox.width + (config.goalZoneHorizontalExpansion * 2),
            height: goalOffset
        )
        
        self.isCalibrated = true
        
        // 调试输出：显示目标区域参数
        if config.debugMode {
            print("✅ 校准完成")
            print("   篮筐位置: (\(String(format: "%.3f", lockedBox.minX)), \(String(format: "%.3f", lockedBox.minY))) 尺寸: \(String(format: "%.3f", lockedBox.width))x\(String(format: "%.3f", lockedBox.height))")
            print("   目标区域高度: \(String(format: "%.3f", goalOffset))")
            print("   水平扩展: \(String(format: "%.3f", config.goalZoneHorizontalExpansion))")
            print("   交互距离阈值: \(String(format: "%.3f", config.interactionDistanceThreshold))")
            print("   篮筐扩展系数: \(String(format: "%.3f", config.rimExpansionFactor))")
            print("   近距离阈值: \(String(format: "%.3f", config.closeProximityThreshold))")
        }
        
        // 内存优化：清空校准缓冲区，释放内存
        self.calibrationBuffer.removeAll()
    }
    
    private func processGameLogic(observations: [VNRecognizedObjectObservation], timestamp: TimeInterval) -> AnalysisEvent? {
        if timestamp - lastShotTs < config.shotCooldown { return nil } // 使用配置的冷却时间
        
        let balls = observations.filter { $0.confidence > config.confThresBall }
                                .filter { obs in
                                    guard !obs.labels.isEmpty else { return false }
                                    return ballLabels.contains(obs.labels[0].identifier.lowercased())
                                }
        
        var ballInGoal = false
        var hasInteraction = false
        
        for ball in balls {
            let center = CGPoint(x: ball.boundingBox.midX, y: ball.boundingBox.midY)
            
            // 判定1: 篮球接近或穿过篮筐区域
            if let rim = self.rimBox {
                // 检查篮球是否在篮筐附近（不仅是在上方）
                let rimCenter = CGPoint(x: rim.midX, y: rim.midY)
                let distanceToRim = sqrt(pow(center.x - rimCenter.x, 2) + pow(center.y - rimCenter.y, 2))
                
                // 如果篮球足够接近篮筐中心，则认为发生了交互
                if distanceToRim < config.interactionDistanceThreshold {  // 使用配置的距离阈值
                    self.lastInteractionTs = timestamp
                    hasInteraction = true
                }
                
                // 检查篮球是否在篮筐水平线之上（表示球在篮筐附近）
                if center.y < self.highLine {
                    self.lastInteractionTs = timestamp
                    hasInteraction = true
                }
                
                // 检查篮球是否在篮筐内部
                if rim.contains(center) {
                    self.lastInteractionTs = timestamp
                    hasInteraction = true
                }
                
                // 新增：扩大进球判定区域 - 检查篮球是否在篮筐附近的矩形区域内
                let expandedRimRect = CGRect(
                    x: rim.minX - config.rimExpansionFactor,
                    y: rim.minY - config.rimExpansionFactor,
                    width: rim.width + (config.rimExpansionFactor * 2),
                    height: rim.height + (config.rimExpansionFactor * 2)
                )
                if expandedRimRect.contains(center) {
                    self.lastInteractionTs = timestamp
                    hasInteraction = true
                }
            }
            
            // 判定2: 篮球在进球区域内（篮筐下方）
            if let goal = self.goalZone, goal.contains(center) {
                ballInGoal = true
            }
            
            // 新增：扩大目标区域检测 - 检查篮球是否在篮筐下方一定范围内
            if let rim = self.rimBox {
                if center.x >= rim.minX && center.x <= rim.maxX &&
                   center.y >= rim.maxY {  // 篮球在篮筐下方
                    ballInGoal = true
                }
            }
        }
        
        // 主进球检测逻辑
        if ballInGoal && hasInteraction {
            let timeDiff = abs(timestamp - lastInteractionTs)
            // 使用配置的时间窗口和最小交互间隔
            if timeDiff >= config.minInteractionInterval && timeDiff <= config.shotWindow {
                if config.debugMode {
                    print("🎯 进球判定1: 球在目标区且有交互, 时间差: \(String(format: "%.2f", timeDiff))s, 时间戳: \(String(format: "%.2f", timestamp))s")
                }
                self.lastShotTs = timestamp
                return .goalDetected(timestamp: timestamp)
            }
        }
        
        // 额外逻辑：如果篮球在篮筐下方且最近有过交互，也可能是进球
        if hasInteraction && balls.count > 0 {
            for ball in balls {
                let bottomCenter = CGPoint(x: ball.boundingBox.midX, y: ball.boundingBox.maxY)
                if let goal = self.goalZone, goal.contains(bottomCenter) {
                    let timeDiff = abs(timestamp - lastInteractionTs)
                    if timeDiff > config.minInteractionInterval && timeDiff <= config.shotWindow {
                        if config.debugMode {
                            print("🎯 进球判定2: 球底在目标区且有交互, 时间差: \(String(format: "%.2f", timeDiff))s, 时间戳: \(String(format: "%.2f", timestamp))s")
                        }
                        self.lastShotTs = timestamp
                        return .goalDetected(timestamp: timestamp)
                    }
                }
            }
        }
        
        // 新增进球检测逻辑：跟踪篮球轨迹
        if hasInteraction && balls.count > 0 {
            for ball in balls {
                let center = CGPoint(x: ball.boundingBox.midX, y: ball.boundingBox.midY)
                // 检查篮球是否经过篮筐区域
                if let rim = self.rimBox {
                    // 计算篮球轨迹是否靠近篮筐中心
                    let rimCenter = CGPoint(x: rim.midX, y: rim.midY)
                    let distanceToRim = sqrt(pow(center.x - rimCenter.x, 2) + pow(center.y - rimCenter.y, 2))
                    
                    // 使用配置的近距离阈值
                    if distanceToRim < config.closeProximityThreshold && abs(timestamp - lastInteractionTs) < config.shotWindow {
                        if config.debugMode {
                            print("🎯 进球判定3: 球靠近篮筐中心, 距离: \(String(format: "%.2f", distanceToRim)), 时间差: \(String(format: "%.2f", abs(timestamp - lastInteractionTs)))s")
                        }
                        self.lastShotTs = timestamp
                        return .goalDetected(timestamp: timestamp)
                    }
                }
            }
        }
        
        // 在调试模式下输出检测详情
        if config.debugMode {
            let rims = observations.filter { $0.confidence > config.confThresRim }
                                   .filter { obs in
                                       guard !obs.labels.isEmpty else { return false }
                                       return rimLabels.contains(obs.labels[0].identifier.lowercased())
                                   }
            
            if !balls.isEmpty || !rims.isEmpty {
                let ballInfo = balls.isEmpty ? "无" : "\(balls.count)个(最高置信度:\(String(format: "%.2f", balls.max(by: { $0.confidence < $1.confidence })?.confidence ?? 0)))"
                let rimInfo = rims.isEmpty ? "无" : "\(rims.count)个(最高置信度:\(String(format: "%.2f", rims.max(by: { $0.confidence < $1.confidence })?.confidence ?? 0)))"
                print("🏀 篮球状态: \(ballInfo), 🪵 篮筐: \(rimInfo), 交互: \(hasInteraction ? "是" : "否"), 目标区: \(ballInGoal ? "是" : "否"), 时间: \(String(format: "%.2f", timestamp))s")
            }
        }
        
        return nil
    }
}
