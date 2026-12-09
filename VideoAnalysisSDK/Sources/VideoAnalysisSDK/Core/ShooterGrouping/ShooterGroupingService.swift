//
//  ShooterGroupingService.swift
//  VideoAnalysisSDK
//
//  端侧离线按进球人识别与分组服务（路线 1：V4 基线 + 出手前持球连续性 + 透视身高/体型融合 + 待确认标记）
//  流程：检测与追踪(YOLO26s) -> 篮球上升/朝筐判断 + 轻量 Pose 举手手腕匹配与持球连续性 -> 局部干净帧 OSNet + 身高/体型融合聚类
//

import Foundation
import AVFoundation
import CoreML
import Vision
import CoreImage
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public enum ShooterGroupingError: LocalizedError {
    case modelLoadFailed(String)
    case videoOpenFailed(URL)

    public var errorDescription: String? {
        switch self {
        case .modelLoadFailed(let msg): return "模型加载失败: \(msg)"
        case .videoOpenFailed(let url): return "无法打开视频文件: \(url.lastPathComponent)"
        }
    }
}

public final class ShooterGroupingService {
    private let detectorService: CoreMLInferenceService
    private let poseModel: MLModel
    private let reidModel: MLModel
    private let config: ShooterGroupingConfig
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    public init(
        detectorModelURL: URL,
        poseModelURL: URL,
        reidModelURL: URL,
        config: ShooterGroupingConfig = ShooterGroupingConfig()
    ) throws {
        self.config = config

        let mlConfig = MLModelConfiguration()
        mlConfig.computeUnits = .all

        let detMLModel = try Self.loadMLModel(at: detectorModelURL, configuration: mlConfig)
        let detConfig = InferenceConfig(
            confidenceThreshold: config.detectionConfidence,
            nmsThreshold: 0.45,
            maxDetections: 60,
            enableMemoryOptimization: true,
            debugMode: false
        )
        self.detectorService = CoreMLInferenceService(model: detMLModel, config: detConfig)
        self.poseModel = try Self.loadMLModel(at: poseModelURL, configuration: mlConfig)
        self.reidModel = try Self.loadMLModel(at: reidModelURL, configuration: mlConfig)
    }

    private static func loadMLModel(at url: URL, configuration: MLModelConfiguration) throws -> MLModel {
        do {
            if url.pathExtension == "mlmodelc" {
                return try MLModel(contentsOf: url, configuration: configuration)
            }
            let compiled = try MLModel.compileModel(at: url)
            return try MLModel(contentsOf: compiled, configuration: configuration)
        } catch {
            throw ShooterGroupingError.modelLoadFailed("\(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    // MARK: - 公开批量分组入口

    /// 对同一场次的一批已切好进球片段执行端侧射手识别与 OSNet + 身高/体型融合聚类分组
    public func groupClips(
        _ inputs: [ClipGroupingInput],
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async -> ShooterGroupingResult {
        guard !inputs.isEmpty else {
            return ShooterGroupingResult(items: [], groupCount: 0)
        }

        struct Intermediate {
            let clipId: String
            let embedding: [Float]?
            let needsReview: Bool
            let shotTimestamp: TimeInterval?
            let bestOverlap: Double
            let avatarJPEG: Data?
            let shooterStandingBoxes: [CGRect]
            let shooterSkeletonRatios: [Double]
        }

        var intermediates: [Intermediate] = []
        intermediates.reserveCapacity(inputs.count)
        var allSceneHeightSamples: [PerspectiveHeightSample] = []

        for (index, input) in inputs.enumerated() {
            let result = autoreleasepool {
                analyzeSingleClip(input)
            }
            intermediates.append(
                Intermediate(
                    clipId: input.clipId,
                    embedding: result.embedding,
                    needsReview: result.needsReview,
                    shotTimestamp: result.shotTimestamp,
                    bestOverlap: result.bestOverlap,
                    avatarJPEG: result.avatarJPEG,
                    shooterStandingBoxes: result.shooterStandingBoxes,
                    shooterSkeletonRatios: result.shooterSkeletonRatios
                )
            )
            allSceneHeightSamples.append(contentsOf: result.sceneHeightSamples)
            onProgress?(index + 1, inputs.count)
        }

        // 用整场所有站立人物样本拟合固定机位透视身高标尺
        let heightModel = PerspectiveHeightModel.fit(samples: allSceneHeightSamples)

        let validItems: [ClusterInput] = intermediates.compactMap { item in
            guard let vec = item.embedding, !vec.isEmpty else { return nil }
            let profile = BodyProfile.buildFromSamples(
                boxes: item.shooterStandingBoxes,
                skeletonRatios: item.shooterSkeletonRatios,
                heightModel: heightModel
            )
            return ClusterInput(clipId: item.clipId, vector: vec, bodyProfile: profile)
        }

        let (assignments, groupCount) = ShooterClusterer.cluster(
            items: validItems,
            threshold: config.similarityThreshold,
            heightTolerance: config.heightTolerance,
            heightPenaltyWeight: config.heightPenaltyWeight,
            buildTolerance: config.buildTolerance,
            buildPenaltyWeight: config.buildPenaltyWeight
        )

        let items = intermediates.map { item in
            let gid = assignments[item.clipId]
            return ShooterGroupingItemResult(
                clipId: item.clipId,
                groupId: gid,
                needsReview: item.needsReview || (gid == nil),
                shotTimestamp: item.shotTimestamp,
                bestOverlap: item.bestOverlap,
                avatarJPEGData: item.avatarJPEG
            )
        }

        return ShooterGroupingResult(items: items, groupCount: groupCount)
    }

    // MARK: - 单片段分析（V4 策略 + 持球连续性 + 体型采集）

    private struct FrameDetectionRecord {
        let timestamp: TimeInterval
        let bestBall: CGRect?
        let rims: [CGRect]
        let persons: [TrackedPerson]
        var ballRising: Bool = false
        var ballApproachingRim: Bool = false
    }

    private struct SingleClipOutput {
        let embedding: [Float]?
        let needsReview: Bool
        let shotTimestamp: TimeInterval?
        let bestOverlap: Double
        let avatarJPEG: Data?
        let shooterStandingBoxes: [CGRect]
        let shooterSkeletonRatios: [Double]
        let sceneHeightSamples: [PerspectiveHeightSample]
    }

    private func analyzeSingleClip(_ input: ClipGroupingInput) -> SingleClipOutput {
        let asset = AVURLAsset(url: input.videoURL)
        guard let videoTrack = asset.tracks(withMediaType: .video).first else {
            return SingleClipOutput(
                embedding: nil,
                needsReview: true,
                shotTimestamp: nil,
                bestOverlap: 1.0,
                avatarJPEG: nil,
                shooterStandingBoxes: [],
                shooterSkeletonRatios: [],
                sceneHeightSamples: []
            )
        }

        // 1. 顺序解码视频并跑 YOLO26s 检测 + SimpleIoUTracker（不缓存像素，内存恒定低占用）
        var records = decodeAndTrack(asset: asset, videoTrack: videoTrack)
        guard !records.isEmpty else {
            return SingleClipOutput(
                embedding: nil,
                needsReview: true,
                shotTimestamp: nil,
                bestOverlap: 1.0,
                avatarJPEG: nil,
                shooterStandingBoxes: [],
                shooterSkeletonRatios: [],
                sceneHeightSamples: []
            )
        }

        // 采集本切片中干净站立人物样本，供整场拟合透视身高模型
        let sceneHeightSamples = collectSceneHeightSamples(from: records)

        // 2. 确定进球时刻 t_goal
        let tGoal = input.goalTimestampInClip ?? estimateGoalTimestamp(records: records)

        // 3. 标记篮球上升起飞趋势，并判断球是否朝篮筐靠近（用于区分出手与传球）
        let rimAnchor = estimateRimAnchor(records: records)
        for i in 0..<records.count {
            guard let ballBox = records[i].bestBall else { continue }
            let by = ballBox.midY
            let upper = min(records.count, i + 4)
            if i + 1 < upper {
                for j in (i + 1)..<upper {
                    if let nextBall = records[j].bestBall {
                        if nextBall.midY < by - 0.015 {
                            records[i].ballRising = true
                        }
                        if let rimAnchor {
                            let currentDist = hypot(ballBox.midX - rimAnchor.x, by - rimAnchor.y)
                            let nextDist = hypot(nextBall.midX - rimAnchor.x, nextBall.midY - rimAnchor.y)
                            if nextDist < currentDist - 0.01 {
                                records[i].ballApproachingRim = true
                            }
                        }
                        break
                    }
                }
            }
        }

        // 4. 在 [t_goal - 2.6s, t_goal - 0.15s] 窗口内倒推，按需抽帧跑 Pose 锁定真正举手射手
        let winStart = max(0.3, tGoal - 2.6)
        // 放宽窗口末端，避免上篮/快速出手的释放点被切掉
        let winEnd = max(0.6, tGoal - 0.15)
        let candidateIndices = records.indices
            .filter { idx in
                let rec = records[idx]
                return rec.timestamp >= winStart && rec.timestamp <= winEnd && rec.bestBall != nil && !rec.persons.isEmpty
            }
            .reversed()

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)

        var shotEvents: [ShooterEvent] = []
        var firstReleaseTime: TimeInterval?
        var skeletonRatiosByTrack: [Int: [Double]] = [:]

        for recIdx in candidateIndices {
            let rec = records[recIdx]
            guard let ballBox = rec.bestBall else { continue }
            let ballCenter = CGPoint(x: ballBox.midX, y: ballBox.midY)
            if ballCenter.y < 0.14 { continue }

            guard let cgImage = extractCGImage(generator: generator, at: rec.timestamp) else { continue }
            let poses = runPoseInference(cgImage: cgImage)
            let matches = ShooterPoseScorer.scoreFrame(
                ballCenter: ballCenter,
                trackedPersons: rec.persons,
                poses: poses,
                ballRising: rec.ballRising
            )
            guard let top = matches.first else { continue }

            // 缓存本帧匹配到的人物骨架体型比，避免后续重复推理
            for person in rec.persons {
                if let matchedPose = bestMatchingPose(for: person.box, in: poses),
                   let ratio = BodyProfile.extractSkeletonBuildRatio(from: matchedPose) {
                    skeletonRatiosByTrack[person.trackId, default: []].append(ratio)
                }
            }

            // 同帧保留前 2 名分数接近的候选（避免扑防防守人手腕略近一点就把真正射手直接丢掉）
            let frameCandidates = matches.prefix(2).filter { top.score - $0.score <= 0.45 }
            for cand in frameCandidates {
                let prePossession = countPrePossessionFrames(
                    records: records,
                    beforeIndex: recIdx,
                    trackId: cand.trackId,
                    lookbackSeconds: 0.45
                )
                let ev = ShooterEvent(
                    timestamp: rec.timestamp,
                    score: cand.score,
                    trackId: cand.trackId,
                    raised: cand.raised,
                    ballRising: rec.ballRising,
                    ballApproachingRim: rec.ballApproachingRim,
                    prePossessionFrames: prePossession
                )
                shotEvents.append(ev)

                // 只有出现明确出手（举手 + 球上升 + 朝筐）时才启动早停倒计时，防止篮下防守人干扰截断三分射手
                if ShooterFinder.isRelease(ev) && firstReleaseTime == nil {
                    firstReleaseTime = rec.timestamp
                }
            }

            if let frt = firstReleaseTime, (frt - rec.timestamp) > 0.85 {
                break
            }
        }

        guard let selection = ShooterFinder.selectShooter(events: shotEvents, goalTimestamp: tGoal) else {
            return SingleClipOutput(
                embedding: nil,
                needsReview: true,
                shotTimestamp: nil,
                bestOverlap: 1.0,
                avatarJPEG: nil,
                shooterStandingBoxes: [],
                shooterSkeletonRatios: [],
                sceneHeightSamples: sceneHeightSamples
            )
        }
        let shooterTid = selection.trackId
        let tShot = selection.shotTimestamp
        let shotRaised = selection.raised

        // 记录出手时刻射手的参考框，用于在干净帧挑选阶段抑制 ID Switch 串到防守人
        let shotRefBox: CGRect? = records
            .min(by: { abs($0.timestamp - tShot) < abs($1.timestamp - tShot) })?
            .persons
            .first(where: { $0.trackId == shooterTid })?
            .box

        // 5. 仅在 tShot ± 0.75s 局部窗口内挑出最干净的最多 3 帧（缩窄窗口 + 尺寸一致性惩罚，防 ID Switch 截错头像）
        struct CleanCandidate {
            let cleanScore: Double
            let overlap: Double
            let timestamp: TimeInterval
            let box: CGRect
        }

        var cleanCandidates: [CleanCandidate] = []
        for rec in records where abs(rec.timestamp - tShot) <= 0.75 {
            guard let shooter = rec.persons.first(where: { $0.trackId == shooterTid }) else { continue }
            let others = rec.persons.filter { $0.trackId != shooterTid }.map(\.box)
            let maxOverlap = others.map { SimpleIoUTracker.overlapRatio(subject: shooter.box, other: $0) }.max() ?? 0.0
            let isNearEdge = shooter.box.minX < 0.01 || shooter.box.maxX > 0.99 || shooter.box.minY < 0.01 || shooter.box.maxY > 0.99
            let edgePenalty = isNearEdge ? 0.15 : 0.0
            let timePenalty = abs(rec.timestamp - tShot) * 0.35
            let phRatio = Double(min(shooter.box.height, 0.5))

            // 若脚底深度变化不大但身高突变 >25%，大概率发生了 ID Switch，施加重罚避免选作头像/外观特征
            var sizeJumpPenalty = 0.0
            if let refBox = shotRefBox, refBox.height > 0.04 {
                let footDelta = abs(shooter.box.maxY - refBox.maxY)
                let heightRelDiff = abs(shooter.box.height - refBox.height) / refBox.height
                if footDelta < 0.08 && heightRelDiff > 0.25 {
                    sizeJumpPenalty = 0.80
                }
            }

            let cleanScore = maxOverlap * 2.5 + edgePenalty + timePenalty + sizeJumpPenalty - 0.3 * Double(shooter.confidence) - 0.4 * phRatio
            cleanCandidates.append(CleanCandidate(cleanScore: cleanScore, overlap: maxOverlap, timestamp: rec.timestamp, box: shooter.box))
        }
        cleanCandidates.sort { $0.cleanScore < $1.cleanScore }

        var picked: [CleanCandidate] = []
        for cand in cleanCandidates {
            if picked.allSatisfy({ abs($0.timestamp - cand.timestamp) >= 0.22 }) {
                picked.append(cand)
            }
            if picked.count >= 3 { break }
        }
        if picked.isEmpty, let first = cleanCandidates.first {
            picked = [first]
        }

        let bestOverlap = picked.first?.overlap ?? 1.0
        let needsReview = (!shotRaised) || (bestOverlap > config.overlapReviewThreshold)

        // 6. 裁剪干净全身图 -> 提取 OSNet 多帧平均特征 + 生成代表头像 JPEG + 补采干净帧骨架体型比
        var cropVectors: [[Float]] = []
        var avatarJPEG: Data?
        var shooterStandingBoxes: [CGRect] = []
        var shooterSkeletonRatios = skeletonRatiosByTrack[shooterTid] ?? []

        for (idx, item) in picked.enumerated() {
            if item.overlap <= 0.20 {
                shooterStandingBoxes.append(item.box)
            }
            guard let fullImg = extractCGImage(generator: generator, at: item.timestamp) else { continue }
            guard let croppedImg = cropCGImage(fullImg, normalizedTopLeftRect: item.box) else { continue }
            if idx == 0 {
                avatarJPEG = encodeJPEG(cgImage: croppedImg, quality: 0.78)
                // 若出手阶段未采集到骨架比，在最干净的代表帧上补跑一次 Pose 提取体型比
                if shooterSkeletonRatios.isEmpty {
                    let cleanPoses = runPoseInference(cgImage: fullImg)
                    if let matchedPose = bestMatchingPose(for: item.box, in: cleanPoses),
                       let ratio = BodyProfile.extractSkeletonBuildRatio(from: matchedPose) {
                        shooterSkeletonRatios.append(ratio)
                    }
                }
            }
            if let feat = runOSNetEmbedding(croppedImage: croppedImg) {
                cropVectors.append(feat)
            }
        }

        let finalEmbedding = cropVectors.isEmpty ? nil : ShooterClusterer.averageAndNormalize(cropVectors)
        return SingleClipOutput(
            embedding: finalEmbedding,
            needsReview: needsReview || finalEmbedding == nil,
            shotTimestamp: tShot,
            bestOverlap: bestOverlap,
            avatarJPEG: avatarJPEG,
            shooterStandingBoxes: shooterStandingBoxes,
            shooterSkeletonRatios: shooterSkeletonRatios,
            sceneHeightSamples: sceneHeightSamples
        )
    }

    // MARK: - 持球连续性与透视身高样本辅助

    /// 统计在 `beforeIndex` 之前 `lookbackSeconds` 内，篮球持续靠近指定 trackId 身体的帧数
    private func countPrePossessionFrames(
        records: [FrameDetectionRecord],
        beforeIndex: Int,
        trackId: Int,
        lookbackSeconds: TimeInterval
    ) -> Int {
        guard beforeIndex > 0 else { return 0 }
        let targetTime = records[beforeIndex].timestamp
        var count = 0
        var idx = beforeIndex - 1
        while idx >= 0 {
            let rec = records[idx]
            if targetTime - rec.timestamp > lookbackSeconds { break }
            if let ball = rec.bestBall,
               let person = rec.persons.first(where: { $0.trackId == trackId }) {
                let expanded = person.box.insetBy(
                    dx: -person.box.width * 0.35,
                    dy: -person.box.height * 0.25
                )
                let ballPt = CGPoint(x: ball.midX, y: ball.midY)
                if expanded.contains(ballPt) {
                    count += 1
                }
            }
            idx -= 1
        }
        return count
    }

    /// 从切片检测记录中抽样干净站立人物，用于拟合整场透视身高标尺
    private func collectSceneHeightSamples(from records: [FrameDetectionRecord]) -> [PerspectiveHeightSample] {
        var samples: [PerspectiveHeightSample] = []
        for (idx, rec) in records.enumerated() where idx % 3 == 0 {
            for person in rec.persons {
                let box = person.box
                guard box.minX > 0.02 && box.maxX < 0.98 && box.minY > 0.02 && box.maxY < 0.98 else { continue }
                guard box.height >= 0.08 && box.height <= 0.85 else { continue }
                let ar = Double(box.width / box.height)
                guard ar >= 0.18 && ar <= 0.65 else { continue }
                let others = rec.persons.filter { $0.trackId != person.trackId }.map(\.box)
                let maxOverlap = others.map { SimpleIoUTracker.overlapRatio(subject: box, other: $0) }.max() ?? 0.0
                guard maxOverlap < 0.12 else { continue }
                samples.append(PerspectiveHeightSample(footY: Double(box.maxY), height: Double(box.height)))
            }
        }
        return samples
    }

    private func bestMatchingPose(for box: CGRect, in poses: [PoseDetection]) -> PoseDetection? {
        var bestPose: PoseDetection?
        var bestIoU: CGFloat = 0.25
        for pose in poses {
            let iou = SimpleIoUTracker.iou(box, pose.box)
            if iou > bestIoU {
                bestIoU = iou
                bestPose = pose
            }
        }
        return bestPose
    }

    // MARK: - 视频顺序解码与检测

    private func decodeAndTrack(asset: AVAsset, videoTrack: AVAssetTrack) -> [FrameDetectionRecord] {
        guard let reader = try? AVAssetReader(asset: asset) else { return [] }
        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        let trackOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: outputSettings)
        trackOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(trackOutput) else { return [] }
        reader.add(trackOutput)
        guard reader.startReading() else { return [] }

        let orientation = cgImageOrientation(for: videoTrack.preferredTransform)
        let tracker = SimpleIoUTracker(iouThreshold: 0.22, maxMissed: 8)
        var records: [FrameDetectionRecord] = []
        var frameIndex = 0

        while let sampleBuffer = trackOutput.copyNextSampleBuffer() {
            defer { frameIndex += 1 }
            if frameIndex % config.frameStride != 0 { continue }
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            let timestamp = CMTimeGetSeconds(pts)
            guard timestamp.isFinite else { continue }

            let detections = detectorService.performInference(pixelBuffer: pixelBuffer, orientation: orientation)

            var bestBall: (conf: Float, box: CGRect)?
            var rims: [CGRect] = []
            var rawPersons: [(confidence: Float, box: CGRect)] = []

            for det in detections {
                let lbl = det.label.lowercased()
                let rect = det.boundingBox.rect
                if lbl.contains("ball") {
                    if bestBall == nil || det.confidence > bestBall!.conf {
                        bestBall = (det.confidence, rect)
                    }
                } else if lbl.contains("rim") || lbl.contains("hoop") {
                    rims.append(rect)
                } else if lbl.contains("person") {
                    if rect.height >= 0.07 && rect.width >= 0.012 {
                        rawPersons.append((det.confidence, rect))
                    }
                }
            }

            let tracked = tracker.update(detections: rawPersons)
            records.append(
                FrameDetectionRecord(
                    timestamp: timestamp,
                    bestBall: bestBall?.box,
                    rims: rims,
                    persons: tracked
                )
            )
        }
        return records
    }

    /// 画面中上部篮筐框的中位点；用于估计进球时刻和判断球是否朝篮筐运动。
    private func estimateRimAnchor(records: [FrameDetectionRecord]) -> CGPoint? {
        var topRims: [CGPoint] = []
        for rec in records {
            for r in rec.rims {
                let cx = r.midX
                let cy = r.midY
                if cx >= 0.25 && cx <= 0.75 && cy <= 0.25 {
                    topRims.append(CGPoint(x: cx, y: cy))
                }
            }
        }
        guard !topRims.isEmpty else { return nil }
        let xs = topRims.map(\.x).sorted()
        let ys = topRims.map(\.y).sorted()
        return CGPoint(x: xs[xs.count / 2], y: ys[ys.count / 2])
    }

    private func estimateGoalTimestamp(records: [FrameDetectionRecord]) -> TimeInterval {
        let rimPt = estimateRimAnchor(records: records) ?? CGPoint(x: 0.5, y: 0.05)

        var bestT: TimeInterval?
        var bestDist = Double.greatestFiniteMagnitude
        for rec in records where rec.timestamp >= 2.8 && rec.timestamp <= 5.2 {
            guard let ball = rec.bestBall, ball.midY <= 0.35 else { continue }
            let d = Double(hypot(ball.midX - rimPt.x, ball.midY - rimPt.y))
            if d < bestDist {
                bestDist = d
                bestT = rec.timestamp
            }
        }
        return bestT ?? min(4.0, (records.last?.timestamp ?? 5.0) * 0.65)
    }

    // MARK: - YOLO11n-Pose CoreML 推理与 [1, 56, 8400] 解析

    private func runPoseInference(cgImage: CGImage) -> [PoseDetection] {
        guard let pb = renderToPixelBuffer(ciImage: CIImage(cgImage: cgImage), width: 640, height: 640) else {
            return []
        }
        guard let provider = try? MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: pb)]),
              let output = try? poseModel.prediction(from: provider) else {
            return []
        }
        guard let outName = output.featureNames.first,
              let multiArray = output.featureValue(for: outName)?.multiArrayValue else {
            return []
        }
        return parseYOLOPoseTensor(multiArray: multiArray, inputSize: 640.0, confThreshold: 0.20, iouThreshold: 0.45)
    }

    private func parseYOLOPoseTensor(
        multiArray: MLMultiArray,
        inputSize: CGFloat,
        confThreshold: Float,
        iouThreshold: CGFloat
    ) -> [PoseDetection] {
        // 期望形状: [1, 56, 8400]
        let shape = multiArray.shape.map { $0.intValue }
        guard shape.count == 3, shape[1] >= 56 else { return [] }
        let numAnchors = shape[2]
        let strides = multiArray.strides.map { $0.intValue }
        let chStride = strides[1]
        let anStride = strides[2]

        func readValue(ch: Int, anchor: Int) -> Float {
            let offset = ch * chStride + anchor * anStride
            switch multiArray.dataType {
            case .float32:
                return multiArray.dataPointer.assumingMemoryBound(to: Float.self)[offset]
            case .float16:
                #if arch(arm64)
                if #available(macOS 11.0, iOS 14.0, *) {
                    return Float(multiArray.dataPointer.assumingMemoryBound(to: Float16.self)[offset])
                }
                #endif
                return multiArray[offset].floatValue
            default:
                return multiArray[offset].floatValue
            }
        }

        var raw: [PoseDetection] = []
        for a in 0..<numAnchors {
            let conf = readValue(ch: 4, anchor: a)
            if conf < confThreshold { continue }

            let cx = CGFloat(readValue(ch: 0, anchor: a)) / inputSize
            let cy = CGFloat(readValue(ch: 1, anchor: a)) / inputSize
            let bw = CGFloat(readValue(ch: 2, anchor: a)) / inputSize
            let bh = CGFloat(readValue(ch: 3, anchor: a)) / inputSize
            let rect = CGRect(
                x: max(0, cx - bw * 0.5),
                y: max(0, cy - bh * 0.5),
                width: min(1, bw),
                height: min(1, bh)
            )

            var kpts: [(x: CGFloat, y: CGFloat, conf: Float)] = []
            kpts.reserveCapacity(17)
            for k in 0..<17 {
                let base = 5 + k * 3
                let kx = CGFloat(readValue(ch: base, anchor: a)) / inputSize
                let ky = CGFloat(readValue(ch: base + 1, anchor: a)) / inputSize
                let kc = readValue(ch: base + 2, anchor: a)
                kpts.append((kx, ky, kc))
            }
            raw.append(PoseDetection(box: rect, confidence: conf, keypoints: kpts))
        }

        // 轻量 NMS
        raw.sort { $0.confidence > $1.confidence }
        var kept: [PoseDetection] = []
        for cand in raw {
            let suppressed = kept.contains { SimpleIoUTracker.iou($0.box, cand.box) > iouThreshold }
            if !suppressed {
                kept.append(cand)
            }
        }
        return kept
    }

    // MARK: - OSNet CoreML 特征提取（含水平翻转 TTA）

    private func runOSNetEmbedding(croppedImage: CGImage) -> [Float]? {
        let ciOrig = CIImage(cgImage: croppedImage)
        let ciFlip = ciOrig.oriented(.upMirrored)

        var vecs: [[Float]] = []
        for ci in [ciOrig, ciFlip] {
            guard let pb = renderToPixelBuffer(ciImage: ci, width: 128, height: 256),
                  let provider = try? MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: pb)]),
                  let out = try? reidModel.prediction(from: provider),
                  let arr = out.featureValue(for: "embedding")?.multiArrayValue else {
                continue
            }
            let count = arr.count
            var vec = [Float](repeating: 0, count: count)
            switch arr.dataType {
            case .float32:
                let ptr = arr.dataPointer.assumingMemoryBound(to: Float.self)
                for i in 0..<count { vec[i] = ptr[i] }
            case .float16:
                #if arch(arm64)
                if #available(macOS 11.0, iOS 14.0, *) {
                    let ptr = arr.dataPointer.assumingMemoryBound(to: Float16.self)
                    for i in 0..<count { vec[i] = Float(ptr[i]) }
                } else {
                    for i in 0..<count { vec[i] = arr[i].floatValue }
                }
                #else
                for i in 0..<count { vec[i] = arr[i].floatValue }
                #endif
            default:
                for i in 0..<count { vec[i] = arr[i].floatValue }
            }
            vecs.append(ShooterClusterer.l2Normalize(vec))
        }

        guard !vecs.isEmpty else { return nil }
        return ShooterClusterer.averageAndNormalize(vecs)
    }

    // MARK: - 图像辅助工具

    private func extractCGImage(generator: AVAssetImageGenerator, at seconds: TimeInterval) -> CGImage? {
        let cmTime = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        return try? generator.copyCGImage(at: cmTime, actualTime: nil)
    }

    private func cropCGImage(_ image: CGImage, normalizedTopLeftRect rect: CGRect) -> CGImage? {
        let w = CGFloat(image.width)
        let h = CGFloat(image.height)
        let pxRect = CGRect(
            x: max(0, min(w - 1, rect.origin.x * w)),
            y: max(0, min(h - 1, rect.origin.y * h)),
            width: max(2, min(w, rect.width * w)),
            height: max(2, min(h, rect.height * h))
        ).intersection(CGRect(x: 0, y: 0, width: w, height: h))
        guard !pxRect.isNull && !pxRect.isEmpty else { return nil }
        return image.cropping(to: pxRect)
    }

    private func renderToPixelBuffer(ciImage: CIImage, width: Int, height: Int) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pb = pixelBuffer else { return nil }

        let extent = ciImage.extent
        guard extent.width > 0 && extent.height > 0 else { return nil }
        let scaleX = CGFloat(width) / extent.width
        let scaleY = CGFloat(height) / extent.height
        let scaled = ciImage
            .transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))

        ciContext.render(scaled, to: pb)
        return pb
    }

    private func encodeJPEG(cgImage: CGImage, quality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(dest, cgImage, options)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    private func cgImageOrientation(for transform: CGAffineTransform) -> CGImagePropertyOrientation {
        if transform.a == 0 && transform.b == 1.0 && transform.c == -1.0 && transform.d == 0 {
            return .right
        } else if transform.a == 0 && transform.b == -1.0 && transform.c == 1.0 && transform.d == 0 {
            return .left
        } else if transform.a == -1.0 && transform.b == 0 && transform.c == 0 && transform.d == -1.0 {
            return .down
        }
        return .up
    }
}
