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
    private var belowTargetZone: CGRect?  // 新增：篮筐下方检测区域
    
    // 事件检测状态
    private var lastInteractionTime: TimeInterval = -10.0
    private var lastEventTime: TimeInterval = -10.0
    
    // 球运动方向追踪（用于过滤从下往上的误检）
    private var lastBallPosition: CGPoint?
    private var lastBallTimestamp: TimeInterval = -10.0
    private var ballMovingDown = false  // true = 往下移动（进球）, false = 往上移动（碰板）
    
    // 标签配置（可扩展）
    private let targetLabels: Set<String>
    private let objectLabels: Set<String>
    
    // 日志回调
    private var logCallback: ((String) -> Void)?
    
    public init(config: VideoAnalysisConfig, targetLabels: Set<String> = ["rim", "hoop", "basket"], objectLabels: Set<String> = ["ball", "basketball"]) {
        self.config = config
        self.targetLabels = targetLabels
        self.objectLabels = objectLabels
        
        if config.debugMode {
            print("\n🎯 初始化分析逻辑服务")
            print("   • 目标标签: \(targetLabels.joined(separator: ", "))")
            print("   • 对象标签: \(objectLabels.joined(separator: ", "))")
            print("   • 校准帧数: \(config.calibrationFrames)")
            print("   • 事件窗口: \(config.eventWindow)s")
            print("   • 事件冷却: \(config.eventCooldown)s")
            print("   • 目标区域高度(上方): \(config.targetZoneHeight)")
            print("   • 目标区域高度(下方): \(config.targetZoneBelowHeight)")
            print("   • 交互距离阈值: \(config.interactionDistanceThreshold)")
            print("   • 严格模式(必须下方): \(config.requireBelowZone ? "是" : "否")\n")
        }
    }
    
    public func setLogCallback(_ callback: @escaping (String) -> Void) {
        self.logCallback = callback
    }
    
    private func log(_ message: String) {
        if config.debugMode {
            logCallback?(message)
        }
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
        
        if config.debugMode && calibrationBuffer.count % 5 == 0 {
            let allLabels = objects.map { $0.label }.joined(separator: ", ")
            log("🔍 帧检测: 总对象=\(objects.count) [\(allLabels)], 目标对象=\(targets.count)")
        }
        
        if let bestTarget = targets.max(by: { $0.confidence < $1.confidence }) {
            calibrationBuffer.append(bestTarget.boundingBox.rect)
            
            if config.debugMode && calibrationBuffer.count % 5 == 0 {
                log("✅ 校准样本 \(calibrationBuffer.count)/\(config.calibrationFrames): \(bestTarget.label) (置信度: \(String(format: "%.2f", bestTarget.confidence)))")
            }
            
            if calibrationBuffer.count < config.calibrationFrames {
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
        
        // 计算目标区域（篮筐上方）
        self.targetZone = CGRect(
            x: lockedBox.minX - config.targetZoneHorizontalExpansion,
            y: lockedBox.minY - config.targetZoneHeight,
            width: lockedBox.width + (config.targetZoneHorizontalExpansion * 2),
            height: config.targetZoneHeight
        )
        
        // 计算下方目标区域（篮筐下方）- 关键改进
        self.belowTargetZone = CGRect(
            x: lockedBox.minX - config.targetZoneHorizontalExpansion,
            y: lockedBox.maxY,  // 从篮筐底部开始
            width: lockedBox.width + (config.targetZoneHorizontalExpansion * 2),
            height: config.targetZoneBelowHeight
        )
        
        self.isCalibrated = true
        self.calibrationBuffer.removeAll()
        
        if config.debugMode {
            log("✅ 校准完成")
            log("   篮筐位置: (\(String(format: "%.3f", lockedBox.midX)), \(String(format: "%.3f", lockedBox.midY)))")
            log("   上方检测区: y=\(String(format: "%.3f", targetZone!.minY)) ~ \(String(format: "%.3f", targetZone!.maxY))")
            log("   下方检测区: y=\(String(format: "%.3f", belowTargetZone!.minY)) ~ \(String(format: "%.3f", belowTargetZone!.maxY))")
        }
    }
    
    // MARK: - 事件检测逻辑
    
    private func processEventDetection(objects: [DetectedObject], timestamp: TimeInterval) -> AnalysisEvent? {
        // 冷却时间检查
        if timestamp - lastEventTime < config.eventCooldown {
            return nil
        }
        
        // 获取所有检测到的对象
        let targets = objects.filter { targetLabels.contains($0.label.lowercased()) }
        let detectedObjects = objects.filter { objectLabels.contains($0.label.lowercased()) }
        
        // 详细日志：显示所有检测到的对象
        if config.debugMode {
            let minutes = Int(timestamp) / 60
            let seconds = Int(timestamp) % 60
            log("\n📊 [时间 \(minutes):\(String(format: "%02d", seconds)) | \(String(format: "%.2f", timestamp))s]")
            log("检测到: 篮筐×\(targets.count), 篮球×\(detectedObjects.count)")
            
            // 🔍 显示所有对象（包括未匹配的）
            if objects.isEmpty {
                log("⚠️  本帧没有检测到任何对象！")
            } else {
                log("📦 本帧所有对象 (共\(objects.count)个):")
                for (index, obj) in objects.enumerated() {
                    let matched = targetLabels.contains(obj.label.lowercased()) || objectLabels.contains(obj.label.lowercased())
                    let icon = matched ? "✅" : "❓"
                    log("   \(icon) [\(index+1)] \(obj.label) (置信度: \(String(format: "%.3f", obj.confidence))) at (\(String(format: "%.3f", obj.boundingBox.centerX)), \(String(format: "%.3f", obj.boundingBox.centerY)))")
                }
            }
            
            // 显示篮筐信息
            if !targets.isEmpty {
                log("🪵 篮筐详情:")
                for target in targets {
                    log("   • \(target.label) (置信度: \(String(format: "%.2f", target.confidence))) at (\(String(format: "%.3f", target.boundingBox.centerX)), \(String(format: "%.3f", target.boundingBox.centerY)))")
                }
            }
            
            // 显示篮球信息
            if !detectedObjects.isEmpty {
                log("⚽ 篮球详情:")
                for obj in detectedObjects {
                    let center = CGPoint(x: obj.boundingBox.centerX, y: obj.boundingBox.centerY)
                    log("   • \(obj.label) (置信度: \(String(format: "%.2f", obj.confidence))) at (\(String(format: "%.3f", center.x)), \(String(format: "%.3f", center.y)))")
                    
                    // 显示与下方区域的距离
                    if let belowZone = self.belowTargetZone {
                        let inZone = belowZone.contains(center)
                        let distanceToZone: CGFloat
                        if inZone {
                            distanceToZone = 0
                        } else {
                            // 计算到下方区域的最短距离
                            let dx = max(belowZone.minX - center.x, 0, center.x - belowZone.maxX)
                            let dy = max(belowZone.minY - center.y, 0, center.y - belowZone.maxY)
                            distanceToZone = sqrt(dx * dx + dy * dy)
                        }
                        log("   • 到下方区域距离: \(String(format: "%.3f", distanceToZone)) \(inZone ? "✅ 在区域内" : "❌ 在区域外")")
                        log("   • 下方区域范围: Y=[\(String(format: "%.3f", belowZone.minY)), \(String(format: "%.3f", belowZone.maxY))], X=[\(String(format: "%.3f", belowZone.minX)), \(String(format: "%.3f", belowZone.maxX))]")
                    }
                }
            } else {
                log("⚠️  未检测到篮球！")
                log("   • 期望标签: \(objectLabels.joined(separator: ", "))")
                log("   • 请检查: 1) 模型是否正确 2) 标签配置是否匹配 3) 置信度阈值是否过高")
            }
        }
        
        var objectInTargetZone = false
        var objectInBelowZone = false  // 新增：检测球是否在下方区域
        var hasInteraction = false
        var interactionDetails: [String] = []
        var currentBallPosition: CGPoint?
        
        for object in detectedObjects {
            let center = CGPoint(x: object.boundingBox.centerX, y: object.boundingBox.centerY)
            currentBallPosition = center
            
            // 更新球运动方向追踪
            if let lastPos = lastBallPosition, timestamp - lastBallTimestamp > 0 {
                let dy = center.y - lastPos.y
                let isMovingDown = dy > 0.005  // 往下移动（y增大）
                let isMovingUp = dy < -0.005   // 往上移动（y减小）
                
                if isMovingDown {
                    ballMovingDown = true
                } else if isMovingUp {
                    ballMovingDown = false
                }
                
                if config.debugMode && detectedObjects.first?.boundingBox.centerY == center.y {
                    log("   📈 球运动方向: \(isMovingDown ? "⬇️ 往下" : (isMovingUp ? "⬆️ 往上" : "➡️ 水平")) (dy=\(String(format: "%.4f", dy)))")
                }
            }
            
            // 检测交互
            if let target = self.targetBox {
                let targetCenter = CGPoint(x: target.midX, y: target.midY)
                let distance = sqrt(pow(center.x - targetCenter.x, 2) + pow(center.y - targetCenter.y, 2))
                
                if distance < config.interactionDistanceThreshold {
                    self.lastInteractionTime = timestamp
                    hasInteraction = true
                    interactionDetails.append("距离检测: \(String(format: "%.3f", distance))")
                    if config.debugMode {
                        log("   ⚡ 交互检测: 距离=\(String(format: "%.3f", distance)) < 阈值=\(config.interactionDistanceThreshold)")
                    }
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
                    interactionDetails.append("扩展区域")
                    if config.debugMode {
                        log("   📍 对象在扩展区域内")
                    }
                }
            }
            
            // 检测上方目标区域
            if let zone = self.targetZone, zone.contains(center) {
                objectInTargetZone = true
                if config.debugMode {
                    log("   🎯 对象进入上方目标区域: (\(String(format: "%.3f", center.x)), \(String(format: "%.3f", center.y)))")
                }
            }
            
            // 检测下方目标区域（关键改进）
            if let belowZone = self.belowTargetZone, belowZone.contains(center) {
                objectInBelowZone = true
                if config.debugMode {
                    log("   🎯 对象进入下方目标区域: (\(String(format: "%.3f", center.x)), \(String(format: "%.3f", center.y)))")
                }
            }
        }
        
        // 更新球的位置记录（用于方向追踪）
        if let pos = currentBallPosition {
            lastBallPosition = pos
            lastBallTimestamp = timestamp
        }
        
        // 显示当前状态
        if config.debugMode {
            log("   状态: 交互=\(hasInteraction ? "✅" : "❌"), 上方区=\(objectInTargetZone ? "✅" : "❌"), 下方区=\(objectInBelowZone ? "✅" : "❌")")
            if hasInteraction {
                log("   交互详情: \(interactionDetails.joined(separator: ", "))")
            }
        }
        
        // 事件判定（改进：必须同时满足上方区域或下方区域 + 交互 + 球往下移动）
        // 优先判定下方区域（更准确），如果没有下方检测则使用上方区域（兼容旧逻辑）
        // 新增：球必须往下移动（过滤从下往上的碰板误检）
        let inValidZone: Bool
        if config.requireBelowZone {
            // 严格模式：必须在下方区域
            inValidZone = objectInBelowZone
        } else {
            // 兼容模式：下方或上方区域都可以
            inValidZone = objectInBelowZone || objectInTargetZone
        }
        
        // 添加方向检查：只有球往下移动时才触发进球
        let validDirection = ballMovingDown || currentBallPosition == nil  // 第一次检测时允许触发
        
        if config.debugMode && objectInBelowZone && hasInteraction && !ballMovingDown {
            log("   ⚠️  方向过滤: 球往上移动，不触发进球")
        }
        
        if inValidZone && hasInteraction && validDirection {
            let timeDiff = timestamp - lastEventTime
            if config.debugMode {
                log("   ⏱️  上次事件间隔: \(String(format: "%.2f", timeDiff))s (冷却: \(config.eventCooldown)s)")
                if objectInBelowZone {
                    log("   ✨ 检测到球在下方区域（高置信度进球）")
                } else if objectInTargetZone {
                    log("   ⚠️  仅检测到球在上方区域（可能进球）")
                    if config.requireBelowZone {
                        log("   ❌ 严格模式：要求球必须在下方区域")
                    }
                }
            }
            
            // 冷却已经防止重复检测，这里直接触发事件
            self.lastEventTime = timestamp
            if config.debugMode {
                log("   🎉 ✅ 进球判定成功！")
            }
            return .eventDetected(timestamp: timestamp, metadata: nil)
        }
        
        return nil
    }
}
