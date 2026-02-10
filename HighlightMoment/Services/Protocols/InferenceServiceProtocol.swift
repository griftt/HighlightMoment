//
//  InferenceServiceProtocol.swift
//  HighlightMoment
//
//  推理服务协议
//  定义了推理服务的标准接口，支持不同的推理引擎实现

import Foundation
import Vision

/// 推理服务协议
/// 支持不同的推理引擎实现（CoreML、TensorFlow Lite 等）
protocol InferenceServiceProtocol: AnyObject {
    
    /// 执行推理
    /// - Parameters:
    ///   - pixelBuffer: 视频帧的像素缓冲区
    ///   - orientation: 图像方向
    /// - Returns: 识别到的对象列表
    func performInference(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation
    ) -> [DetectedObject]
}

/// 检测到的对象
struct DetectedObject {
    /// 对象标签
    let label: String
    
    /// 置信度 (0.0 ~ 1.0)
    let confidence: Float
    
    /// 边界框（归一化坐标，0.0 ~ 1.0）
    let boundingBox: BoundingBox
    
    /// 原始 Vision 观察结果（可选，用于兼容现有代码）
    let visionObservation: VNRecognizedObjectObservation?
    
    init(
        label: String,
        confidence: Float,
        boundingBox: BoundingBox,
        visionObservation: VNRecognizedObjectObservation? = nil
    ) {
        self.label = label
        self.confidence = confidence
        self.boundingBox = boundingBox
        self.visionObservation = visionObservation
    }
    
    /// 从 Vision 观察结果创建
    init(from observation: VNRecognizedObjectObservation) {
        self.label = observation.labels.first?.identifier ?? "unknown"
        self.confidence = observation.confidence
        self.boundingBox = BoundingBox(
            x: observation.boundingBox.origin.x,
            y: observation.boundingBox.origin.y,
            width: observation.boundingBox.width,
            height: observation.boundingBox.height
        )
        self.visionObservation = observation
    }
}

/// 边界框（归一化坐标）
struct BoundingBox {
    let x: CGFloat      // 左下角 x 坐标 (0.0 ~ 1.0)
    let y: CGFloat      // 左下角 y 坐标 (0.0 ~ 1.0)
    let width: CGFloat  // 宽度 (0.0 ~ 1.0)
    let height: CGFloat // 高度 (0.0 ~ 1.0)
    
    /// 中心点 x 坐标
    var centerX: CGFloat { x + width / 2 }
    
    /// 中心点 y 坐标
    var centerY: CGFloat { y + height / 2 }
    
    /// 转换为 CGRect
    var rect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}
