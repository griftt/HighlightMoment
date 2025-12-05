import Foundation
import Vision
import CoreML
import AVFoundation

// 把之前的逻辑封装在这个类里
class AutoMPSDetectorSwift: NSObject {
    
    // ==================== 🔧 调试开关 ====================
    let debugMode = true // 开启后会打印每一帧识别到了什么，方便排查
    
    // ==================== ⚙️ 配置 ====================
    static let OUTPUT_DIR = FileManager.default.temporaryDirectory.path
    
    // ⚠️ 重点：调低置信度阈值，防止漏检
    let confThresRimInit: Float = 0.15 // 降低篮筐阈值，先保证能锁到
    let confThresBall: Float = 0.10    // 降低篮球阈值
    let calibrationSamples = 30
    let shotWindow: TimeInterval = 2.5
    let shotCooldown: TimeInterval = 3.0
    
    // 状态变量
    private var isCalibrated = false
    private var calibrationBuffer: [CGRect] = []
    private var rimBox: CGRect?
    private var highLine: CGFloat = 0.0
    private var goalZone: CGRect?
    
    private var lastInteractionTs: TimeInterval = -10.0
    private var lastShotTs: TimeInterval = -10.0
    private var shotCount = 0
    
    private var request: VNCoreMLRequest?
    private var videoURL: URL
    private var outputFolder: URL
    private let exportGroup = DispatchGroup()
    
    // 添加一个用于同步访问的状态变量
    private let processingQueue = DispatchQueue(label: "com.highlightmoment.processing", qos: .userInitiated)
    
    init(videoURL: URL, outputDir: String, model: MLModel) {
        self.videoURL = videoURL
        self.outputFolder = URL(fileURLWithPath: outputDir)
        super.init()
        try? FileManager.default.createDirectory(at: self.outputFolder, withIntermediateDirectories: true)
        self.setupModel(model: model)
    }
    
    private func setupModel(model: MLModel) {
        do {
            let visionModel = try VNCoreMLModel(for: model)
            self.request = VNCoreMLRequest(model: visionModel) { [weak self] request, error in
                // 确保在处理回调时对象仍然存在
                guard let strongSelf = self else { return }
                
                // 在专用队列中处理推理结果，避免并发问题
                strongSelf.processingQueue.async {
                    if let error = error {
                        print("❌ 模型推理错误: \(error)")
                        return
                    }
                    strongSelf.handleInference(request: request)
                }
            }
            
            // ⚠️ 关键修改 1: 图片输入调整
            // scaleFit: 保持长宽比（加黑边），对应 Python 的 Letterbox。
            // scaleFill: 强制拉伸到 640x640。
            // 建议：如果 Python 里没做特殊处理，先用 scaleFill；如果效果不好，改 scaleFit
            self.request?.imageCropAndScaleOption = .scaleFit
            
        } catch {
            print("❌ 模型初始化失败: \(error)")
        }
    }
    
    func run() {
        print("🎬 开始分析: \(videoURL.lastPathComponent)")
        let asset = AVAsset(url: videoURL)
        guard let reader = try? AVAssetReader(asset: asset) else { 
            print("❌ 无法创建 AVAssetReader")
            return 
        }
        guard let track = asset.tracks(withMediaType: .video).first else { 
            print("❌ 视频轨道为空")
            return 
        }
        
        let outputSettings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        reader.add(readerOutput)
        
        guard reader.startReading() else {
            print("❌ 读取器启动失败")
            return
        }
        
        var frameIndex = 0
        
        while let sampleBuffer = readerOutput.copyNextSampleBuffer() {
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }
            let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
            
            // 只有锁定了篮筐才跳帧，没锁定时每帧都跑，为了快速初始化
            if isCalibrated && frameIndex % 3 != 0 {
                frameIndex += 1
                continue
            }
            
            // 使用同步队列确保线程安全
            processingQueue.sync {
                self.request?.u.customUserObject = timestamp as NSNumber
                let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up)
                try? handler.perform([self.request!])
            }
            
            frameIndex += 1
        }
        
        // 等待所有导出任务完成
        exportGroup.wait(timeout: .now() + 30) // 最多等待30秒
        print("✅ 分析结束")
    }
    
    private func handleInference(request: VNRequest) {
        guard let results = request.results as? [VNRecognizedObjectObservation],
              let currentTimeNum = request.u.customUserObject as? NSNumber else { 
                  return 
              }
        let currentTime = currentTimeNum.doubleValue
        
        // 1. 获取所有结果，不设阈值过滤
        let allObservations = results
            .filter { $0.confidence > 0.01 } // 只要大于 1% 就打印出来看看
            
        // ⚠️ 关键修改 2: 调试打印
        // 如果你什么都识别不到，看这里的控制台输出！
        if debugMode && !isCalibrated && Int(currentTime * 10) % 10 == 0 {
            print("----- 当前帧调试 -----")
            for obs in allObservations {
                let label = obs.labels.first?.identifier ?? "unknown"
                let conf = obs.confidence
                // 打印 label 和 分数
                print("📦 检测到: \(label) | 分数: \(String(format: "%.3f", conf))")
            }
            print("--------------------")
        }
        
        if !isCalibrated {
            performCalibration(results: results)
        } else {
            checkZones(results: results, currentTime: currentTime)
        }
    }
    
    private func performCalibration(results: [VNRecognizedObjectObservation]) {
        // ⚠️ 关键修改 3: 模糊匹配 Label
        // 很多模型导出后 label 变成了 "0", "class_0", "rim", "hoop" 等
        // 这里把所有可能的篮筐名字都加上
        let potentialRims = ["rim", "1", "hoop", "basket", "class_1"]
        
        let rims = results.filter { $0.confidence > confThresRimInit }
                          .filter { obs in
                              guard let firstLabel = obs.labels.first else { return false }
                              let label = firstLabel.identifier.lowercased()
                              return potentialRims.contains(label)
                          }
        
        if let bestRim = rims.max(by: { $0.confidence < $1.confidence }) {
            calibrationBuffer.append(bestRim.boundingBox)
            print("🟢 收集篮筐样本: \(calibrationBuffer.count)/\(calibrationSamples)")
        }
        
        if calibrationBuffer.count >= calibrationSamples {
            // 计算平均框
            let count = CGFloat(calibrationBuffer.count)
            let avgX = calibrationBuffer.map{$0.origin.x}.reduce(0, +) / count
            let avgY = calibrationBuffer.map{$0.origin.y}.reduce(0, +) / count
            let avgW = calibrationBuffer.map{$0.size.width}.reduce(0, +) / count
            let avgH = calibrationBuffer.map{$0.size.height}.reduce(0, +) / count
            
            let lockedBox = CGRect(x: avgX, y: avgY, width: avgW, height: avgH)
            self.rimBox = lockedBox
            
            // ⚠️ 坐标修正：Vision 左下角是0。
            // 篮筐"上方"是 y > maxY
            self.highLine = lockedBox.maxY
            
            // 进球判定区：篮筐下方
            // Vision坐标：yMin 是篮筐底部，再减去 offset 就是下方
            let goalOffset = 0.15
            self.goalZone = CGRect(x: lockedBox.minX - 0.05,
                                   y: lockedBox.minY - goalOffset,
                                   width: lockedBox.width + 0.1,
                                   height: goalOffset)
            
            self.isCalibrated = true
            print("✅ 锁定篮筐成功! Box: \(lockedBox)")
        }
    }
    
    private func checkZones(results: [VNRecognizedObjectObservation], currentTime: TimeInterval) {
        if currentTime - lastShotTs < shotCooldown { return }
        
        // ⚠️ 关键修改 4: 模糊匹配篮球 Label
        let potentialBalls = ["ball", "0", "basketball", "sport ball", "class_0"]
        
        let balls = results.filter { $0.confidence > confThresBall }
                           .filter { obs in
                               guard let firstLabel = obs.labels.first else { return false }
                               let label = firstLabel.identifier.lowercased()
                               return potentialBalls.contains(label)
                           }
        
        var ballInGoal = false
        
        for ball in balls {
            let center = CGPoint(x: ball.boundingBox.midX, y: ball.boundingBox.midY)
            
            if let rim = self.rimBox, let goal = self.goalZone {
                // 调试：打印篮球高度位置
                // print("Ball Y: \(center.y) | Rim Top: \(self.highLine)")
                
                // 逻辑：球在篮筐上方 (Y > highLine) 或者 与篮筐重叠
                if center.y > self.highLine || rim.contains(center) {
                    self.lastInteractionTs = currentTime
                }
                
                // 逻辑：球在进球区域
                if goal.contains(center) {
                    ballInGoal = true
                }
            }
        }
        
        if ballInGoal {
            let timeDiff = currentTime - lastInteractionTs
            // 这里的窗口时间逻辑：球从接触篮筐到进入下方区域，时间不能太长也不能太短
            if timeDiff > 0.05 && timeDiff < shotWindow {
                triggerGoal(time: currentTime)
            }
        }
    }
    
    // ... triggerGoal 和 exportClip 保持不变 ...
    private func triggerGoal(time: TimeInterval) {
        self.shotCount += 1
        self.lastShotTs = time
        print("🏀 [进球!] 时间: \(String(format: "%.2f", time))s")
        let outUrl = outputFolder.appendingPathComponent("goal_\(shotCount)_\(Int(time))s.mp4")
        exportGroup.enter()
        self.exportClip(start: time - 4.0, duration: 6.0, outputURL: outUrl) { 
            self.exportGroup.leave() 
        }
    }
    
    private func exportClip(start: Double, duration: Double, outputURL: URL, completion: @escaping () -> Void) {
        let asset = AVAsset(url: videoURL)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { 
            print("❌ 无法创建导出会话")
            completion()
            return 
        }
        session.outputURL = outputURL
        session.outputFileType = .mp4
        session.timeRange = CMTimeRange(start: CMTime(seconds: max(0, start), preferredTimescale: 600), duration: CMTime(seconds: duration, preferredTimescale: 600))
        if FileManager.default.fileExists(atPath: outputURL.path) { 
            try? FileManager.default.removeItem(at: outputURL) 
        }
        session.exportAsynchronously {
            DispatchQueue.main.async {
                switch session.status {
                case .completed:
                    print("✅ 视频已保存: \(outputURL.lastPathComponent)")
                case .failed:
                    print("❌ 导出失败: \(session.error?.localizedDescription ?? "未知错误")")
                case .cancelled:
                    print("⏹️ 导出已取消")
                default:
                    print("⚠️ 导出状态: \(session.status)")
                }
                completion()
            }
        }
    }
}