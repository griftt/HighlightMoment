//
//  CoreMLInferenceService.swift
//  HighlightMoment
//
//  CoreML 推理服务实现
//  使用 Vision 和 CoreML 进行对象检测

import Vision
import CoreML

/// CoreML 推理服务实现
class CoreMLInferenceService: InferenceServiceProtocol {
    
    // MARK: - 属性
    
    /// CoreML 模型
    private let model: MLModel
    
    /// Vision 请求对象
    private var request: VNCoreMLRequest?
    
    // MARK: - 初始化
    
    init(model: MLModel) {
        self.model = model
        setupRequest()
    }
    
    // MARK: - InferenceServiceProtocol
    
    func performInference(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation
    ) -> [DetectedObject] {
        guard let request = self.request else { return [] }
        
        // 内存优化：在 autoreleasepool 中执行推理
        return autoreleasepool {
            let handler = VNImageRequestHandler(
                cvPixelBuffer: pixelBuffer,
                orientation: orientation
            )
            
            do {
                try handler.perform([request])
            } catch {
                print("⚠️ 推理失败: \(error)")
                return []
            }
            
            // 转换为标准格式
            let observations = (request.results as? [VNRecognizedObjectObservation]) ?? []
            return observations.map { DetectedObject(from: $0) }
        }
    }
    
    // MARK: - 私有方法
    
    /// 设置 Vision 请求
    private func setupRequest() {
        guard let visionModel = try? VNCoreMLModel(for: model) else { return }
        let request = VNCoreMLRequest(model: visionModel)
        request.imageCropAndScaleOption = .scaleFit
        self.request = request
    }
}
