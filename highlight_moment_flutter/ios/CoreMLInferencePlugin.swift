import Flutter
import UIKit
import CoreML
import Vision

/// CoreML 推理插件
class CoreMLInferencePlugin: NSObject, FlutterPlugin {
    
    private var model: VNCoreMLModel?
    private var inputSize: Int = 640
    private let classLabels = ["basketball", "rim"]
    
    static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(
            name: "com.highlightmoment/coreml",
            binaryMessenger: registrar.messenger()
        )
        let instance = CoreMLInferencePlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
    }
    
    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "loadModel":
            handleLoadModel(call, result: result)
        case "detect":
            handleDetect(call, result: result)
        case "dispose":
            handleDispose(result: result)
        default:
            result(FlutterMethodNotImplemented)
        }
    }
    
    // MARK: - Load Model
    
    private func handleLoadModel(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let args = call.arguments as? [String: Any],
              let modelName = args["modelName"] as? String else {
            result(["success": false, "error": "Invalid arguments"])
            return
        }
        
        inputSize = args["inputSize"] as? Int ?? 640
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                // 尝试加载 mlmodelc（编译后的模型）
                guard let modelURL = Bundle.main.url(forResource: modelName, withExtension: "mlmodelc") ??
                                     Bundle.main.url(forResource: modelName, withExtension: "mlpackage") else {
                    DispatchQueue.main.async {
                        result(["success": false, "error": "Model file not found: \(modelName)"])
                    }
                    return
                }
                
                // 配置模型
                let config = MLModelConfiguration()
                config.computeUnits = .all  // 使用所有可用计算单元（CPU + GPU + Neural Engine）
                
                // 加载模型
                let mlModel = try MLModel(contentsOf: modelURL, configuration: config)
                self?.model = try VNCoreMLModel(for: mlModel)
                
                let computeUnits: String
                switch config.computeUnits {
                case .all: computeUnits = "All (CPU + GPU + Neural Engine)"
                case .cpuAndGPU: computeUnits = "CPU + GPU"
                case .cpuOnly: computeUnits = "CPU Only"
                case .cpuAndNeuralEngine: computeUnits = "CPU + Neural Engine"
                @unknown default: computeUnits = "Unknown"
                }
                
                DispatchQueue.main.async {
                    result([
                        "success": true,
                        "computeUnits": computeUnits
                    ])
                }
            } catch {
                DispatchQueue.main.async {
                    result(["success": false, "error": error.localizedDescription])
                }
            }
        }
    }
    
    // MARK: - Detect
    
    private func handleDetect(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let model = model else {
            result(["success": false, "error": "Model not loaded"])
            return
        }
        
        guard let args = call.arguments as? [String: Any],
              let imageBytes = args["imageBytes"] as? FlutterStandardTypedData,
              let width = args["width"] as? Int,
              let height = args["height"] as? Int else {
            result(["success": false, "error": "Invalid arguments"])
            return
        }
        
        let confThreshold = args["confThreshold"] as? Double ?? 0.25
        let iouThreshold = args["iouThreshold"] as? Double ?? 0.45
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            // 将字节数据转换为 CGImage
            guard let cgImage = self.createCGImage(from: imageBytes.data, width: width, height: height) else {
                DispatchQueue.main.async {
                    result(["success": false, "error": "Failed to create image"])
                }
                return
            }
            
            // 创建 Vision 请求
            let request = VNCoreMLRequest(model: model) { request, error in
                if let error = error {
                    DispatchQueue.main.async {
                        result(["success": false, "error": error.localizedDescription])
                    }
                    return
                }
                
                // 解析结果
                let detections = self.parseResults(
                    request.results,
                    confThreshold: confThreshold,
                    iouThreshold: iouThreshold
                )
                
                DispatchQueue.main.async {
                    result([
                        "success": true,
                        "detections": detections
                    ])
                }
            }
            
            request.imageCropAndScaleOption = .scaleFill
            
            // 执行推理
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
            } catch {
                DispatchQueue.main.async {
                    result(["success": false, "error": error.localizedDescription])
                }
            }
        }
    }
    
    // MARK: - Parse Results
    
    private func parseResults(_ results: [Any]?, confThreshold: Double, iouThreshold: Double) -> [[String: Any]] {
        var detections: [[String: Any]] = []
        
        // 处理 VNRecognizedObjectObservation（YOLO 输出）
        if let observations = results as? [VNRecognizedObjectObservation] {
            for observation in observations {
                guard let topLabel = observation.labels.first,
                      topLabel.confidence >= Float(confThreshold) else {
                    continue
                }
                
                let boundingBox = observation.boundingBox
                
                // 查找类别 ID
                let classId = classLabels.firstIndex(of: topLabel.identifier) ?? 0
                
                detections.append([
                    "classId": classId,
                    "confidence": Double(topLabel.confidence),
                    "x": boundingBox.origin.x,
                    "y": 1.0 - boundingBox.origin.y - boundingBox.height,  // Vision 坐标系转换
                    "width": boundingBox.width,
                    "height": boundingBox.height
                ])
            }
        }
        
        // 应用 NMS
        return nonMaxSuppression(detections, iouThreshold: iouThreshold)
    }
    
    // MARK: - NMS
    
    private func nonMaxSuppression(_ detections: [[String: Any]], iouThreshold: Double) -> [[String: Any]] {
        guard !detections.isEmpty else { return [] }
        
        // 按置信度排序
        let sorted = detections.sorted {
            ($0["confidence"] as? Double ?? 0) > ($1["confidence"] as? Double ?? 0)
        }
        
        var results: [[String: Any]] = []
        var suppressed = [Bool](repeating: false, count: sorted.count)
        
        for i in 0..<sorted.count {
            if suppressed[i] { continue }
            results.append(sorted[i])
            
            for j in (i + 1)..<sorted.count {
                if suppressed[j] { continue }
                if sorted[i]["classId"] as? Int != sorted[j]["classId"] as? Int { continue }
                
                let iou = calculateIoU(sorted[i], sorted[j])
                if iou > iouThreshold {
                    suppressed[j] = true
                }
            }
        }
        
        return results
    }
    
    private func calculateIoU(_ a: [String: Any], _ b: [String: Any]) -> Double {
        let ax = a["x"] as? Double ?? 0
        let ay = a["y"] as? Double ?? 0
        let aw = a["width"] as? Double ?? 0
        let ah = a["height"] as? Double ?? 0
        
        let bx = b["x"] as? Double ?? 0
        let by = b["y"] as? Double ?? 0
        let bw = b["width"] as? Double ?? 0
        let bh = b["height"] as? Double ?? 0
        
        let x1 = max(ax, bx)
        let y1 = max(ay, by)
        let x2 = min(ax + aw, bx + bw)
        let y2 = min(ay + ah, by + bh)
        
        let intersection = max(0, x2 - x1) * max(0, y2 - y1)
        let areaA = aw * ah
        let areaB = bw * bh
        let union = areaA + areaB - intersection
        
        return union > 0 ? intersection / union : 0
    }
    
    // MARK: - Image Conversion
    
    private func createCGImage(from data: Data, width: Int, height: Int) -> CGImage? {
        // 假设输入是 RGB 格式
        let bytesPerPixel = 3
        let bytesPerRow = width * bytesPerPixel
        
        guard data.count >= width * height * bytesPerPixel else {
            // 如果数据不足，尝试解码为图像
            if let image = UIImage(data: data)?.cgImage {
                return image
            }
            return nil
        }
        
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        
        guard let provider = CGDataProvider(data: data as CFData) else {
            return nil
        }
        
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: bytesPerPixel * 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
    
    // MARK: - Dispose
    
    private func handleDispose(result: @escaping FlutterResult) {
        model = nil
        result(["success": true])
    }
}
