//
//  CoreMLInferenceService.swift
//  VideoAnalysisSDK
//
//

import Foundation
import Vision
import CoreML
import CoreVideo
import ImageIO

public final class CoreMLInferenceService: InferenceServiceProtocol {
    
    private let model: MLModel
    private let config: InferenceConfig
    private var request: VNCoreMLRequest?
    private let inferenceQueue = DispatchQueue(
        label: "com.videoanalysissdk.inference",
        qos: .userInitiated
    )
    
    private var isNMSModel: Bool = true
    private var classNames: [Int: String] = [:]
    
    public init(model: MLModel, config: InferenceConfig = .default) {
        self.model = model
        self.config = config
        print("\n🧠 初始化推理服务")
        print("   • 置信度阈值: \(config.confidenceThreshold)")
        print("   • NMS阈值: \(config.nmsThreshold)")
        print("   • 最大检测数: \(config.maxDetections)")
        print("   • 内存优化: \(config.enableMemoryOptimization ? "开启" : "关闭")")
        if let filter = config.labelFilter {
            print("   • 标签过滤: \(filter.joined(separator: ", "))")
        }
        detectModelOutputType()
        setupRequest()
    }
    
    private func detectModelOutputType() {
        let outputDescriptions = model.modelDescription.outputDescriptionsByName
        print("\n📤 模型输出分析:")
        
        for (name, _) in outputDescriptions {
            print("   • \(name): \(name)")
            
            if name.hasPrefix("var_") || name.contains("output") {
                isNMSModel = false
            }
        }
        
        // 尝试从模型 metadata 获取类别名称
        if let metadata = model.modelDescription.metadata as? [String: Any] {
            if let namesStr = metadata["names"] as? String {
                parseClassNames(from: namesStr)
            }
        }
        
        // 如果没有解析到，使用默认类别名称
        if classNames.isEmpty {
            classNames = [0: "basketball", 1: "rim", 2: "person"]
        }
        
        if !classNames.isEmpty {
            print("   • 类别: \(classNames.values.joined(separator: ", "))")
        }
        
        print("   • 模型类型: \(isNMSModel ? "NMS 模式" : "原始张量模式")")
    }
    
    private func parseClassNames(from namesStr: String) {
        let pattern = #"(\d+):\s*'([^']+)'"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let range = NSRange(namesStr.startIndex..., in: namesStr)
            let matches = regex.matches(in: namesStr, range: range)
            
            for match in matches {
                if let idRange = Range(match.range(at: 1), in: namesStr),
                   let nameRange = Range(match.range(at: 2), in: namesStr) {
                    let id = Int(namesStr[idRange]) ?? 0
                    let name = String(namesStr[nameRange])
                    classNames[id] = name
                }
            }
        }
        
        if !classNames.isEmpty {
            print("   • 类别: \(classNames.values.joined(separator: ", "))")
        }
    }
    
    public func performInference(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation = .up
    ) -> [DetectedObject] {
        guard let request = self.request else { return [] }
        
        let performInference = {
            let handler = VNImageRequestHandler(
                cvPixelBuffer: pixelBuffer,
                orientation: orientation
            )
            
            do {
                try handler.perform([request])
            } catch {
                print("⚠️ VideoAnalysisSDK: 推理失败 - \(error.localizedDescription)")
                return [DetectedObject]()
            }
            
            if self.isNMSModel {
                let observations = (request.results as? [VNRecognizedObjectObservation]) ?? []
                return self.processObservations(observations)
            } else {
                return self.processRawTensorOutput(request.results)
            }
        }
        
        if config.enableMemoryOptimization {
            return autoreleasepool { performInference() }
        } else {
            return performInference()
        }
    }
    
    private func processRawTensorOutput(_ results: [Any]?) -> [DetectedObject] {
        guard let results = results else { return [] }
        
        var detectedObjects: [DetectedObject] = []
        
        for result in results {
            if let observation = result as? VNCoreMLFeatureValueObservation {
                if let multiArray = observation.featureValue.multiArrayValue {
                    let detections = parseDetectionOutput(multiArray)
                    detectedObjects.append(contentsOf: detections)
                }
            }
        }
        
        print("📊 解析后检测数: \(detectedObjects.count)")
        
        var result = detectedObjects.filter { $0.confidence >= config.confidenceThreshold }
        
        if let labelFilter = config.labelFilter {
            let lowercaseFilter = Set(labelFilter.map { $0.lowercased() })
            result = result.filter { lowercaseFilter.contains($0.label.lowercased()) }
        }
        
        if result.count > config.maxDetections {
            result = Array(result.prefix(config.maxDetections))
        }
        
        result = applyNMS(to: result)
        
        return result
    }
    
    private func parseDetectionOutput(_ multiArray: MLMultiArray) -> [DetectedObject] {
        var detections: [DetectedObject] = []
        
        let shape = multiArray.shape
        guard shape.count >= 3 else { 
            print("⚠️ 张量形状不符合预期: \(shape)")
            return detections 
        }
        
        let numBoxes = shape[1].intValue
        
        for i in 0..<numBoxes {
            let idx0: [NSNumber] = [NSNumber(value: 0), NSNumber(value: i), NSNumber(value: 0)]
            let idx1: [NSNumber] = [NSNumber(value: 0), NSNumber(value: i), NSNumber(value: 1)]
            let idx2: [NSNumber] = [NSNumber(value: 0), NSNumber(value: i), NSNumber(value: 2)]
            let idx3: [NSNumber] = [NSNumber(value: 0), NSNumber(value: i), NSNumber(value: 3)]
            let idx4: [NSNumber] = [NSNumber(value: 0), NSNumber(value: i), NSNumber(value: 4)]
            let idx5: [NSNumber] = [NSNumber(value: 0), NSNumber(value: i), NSNumber(value: 5)]
            
            let x1 = multiArray[idx0].doubleValue
            let y1 = multiArray[idx1].doubleValue
            let w = multiArray[idx2].doubleValue
            let h = multiArray[idx3].doubleValue
            let confidence = multiArray[idx4].doubleValue
            let classId = multiArray[idx5].doubleValue
            
            guard confidence > 0 else {
                continue
            }
            
            // 模型输出是像素坐标 (x1, y1, x2, y2)，需要转换为归一化坐标 (0-1)
            // 假设输入尺寸为 640x640
            let inputSize: Double = 640.0
            let x1_norm = x1 / inputSize
            let y1_norm = y1 / inputSize
            let x2_norm = w / inputSize
            let y2_norm = h / inputSize
            
            // 转换为 x, y, width, height
            let bbox = BoundingBox(
                x: CGFloat(x1_norm),
                y: CGFloat(y1_norm),
                width: CGFloat(x2_norm - x1_norm),
                height: CGFloat(y2_norm - y1_norm)
            )
            
            let classIdInt = Int(classId)
            let label = classNames[classIdInt] ?? "class_\(classIdInt)"
            
            let object = DetectedObject(
                label: label,
                confidence: Float(confidence),
                boundingBox: bbox,
                visionObservation: nil,
                timestamp: nil
            )
            
            detections.append(object)
        }
        
        return detections
    }
    
    private func setupRequest() {
        guard let visionModel = try? VNCoreMLModel(for: model) else {
            print("❌ 无法创建 Vision 模型")
            return
        }
        
        let request = VNCoreMLRequest(model: visionModel)
        request.imageCropAndScaleOption = .scaleFit
        self.request = request
        print("✅ 推理模型加载成功\n")
    }
    
    private func processObservations(_ observations: [VNRecognizedObjectObservation]) -> [DetectedObject] {
        let allDetections = observations.map { DetectedObject(from: $0) }
        let filteredByConfidence = allDetections.filter { $0.confidence >= config.confidenceThreshold }
        
        if allDetections.count > filteredByConfidence.count {
            let filtered = allDetections.filter { $0.confidence < config.confidenceThreshold }
            for obj in filtered {
                print("⚠️  推理过滤: \(obj.label) (置信度: \(String(format: "%.3f", obj.confidence)) < 阈值: \(config.confidenceThreshold))")
            }
        }
        
        var results = filteredByConfidence
        
        if let labelFilter = config.labelFilter {
            let lowercaseFilter = Set(labelFilter.map { $0.lowercased() })
            let beforeFilter = results.count
            results = results.filter { lowercaseFilter.contains($0.label.lowercased()) }
            if beforeFilter > results.count {
                print("⚠️ 标签过滤: \(beforeFilter - results.count)个对象被过滤（不在标签列表中）")
            }
        }
        
        if results.count > config.maxDetections {
            results = Array(results.prefix(config.maxDetections))
        }
        
        results = applyNMS(to: results)
        
        return results
    }
    
    private func applyNMS(to objects: [DetectedObject]) -> [DetectedObject] {
        guard objects.count > 1 else { return objects }
        
        let sorted = objects.sorted { $0.confidence > $1.confidence }
        var selected = [DetectedObject]()
        var suppressed = Set<Int>()
        
        for (i, object) in sorted.enumerated() {
            if suppressed.contains(i) { continue }
            selected.append(object)
            
            for (j, other) in sorted.enumerated() where j > i {
                if suppressed.contains(j) { continue }
                let iou = object.boundingBox.iou(with: other.boundingBox)
                if iou > CGFloat(config.nmsThreshold) {
                    suppressed.insert(j)
                }
            }
        }
        
        return selected
    }
}
