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
    private var modelInputSize: CGSize = CGSize(width: 640, height: 640)
    private var classNames: [Int: String] = [:]
    private var activeLabelFilter: Set<String>?
    private var activeTopLeftROI: CGRect?
    private let filterLock = NSLock()

    public init(model: MLModel, config: InferenceConfig = .default) {
        self.model = model
        self.config = config
        self.activeLabelFilter = config.labelFilter.map { Set($0.map { $0.lowercased() }) }
        if config.debugMode {
            print("\n🧠 初始化推理服务")
            print("   • 置信度阈值: \(config.confidenceThreshold)")
            print("   • NMS阈值: \(config.nmsThreshold)")
            print("   • 最大检测数: \(config.maxDetections)")
            print("   • 内存优化: \(config.enableMemoryOptimization ? "开启" : "关闭")")
            if let filter = config.labelFilter {
                print("   • 标签过滤: \(filter.joined(separator: ", "))")
            }
        }
        detectModelOutputType()
        setupRequest()
    }

    private func detectModelOutputType() {
        let outputDescriptions = model.modelDescription.outputDescriptionsByName
        if config.debugMode {
            print("\n📤 模型输出分析:")
        }

        for (name, _) in outputDescriptions {
            if config.debugMode {
                print("   • \(name): \(name)")
            }
            if name.hasPrefix("var_") || name.contains("output") {
                isNMSModel = false
            }
        }

        for (_, inputDesc) in model.modelDescription.inputDescriptionsByName {
            if let constraint = inputDesc.imageConstraint,
               constraint.pixelsWide > 0,
               constraint.pixelsHigh > 0 {
                modelInputSize = CGSize(width: constraint.pixelsWide, height: constraint.pixelsHigh)
                break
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
            classNames = [0: "basketball", 1: "rim", 2: "person", 3: "hoop"]
        }

        if config.debugMode {
            if !classNames.isEmpty {
                print("   • 类别: \(classNames.values.joined(separator: ", "))")
            }
            print("   • 模型类型: \(isNMSModel ? "NMS 模式" : "原始张量模式")")
        }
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
        
        if config.debugMode && !classNames.isEmpty {
            print("   • 类别: \(classNames.values.joined(separator: ", "))")
        }
    }

    public func performInference(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation = .up
    ) -> [DetectedObject] {
        guard let request = self.request else { return [] }

        let bufW = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
        let bufH = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
        let swapsAxes = (orientation == .left || orientation == .right || orientation == .leftMirrored || orientation == .rightMirrored)
        let orientedSize = swapsAxes ? CGSize(width: bufH, height: bufW) : CGSize(width: bufW, height: bufH)

        let performInference = {
            let handler = VNImageRequestHandler(
                cvPixelBuffer: pixelBuffer,
                orientation: orientation
            )

            do {
                try handler.perform([request])
            } catch {
                if self.config.debugMode {
                    print("⚠️ VideoAnalysisSDK: 推理失败 - \(error.localizedDescription)")
                }
                return [DetectedObject]()
            }

            if self.isNMSModel {
                let observations = (request.results as? [VNRecognizedObjectObservation]) ?? []
                return self.processObservations(observations)
            } else {
                return self.processRawTensorOutput(request.results, orientedImageSize: orientedSize)
            }
        }
        
        if config.enableMemoryOptimization {
            return autoreleasepool { performInference() }
        } else {
            return performInference()
        }
    }
    
    public func updateLabelFilter(_ labels: Set<String>?) {
        filterLock.lock()
        activeLabelFilter = labels.map { Set($0.map { $0.lowercased() }) }
        filterLock.unlock()
    }

    public func updateRegionOfInterest(_ topLeftNormalizedRect: CGRect?) {
        filterLock.lock()
        defer { filterLock.unlock() }

        if let rect = topLeftNormalizedRect {
            let clamped = rect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            if clamped.width > 0.08 && clamped.height > 0.08 {
                activeTopLeftROI = clamped
                // Vision 的 regionOfInterest 原点在左下角
                let visionBottomLeft = CGRect(
                    x: clamped.origin.x,
                    y: 1.0 - clamped.origin.y - clamped.height,
                    width: clamped.width,
                    height: clamped.height
                )
                request?.regionOfInterest = visionBottomLeft
                return
            }
        }
        activeTopLeftROI = nil
        request?.regionOfInterest = CGRect(x: 0, y: 0, width: 1, height: 1)
    }

    private func currentLabelFilter() -> Set<String>? {
        filterLock.lock()
        defer { filterLock.unlock() }
        return activeLabelFilter
    }

    private func currentROI() -> CGRect? {
        filterLock.lock()
        defer { filterLock.unlock() }
        return activeTopLeftROI
    }

    internal static func clampNormalizedBoundingBox(_ box: BoundingBox) -> BoundingBox {
        let x1 = min(max(0, box.x), 1)
        let y1 = min(max(0, box.y), 1)
        let x2 = min(max(0, box.x + box.width), 1)
        let y2 = min(max(0, box.y + box.height), 1)
        return BoundingBox(
            x: x1,
            y: y1,
            width: max(0, x2 - x1),
            height: max(0, y2 - y1)
        )
    }

    private func remapIfNeeded(_ object: DetectedObject, roi: CGRect?) -> DetectedObject {
        let clampedLocal = Self.clampNormalizedBoundingBox(object.boundingBox)
        let mapped: BoundingBox
        if let roi = roi {
            mapped = Self.clampNormalizedBoundingBox(BoundingBox(
                x: roi.origin.x + clampedLocal.x * roi.width,
                y: roi.origin.y + clampedLocal.y * roi.height,
                width: clampedLocal.width * roi.width,
                height: clampedLocal.height * roi.height
            ))
        } else {
            mapped = clampedLocal
        }
        return DetectedObject(
            label: object.label,
            confidence: object.confidence,
            boundingBox: mapped,
            visionObservation: object.visionObservation,
            timestamp: object.timestamp
        )
    }

    private func processRawTensorOutput(_ results: [Any]?, orientedImageSize: CGSize) -> [DetectedObject] {
        guard let results = results else { return [] }
        let roi = currentROI()

        var detectedObjects: [DetectedObject] = []

        for result in results {
            if let observation = result as? VNCoreMLFeatureValueObservation {
                if let multiArray = observation.featureValue.multiArrayValue {
                    let detections = parseDetectionOutput(multiArray, roi: roi, orientedImageSize: orientedImageSize)
                    detectedObjects.append(contentsOf: detections)
                }
            }
        }

        var result = detectedObjects.filter { $0.confidence >= config.confidenceThreshold }

        if let lowercaseFilter = currentLabelFilter() {
            result = result.filter { lowercaseFilter.contains($0.label.lowercased()) }
        }

        if result.count > config.maxDetections {
            result = Array(result.prefix(config.maxDetections))
        }

        result = applyNMS(to: result)

        return result
    }

    private func parseDetectionOutput(_ multiArray: MLMultiArray, roi: CGRect?, orientedImageSize: CGSize) -> [DetectedObject] {
        var detections: [DetectedObject] = []

        let shape = multiArray.shape
        guard shape.count >= 3 else {
            if config.debugMode {
                print("⚠️ 张量形状不符合预期: \(shape)")
            }
            return detections
        }

        let numBoxes = shape[1].intValue
        let numCols = shape[2].intValue
        guard numCols >= 6 else { return detections }

        let strides = multiArray.strides
        let s1 = strides[1].intValue
        let s2 = strides[2].intValue
        let minConf = Double(config.confidenceThreshold)

        // 精确还原 Vision .scaleFit 等比居中缩放产生的 Letterbox 灰边偏移，确保全幅与局部 ROI 坐标 100% 对齐
        let inputW = Double(max(1.0, modelInputSize.width))
        let inputH = Double(max(1.0, modelInputSize.height))
        let cropPixelW = Double(max(1.0, (roi?.width ?? 1.0) * max(1.0, orientedImageSize.width)))
        let cropPixelH = Double(max(1.0, (roi?.height ?? 1.0) * max(1.0, orientedImageSize.height)))
        let fitScale = min(inputW / cropPixelW, inputH / cropPixelH)
        let scaledW = max(1e-6, cropPixelW * fitScale)
        let scaledH = max(1e-6, cropPixelH * fitScale)
        let padX = (inputW - scaledW) * 0.5
        let padY = (inputH - scaledH) * 0.5

        // 指针直读 Float32/Double 张量，避免每帧数万次 [NSNumber] 堆分配与 ObjC 派发
        if multiArray.dataType == .float32 {
            let ptr = multiArray.dataPointer.assumingMemoryBound(to: Float32.self)
            for i in 0..<numBoxes {
                let base = i * s1
                let confidence = Double(ptr[base + 4 * s2])
                guard confidence >= minConf else { continue }

                let x1 = (Double(ptr[base]) - padX) / scaledW
                let y1 = (Double(ptr[base + s2]) - padY) / scaledH
                let x2 = (Double(ptr[base + 2 * s2]) - padX) / scaledW
                let y2 = (Double(ptr[base + 3 * s2]) - padY) / scaledH
                let classIdInt = Int(ptr[base + 5 * s2])

                let bbox = BoundingBox(
                    x: CGFloat(x1),
                    y: CGFloat(y1),
                    width: CGFloat(max(0, x2 - x1)),
                    height: CGFloat(max(0, y2 - y1))
                )
                let label = classNames[classIdInt] ?? "class_\(classIdInt)"
                let obj = DetectedObject(
                    label: label,
                    confidence: Float(confidence),
                    boundingBox: bbox,
                    visionObservation: nil,
                    timestamp: nil
                )
                detections.append(remapIfNeeded(obj, roi: roi))
            }
            return detections
        } else if multiArray.dataType == .double {
            let ptr = multiArray.dataPointer.assumingMemoryBound(to: Double.self)
            for i in 0..<numBoxes {
                let base = i * s1
                let confidence = ptr[base + 4 * s2]
                guard confidence >= minConf else { continue }

                let x1 = (ptr[base] - padX) / scaledW
                let y1 = (ptr[base + s2] - padY) / scaledH
                let x2 = (ptr[base + 2 * s2] - padX) / scaledW
                let y2 = (ptr[base + 3 * s2] - padY) / scaledH
                let classIdInt = Int(ptr[base + 5 * s2])

                let bbox = BoundingBox(
                    x: CGFloat(x1),
                    y: CGFloat(y1),
                    width: CGFloat(max(0, x2 - x1)),
                    height: CGFloat(max(0, y2 - y1))
                )
                let label = classNames[classIdInt] ?? "class_\(classIdInt)"
                let obj = DetectedObject(
                    label: label,
                    confidence: Float(confidence),
                    boundingBox: bbox,
                    visionObservation: nil,
                    timestamp: nil
                )
                detections.append(remapIfNeeded(obj, roi: roi))
            }
            return detections
        }

        // Float16 等其他类型的安全回退分支
        for i in 0..<numBoxes {
            let idx4: [NSNumber] = [0, NSNumber(value: i), 4]
            let confidence = multiArray[idx4].doubleValue
            guard confidence >= minConf else { continue }

            let x1 = (multiArray[[0, NSNumber(value: i), 0] as [NSNumber]].doubleValue - padX) / scaledW
            let y1 = (multiArray[[0, NSNumber(value: i), 1] as [NSNumber]].doubleValue - padY) / scaledH
            let x2 = (multiArray[[0, NSNumber(value: i), 2] as [NSNumber]].doubleValue - padX) / scaledW
            let y2 = (multiArray[[0, NSNumber(value: i), 3] as [NSNumber]].doubleValue - padY) / scaledH
            let classIdInt = Int(multiArray[[0, NSNumber(value: i), 5] as [NSNumber]].doubleValue)

            let bbox = BoundingBox(
                x: CGFloat(x1),
                y: CGFloat(y1),
                width: CGFloat(max(0, x2 - x1)),
                height: CGFloat(max(0, y2 - y1))
            )
            let label = classNames[classIdInt] ?? "class_\(classIdInt)"
            let obj = DetectedObject(
                label: label,
                confidence: Float(confidence),
                boundingBox: bbox,
                visionObservation: nil,
                timestamp: nil
            )
            detections.append(remapIfNeeded(obj, roi: roi))
        }

        return detections
    }

    private func setupRequest() {
        guard let visionModel = try? VNCoreMLModel(for: model) else {
            if config.debugMode {
                print("❌ 无法创建 Vision 模型")
            }
            return
        }

        let request = VNCoreMLRequest(model: visionModel)
        request.imageCropAndScaleOption = .scaleFit
        self.request = request
        if config.debugMode {
            print("✅ 推理模型加载成功\n")
        }
    }

    private func processObservations(_ observations: [VNRecognizedObjectObservation]) -> [DetectedObject] {
        let roi = currentROI()
        let allDetections = observations.map { remapIfNeeded(DetectedObject(from: $0), roi: roi) }
        let filteredByConfidence = allDetections.filter { $0.confidence >= config.confidenceThreshold }

        if config.debugMode && allDetections.count > filteredByConfidence.count {
            let filtered = allDetections.filter { $0.confidence < config.confidenceThreshold }
            for obj in filtered {
                print("⚠️  推理过滤: \(obj.label) (置信度: \(String(format: "%.3f", obj.confidence)) < 阈值: \(config.confidenceThreshold))")
            }
        }
        
        var results = filteredByConfidence
        
        if let lowercaseFilter = currentLabelFilter() {
            results = results.filter { lowercaseFilter.contains($0.label.lowercased()) }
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
                guard object.label.lowercased() == other.label.lowercased() else { continue }
                let iou = object.boundingBox.iou(with: other.boundingBox)
                if iou > CGFloat(config.nmsThreshold) {
                    suppressed.insert(j)
                }
            }
        }
        
        return selected
    }
}
