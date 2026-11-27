//
//  InferenceServiceProtocol.swift
//  VideoAnalysisSDK
//
//  推理服务协议

import Foundation
import CoreGraphics
import CoreVideo
import ImageIO

/// 推理服务协议
public protocol InferenceServiceProtocol: AnyObject {

    /// 执行推理（同步）
    func performInference(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation
    ) -> [DetectedObject]

    /// 执行推理（异步）
    func performInferenceAsync(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation,
        completion: @escaping (Result<[DetectedObject], Error>) -> Void
    )

    /// 动态更新标签过滤（如校准阶段仅保留篮筐，检测阶段仅保留篮球）
    func updateLabelFilter(_ labels: Set<String>?)

    /// 动态更新局部高刷推理 ROI（左上角原点归一化坐标 0~1，nil 表示恢复全图）
    func updateRegionOfInterest(_ topLeftNormalizedRect: CGRect?)
}

/// 默认实现
public extension InferenceServiceProtocol {

    func updateLabelFilter(_ labels: Set<String>?) {}

    func updateRegionOfInterest(_ topLeftNormalizedRect: CGRect?) {}
    
    func performInferenceAsync(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation,
        completion: @escaping (Result<[DetectedObject], Error>) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = self.performInference(
                pixelBuffer: pixelBuffer,
                orientation: orientation
            )
            DispatchQueue.main.async {
                completion(.success(result))
            }
        }
    }
}
