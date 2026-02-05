//
//  InferenceService.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//
//  服务封装了 Vision 和 CoreML，屏蔽了底层复杂的 Request 配置。

import Vision
import CoreML

/// 推理服务
/// 负责使用 CoreML 模型进行视觉识别
class InferenceService {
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
    
    // MARK: - 私有方法
    
    /// 设置 Vision 请求
    private func setupRequest() {
        guard let visionModel = try? VNCoreMLModel(for: model) else { return }
        let request = VNCoreMLRequest(model: visionModel)
        request.imageCropAndScaleOption = .scaleFit // 保持比例
        self.request = request
    }
    
    // MARK: - 公共方法
    
    /// 执行推理
    /// - Parameters:
    ///   - pixelBuffer: 视频帧的像素缓冲区
    ///   - orientation: 图像方向
    /// - Returns: 识别到的对象列表
    func performInference(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> [VNRecognizedObjectObservation] {
        guard let request = self.request else { return [] }
        
        // 内存优化：在 autoreleasepool 中执行推理，确保临时对象及时释放
        return autoreleasepool {
            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation)
            
            do {
                try handler.perform([request])
            } catch {
                print("⚠️ 推理失败: \(error)")
                return []
            }
            
            return (request.results as? [VNRecognizedObjectObservation]) ?? []
        }
    }
}
