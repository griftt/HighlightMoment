//
//  IOSV1Policy.swift
//  HighlightMoment
//
//  iOS V1 策略边界：代码层显式锁死纯端侧与低内存运行约束，macOS 端透传原有行为。
//

import CoreGraphics
import Foundation
import VideoAnalysisSDK

enum IOSV1Policy {
    /// 是否强制禁用第三方云端模型（BYOK / AI 进球决策 / 云端射手分组）
    static var disablesCloudModels: Bool {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }

    /// 是否强制禁用手动标筐
    static var disablesManualRimBox: Bool {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }

    /// 是否强制原比例导出（禁用 9:16 竖屏裁切重编）
    static var enforcesOriginalAspectExport: Bool {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }

    /// 端侧球员分组是否强制开启串行低内存模型加载
    static var usesLowMemorySerialLoading: Bool {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }

    /// 解析实际生效的 AI 进球决策开关（iOS 强制 false）
    static func resolvedUseAIDecision(_ requested: Bool) -> Bool {
        #if os(iOS)
        return false
        #else
        return requested
        #endif
    }

    /// 解析实际生效的云端射手分组配置（iOS 强制 nil）
    static func resolvedGeminiShooterConfig(_ requested: GeminiShooterConfig?) -> GeminiShooterConfig? {
        #if os(iOS)
        return nil
        #else
        return requested
        #endif
    }

    /// 解析实际生效的手动篮筐（iOS 强制 nil）
    static func resolvedManualRimBox(_ requested: CGRect?) -> CGRect? {
        #if os(iOS)
        return nil
        #else
        return requested
        #endif
    }

    /// 解析实际生效的合并导出画面比例（iOS 强制 .original）
    static func resolvedMergeAspectMode(_ requested: MergeAspectMode) -> MergeAspectMode {
        #if os(iOS)
        return .original
        #else
        return requested
        #endif
    }

    /// 构造球员分组配置（iOS 强制关闭云端模型并开启低内存串行加载）
    static func makeShooterGroupingConfig(
        similarityThreshold: Float = 0.78,
        frameStride: Int = 2,
        overlapReviewThreshold: Double = 0.15,
        requestedGeminiConfig: GeminiShooterConfig?,
        localStrategy: LocalShooterStrategy,
        requestedLowMemorySerialLoading: Bool = false
    ) -> ShooterGroupingConfig {
        #if os(iOS)
        return ShooterGroupingConfig(
            similarityThreshold: similarityThreshold,
            frameStride: frameStride,
            overlapReviewThreshold: overlapReviewThreshold,
            geminiConfig: nil,
            // iOS V1 固定使用人体分割策略，避免透传 sourceVideoURL 后误入全场追踪
            localStrategy: .maskDebackground,
            lowMemorySerialLoading: true
        )
        #else
        return ShooterGroupingConfig(
            similarityThreshold: similarityThreshold,
            frameStride: frameStride,
            overlapReviewThreshold: overlapReviewThreshold,
            geminiConfig: requestedGeminiConfig,
            localStrategy: localStrategy,
            lowMemorySerialLoading: requestedLowMemorySerialLoading
        )
        #endif
    }

    /// 启动端侧球员分组前准备模型内存（iOS 先清空检测阶段常驻的 CoreML 缓存模型）
    static func prepareMemoryForShooterGrouping(
        clearModelCache: () -> Void = { VideoAnalysisSDK.clearModelCache() }
    ) {
        #if os(iOS)
        clearModelCache()
        #endif
    }
}
