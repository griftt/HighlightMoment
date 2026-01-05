//
//  InferenceService.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//服务封装了 Vision 和 CoreML，屏蔽了底层复杂的 Request 配置。

// Services/InferenceService.swift
import Vision
import CoreML
import UIKit
class InferenceService {
    private let model: MLModel
    private var request: VNCoreMLRequest?
    
    init(model: MLModel) {
        self.model = model
        setupRequest()
    }
    
    private func setupRequest() {
        guard let visionModel = try? VNCoreMLModel(for: model) else { return }
        let request = VNCoreMLRequest(model: visionModel)
        request.imageCropAndScaleOption = .scaleFit // 保持比例
        self.request = request
    }
    
    func performInference(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> [VNRecognizedObjectObservation] {
        guard let request = self.request else { return [] }
        
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation)
        try? handler.perform([request])
        
        return (request.results as? [VNRecognizedObjectObservation]) ?? []
    }
}
