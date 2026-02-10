//
//  ServiceFactory.swift
//  HighlightMoment
//
//  服务工厂
//  负责创建和配置各种服务实例

import Foundation
import CoreML

/// 服务工厂
/// 提供统一的服务创建接口，方便依赖注入和测试
class ServiceFactory {
    
    // MARK: - 单例
    
    static let shared = ServiceFactory()
    
    private init() {}
    
    // MARK: - 视频分析服务
    
    /// 创建视频分析服务
    /// - Parameters:
    ///   - config: 检测配置
    ///   - modelURL: 模型文件 URL（可选，默认使用内置模型）
    /// - Returns: 视频分析服务实例
    /// - Throws: 模型加载失败时抛出错误
    func createVideoAnalysisService(
        config: DetectorConfig,
        modelURL: URL? = nil
    ) throws -> VideoAnalysisServiceProtocol {
        // 加载模型
        let model = try loadModel(from: modelURL)
        
        // 创建服务实例
        return VideoAnalysisServiceImpl(config: config, model: model)
    }
    
    // MARK: - 推理服务
    
    /// 创建推理服务
    /// - Parameter modelURL: 模型文件 URL（可选，默认使用内置模型）
    /// - Returns: 推理服务实例
    /// - Throws: 模型加载失败时抛出错误
    func createInferenceService(
        modelURL: URL? = nil
    ) throws -> InferenceServiceProtocol {
        let model = try loadModel(from: modelURL)
        return CoreMLInferenceService(model: model)
    }
    
    // MARK: - 私有方法
    
    /// 加载 CoreML 模型
    /// - Parameter url: 模型文件 URL（可选）
    /// - Returns: MLModel 实例
    /// - Throws: 加载失败时抛出错误
    private func loadModel(from url: URL? = nil) throws -> MLModel {
        let modelURL: URL
        
        if let url = url {
            modelURL = url
        } else {
            // 使用默认模型
            guard let defaultURL = Bundle.main.url(forResource: "best", withExtension: "mlmodelc") else {
                throw VideoAnalysisError.modelLoadFailed("找不到模型文件")
            }
            modelURL = defaultURL
        }
        
        do {
            return try MLModel(contentsOf: modelURL)
        } catch {
            throw VideoAnalysisError.modelLoadFailed(error.localizedDescription)
        }
    }
}
