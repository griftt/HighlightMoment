//
//  GoalDecisionStrategy.swift
//  VideoAnalysisSDK
//
//  AI 决策模型策略协议与注册表（开放不同模型接口能力）
//

import Foundation

/// 进球决策模型策略协议
///
/// 接入新模型（Gemini / Qwen-VL / GPT-4o / 自建后端代理等）只需实现该协议，
/// 无需关心篮筐校准、候选扫描、AVFoundation 切片/抽帧、缓存、并发与重试。
public protocol GoalDecisionStrategy: Sendable {
    /// 策略唯一标识（如 "gemini-decision-2" / "openai-compatible-vlm"）
    var id: String { get }

    /// 声明该策略支持的媒体形态与并发上限
    var capabilities: GoalDecisionCapabilities { get }

    /// 缓存指纹（包含模型名、提示词版本、分辨率等，用于自动隔离不同策略缓存）
    var cacheFingerprint: String { get }

    /// 评估单个候选素材并返回标准裁决结果
    func evaluate(_ request: GoalDecisionRequest) async throws -> GoalDecisionAnswer
}

/// 策略注册表：支持按 ID 注册与动态切换不同模型策略
public final class GoalDecisionStrategyRegistry: @unchecked Sendable {
    public typealias Factory = @Sendable () -> any GoalDecisionStrategy

    private let lock = NSLock()
    private var factories: [String: Factory] = [:]

    public init() {}

    public func register(id: String, factory: @escaping Factory) {
        lock.lock()
        factories[id] = factory
        lock.unlock()
    }

    public func unregister(id: String) {
        lock.lock()
        factories.removeValue(forKey: id)
        lock.unlock()
    }

    public func makeStrategy(id: String) -> (any GoalDecisionStrategy)? {
        lock.lock()
        let factory = factories[id]
        lock.unlock()
        return factory?()
    }

    public var registeredIDs: [String] {
        lock.lock()
        let keys = Array(factories.keys).sorted()
        lock.unlock()
        return keys
    }
}
