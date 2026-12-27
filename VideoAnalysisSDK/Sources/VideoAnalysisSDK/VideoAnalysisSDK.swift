//
//  VideoAnalysisSDK.swift
//  VideoAnalysisSDK
//
//  完整的视频分析SDK
//  包含推理、视频分析、视频剪辑功能

import Foundation
import CoreML

/// VideoAnalysisSDK 主入口
public final class VideoAnalysisSDK {
    
    /// SDK 版本
    public static let version = "1.0.0"

    /// 编译后 CoreML 模型内存缓存（批量处理多段视频时免去重复 ANE 编译开销）
    private static var modelCache: [URL: MLModel] = [:]
    private static let modelCacheLock = NSLock()

    /// 内部模型加载闭包（默认走 CoreML `MLModel(contentsOf:configuration:)`，供单测注入验证缓存生命周期）
    internal static var modelLoader: (URL, MLModelConfiguration) throws -> MLModel = { url, config in
        try MLModel(contentsOf: url, configuration: config)
    }

    private init() {}

    /// 获取或加载已启用全计算单元（CPU + GPU + Neural Engine）的缓存模型
    public static func loadCachedModel(contentsOf modelURL: URL) throws -> MLModel {
        let key = modelURL.standardizedFileURL
        modelCacheLock.lock()
        if let cached = modelCache[key] {
            modelCacheLock.unlock()
            return cached
        }
        modelCacheLock.unlock()

        let mlConfig = MLModelConfiguration()
        mlConfig.computeUnits = .all
        let loaded = try modelLoader(key, mlConfig)

        modelCacheLock.lock()
        modelCache[key] = loaded
        modelCacheLock.unlock()
        return loaded
    }

    /// 释放全部已缓存的 CoreML 模型，降低峰值内存占用（如 iOS 收到内存警告或检测完成切换球员分组前）
    public static func clearModelCache() {
        let removed: [URL: MLModel]
        modelCacheLock.lock()
        removed = modelCache
        modelCache.removeAll()
        modelCacheLock.unlock()
        _ = removed
    }

    /// 释放指定 URL 对应的缓存 CoreML 模型；后续分析将按需重新加载
    public static func releaseCachedModel(contentsOf url: URL) {
        let key = url.standardizedFileURL
        let removed: MLModel?
        modelCacheLock.lock()
        removed = modelCache.removeValue(forKey: key)
        modelCacheLock.unlock()
        _ = removed
    }

    internal static var cachedModelCount: Int {
        modelCacheLock.lock()
        defer { modelCacheLock.unlock() }
        return modelCache.count
    }

    internal static func isModelCached(contentsOf url: URL) -> Bool {
        let key = url.standardizedFileURL
        modelCacheLock.lock()
        defer { modelCacheLock.unlock() }
        return modelCache[key] != nil
    }

    internal static func resetModelLoader() {
        modelLoader = { url, config in
            try MLModel(contentsOf: url, configuration: config)
        }
    }

    // MARK: - 推理服务创建

    /// 创建推理服务
    public static func createInferenceService(
        model: MLModel,
        config: InferenceConfig = .default
    ) -> InferenceServiceProtocol {
        return CoreMLInferenceService(model: model, config: config)
    }

    /// 从文件加载模型并创建推理服务
    public static func createInferenceService(
        modelURL: URL,
        config: InferenceConfig = .default
    ) throws -> InferenceServiceProtocol {
        let model = try loadCachedModel(contentsOf: modelURL)
        return createInferenceService(model: model, config: config)
    }
    
    /// 从Bundle加载模型并创建推理服务
    public static func createInferenceService(
        modelName: String,
        bundle: Bundle = .main,
        config: InferenceConfig = .default
    ) throws -> InferenceServiceProtocol {
        guard let modelURL = bundle.url(forResource: modelName, withExtension: "mlmodelc") ??
                              bundle.url(forResource: modelName, withExtension: "mlpackage") else {
            throw VideoAnalysisError.modelNotFound(modelName)
        }
        return try createInferenceService(modelURL: modelURL, config: config)
    }
    
    // MARK: - 视频分析服务创建（支持本地模式 / AI 决策模式自由切换）

    /// 按指定模式创建视频分析服务（保留原有本地模式，并支持无缝切换到 AI 决策模式）
    public static func createVideoAnalysisService(
        model: MLModel,
        config: VideoAnalysisConfig,
        mode: GoalDetectionMode,
        clipConfig: VideoClipConfig? = nil
    ) -> VideoAnalysisServiceProtocol {
        let inferenceService = createInferenceService(
            model: model,
            config: config.inferenceConfig
        )
        let clipService = clipConfig.map { createVideoClipService(config: $0) }
        switch mode {
        case .local:
            return VideoAnalysisService(
                inferenceService: inferenceService,
                config: config,
                clipService: clipService
            )
        case .aiDecision(let strategy, let decisionConfig):
            return GoalDecisionAnalysisService(
                inferenceService: inferenceService,
                analysisConfig: config,
                decisionConfig: decisionConfig,
                strategy: strategy,
                clipService: clipService
            )
        }
    }

    /// 从文件加载模型并按指定模式创建视频分析服务
    public static func createVideoAnalysisService(
        modelURL: URL,
        config: VideoAnalysisConfig,
        mode: GoalDetectionMode,
        clipConfig: VideoClipConfig? = nil
    ) throws -> VideoAnalysisServiceProtocol {
        let model = try loadCachedModel(contentsOf: modelURL)
        return createVideoAnalysisService(
            model: model,
            config: config,
            mode: mode,
            clipConfig: clipConfig
        )
    }

    /// 从Bundle加载模型并按指定模式创建视频分析服务
    public static func createVideoAnalysisService(
        modelName: String,
        bundle: Bundle = .main,
        config: VideoAnalysisConfig,
        mode: GoalDetectionMode,
        clipConfig: VideoClipConfig? = nil
    ) throws -> VideoAnalysisServiceProtocol {
        guard let modelURL = bundle.url(forResource: modelName, withExtension: "mlmodelc") ??
                              bundle.url(forResource: modelName, withExtension: "mlpackage") else {
            throw VideoAnalysisError.modelNotFound(modelName)
        }
        return try createVideoAnalysisService(
            modelURL: modelURL,
            config: config,
            mode: mode,
            clipConfig: clipConfig
        )
    }

    // MARK: - 视频分析服务创建（默认本地模式，完全向后兼容）
    
    /// 创建视频分析服务（不带剪辑功能）
    public static func createVideoAnalysisService(
        model: MLModel,
        config: VideoAnalysisConfig
    ) -> VideoAnalysisServiceProtocol {
        let inferenceService = createInferenceService(
            model: model,
            config: config.inferenceConfig
        )
        return VideoAnalysisService(
            inferenceService: inferenceService,
            config: config,
            clipService: nil
        )
    }
    
    /// 创建视频分析服务（带剪辑功能）
    public static func createVideoAnalysisService(
        model: MLModel,
        config: VideoAnalysisConfig,
        clipConfig: VideoClipConfig
    ) -> VideoAnalysisServiceProtocol {
        let inferenceService = createInferenceService(
            model: model,
            config: config.inferenceConfig
        )
        let clipService = createVideoClipService(config: clipConfig)
        return VideoAnalysisService(
            inferenceService: inferenceService,
            config: config,
            clipService: clipService
        )
    }
    
    /// 从文件加载模型并创建视频分析服务（不带剪辑功能）
    public static func createVideoAnalysisService(
        modelURL: URL,
        config: VideoAnalysisConfig
    ) throws -> VideoAnalysisServiceProtocol {
        let model = try loadCachedModel(contentsOf: modelURL)
        return createVideoAnalysisService(model: model, config: config)
    }

    /// 从文件加载模型并创建视频分析服务（带剪辑功能）
    public static func createVideoAnalysisService(
        modelURL: URL,
        config: VideoAnalysisConfig,
        clipConfig: VideoClipConfig
    ) throws -> VideoAnalysisServiceProtocol {
        let model = try loadCachedModel(contentsOf: modelURL)
        return createVideoAnalysisService(model: model, config: config, clipConfig: clipConfig)
    }
    
    /// 从Bundle加载模型并创建视频分析服务（不带剪辑功能）
    public static func createVideoAnalysisService(
        modelName: String,
        bundle: Bundle = .main,
        config: VideoAnalysisConfig
    ) throws -> VideoAnalysisServiceProtocol {
        guard let modelURL = bundle.url(forResource: modelName, withExtension: "mlmodelc") ??
                              bundle.url(forResource: modelName, withExtension: "mlpackage") else {
            throw VideoAnalysisError.modelNotFound(modelName)
        }
        return try createVideoAnalysisService(modelURL: modelURL, config: config)
    }
    
    /// 从Bundle加载模型并创建视频分析服务（带剪辑功能）
    public static func createVideoAnalysisService(
        modelName: String,
        bundle: Bundle = .main,
        config: VideoAnalysisConfig,
        clipConfig: VideoClipConfig
    ) throws -> VideoAnalysisServiceProtocol {
        guard let modelURL = bundle.url(forResource: modelName, withExtension: "mlmodelc") ??
                              bundle.url(forResource: modelName, withExtension: "mlpackage") else {
            throw VideoAnalysisError.modelNotFound(modelName)
        }
        return try createVideoAnalysisService(modelURL: modelURL, config: config, clipConfig: clipConfig)
    }
    
    // MARK: - 视频剪辑服务创建
    
    /// 创建视频剪辑服务
    public static func createVideoClipService(
        config: VideoClipConfig = .default
    ) -> VideoClipServiceProtocol {
        return VideoClipService(config: config)
    }
}
