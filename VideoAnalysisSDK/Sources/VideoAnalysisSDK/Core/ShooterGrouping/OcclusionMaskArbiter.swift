//
//  OcclusionMaskArbiter.swift
//  VideoAnalysisSDK
//
//  方案 A 第二级：篮下混战局部掩码仲裁
//  - `OcclusionConflictDetector`：逐帧找出「贴身重叠的 2~4 人」连通分量（纯算法，可单测）
//  - `OcclusionMaskArbiter`：仲裁器协议，方案 A（Vision 原生人体实例 Mask）与方案 B（EdgeTAM）共用
//  - `VisionMaskArbiter`：对冲突组内每人的裁片做人体实例 Mask 提纯 + 融合 ReID，再做小规模全局最优匹配
//

import Foundation
import CoreGraphics
import CoreImage

/// 一次混战冲突：互相重叠的若干检测框与候选轨迹
public struct OcclusionConflictGroup: Sendable {
    public let trackIds: [Int]
    public let detectionIndices: [Int]
    public let timestamp: TimeInterval

    public init(trackIds: [Int], detectionIndices: [Int], timestamp: TimeInterval) {
        self.trackIds = trackIds
        self.detectionIndices = detectionIndices
        self.timestamp = timestamp
    }
}

/// 冲突仲裁结果：一组高置信的「轨迹 → 检测框」匹配
public typealias ArbiterMatchPairs = [(trackId: Int, detIndex: Int)]

public protocol OcclusionMaskArbiter: AnyObject {
    /// 混战开始时记录干净帧的初始状态（方案 A 记录干净外观特征；方案 B 初始化 EdgeTAM Memory Bank）
    func beginConflict(group: OcclusionConflictGroup, frame: CGImage, tracks: [Int: FullGameTrack])
    /// 混战持续期间逐帧仲裁，返回高置信的匹配对
    func resolveFrame(
        group: OcclusionConflictGroup,
        frame: CGImage,
        detections: [ByteTrackDetection],
        tracks: [Int: FullGameTrack]
    ) -> ArbiterMatchPairs
    /// 冲突解除后释放临时缓存/记忆张量
    func endConflict(trackIds: Set<Int>)
}

// MARK: - 混战冲突检测（纯算法）

public enum OcclusionConflictDetector {

    public struct Conflict: Sendable {
        public let detectionIndices: [Int]
        public let trackIds: [Int]
    }

    /// 找出所有「互相重叠」的检测框连通分量，并映射到候选轨迹
    /// - Parameters:
    ///   - enterIoU: 常规帧进入混战的重叠阈值（默认 0.25）
    ///   - goalWindowIoU: 进球窗口内放宽后的阈值（默认 0.15）
    ///   - isGoalWindow: 当前帧是否处于进球出手窗口
    public static func detect(
        detections: [ByteTrackDetection],
        timestamp: TimeInterval,
        tracks: [Int: FullGameTrack],
        enterIoU: Double = 0.25,
        goalWindowIoU: Double = 0.15,
        isGoalWindow: Bool = false
    ) -> [Conflict] {
        guard detections.count >= 2 else { return [] }
        let threshold = isGoalWindow ? goalWindowIoU : enterIoU

        // 1. 检测框两两重叠 → 并查集连通分量
        var parent = Array(0..<detections.count)
        func find(_ x: Int) -> Int {
            var cur = x
            while parent[cur] != cur { cur = parent[cur] }
            return cur
        }
        func union(_ a: Int, _ b: Int) {
            let ra = find(a), rb = find(b)
            if ra != rb { parent[max(ra, rb)] = min(ra, rb) }
        }
        for i in 0..<detections.count {
            for j in (i + 1)..<detections.count {
                let iou = Double(SimpleIoUTracker.iou(detections[i].box, detections[j].box))
                if iou >= threshold {
                    union(i, j)
                }
            }
        }

        var components: [Int: [Int]] = [:]
        for i in detections.indices {
            components[find(i), default: []].append(i)
        }

        // 2. 每个分量映射到候选轨迹（取预测框与该检测框最吻合的轨迹）
        var conflicts: [Conflict] = []
        for (_, detIndices) in components where detIndices.count >= 2 {
            var trackIds: [Int] = []
            var claimed = Set<Int>()
            for dIdx in detIndices {
                let box = detections[dIdx].box
                var bestTid: Int?
                var bestScore: Double = -1
                for (tid, track) in tracks {
                    // 阵营球衣明暗护栏：异队（白 vs 深色）不进入同一混战仲裁组
                    if let detLum = detections[dIdx].jerseyLuminance,
                       let trackLum = track.averageJerseyColor?.luminance,
                       abs(detLum - trackLum) > 0.24 {
                        continue
                    }
                    let pred = track.predictedBox(at: timestamp)
                    let iou = Double(SimpleIoUTracker.iou(pred, box))
                    let dist = Double(hypot(pred.midX - box.midX, pred.midY - box.midY))
                    let refH = max(Double(pred.height), 0.05)
                    let prox = max(0.0, 1.0 - dist / (refH * 1.4))
                    let score = iou * 0.7 + prox * 0.3
                    guard score >= 0.18 else { continue }
                    // 同一条轨迹只能认领一个检测框，避免把两人压到同一 ID
                    if claimed.contains(tid) { continue }
                    if score > bestScore {
                        bestScore = score
                        bestTid = tid
                    }
                }
                if let tid = bestTid {
                    claimed.insert(tid)
                    trackIds.append(tid)
                }
            }
            // 至少两人、且都有候选轨迹才触发仲裁
            guard trackIds.count >= 2 else { continue }
            conflicts.append(Conflict(detectionIndices: detIndices, trackIds: trackIds))
        }
        return conflicts
    }
}

// MARK: - 方案 A：Vision 原生实例 Mask + 融合 ReID 的相关性仲裁

public final class VisionMaskArbiter: OcclusionMaskArbiter {

    /// 对裁片提取外观特征（通常为 OSNet + Vision FeaturePrint 融合向量）
    public typealias AppearanceExtractor = (CGImage) -> [Float]?

    private struct TrackState {
        var appearance: [Float]?
        var lastCenter: CGPoint
        var direction: CGVector?
    }

    private var states: [Int: TrackState] = [:]
    /// 短时外观特征缓存：同一个人 0.4s 内外观不变，避免逐帧重复跑掩码 + ReID
    private var vectorCache: [(box: CGRect, timestamp: TimeInterval, vector: [Float])] = []

    private let appearanceExtractor: AppearanceExtractor
    private let masker: (CGImage) -> CGImage?
    /// 外观项与运动项在仲裁代价中的权重
    private let reidWeight: Double
    private let motionWeight: Double
    /// 允许写回匹配的最小外观余弦相似度
    private let minCosine: Float

    public init(
        appearanceExtractor: @escaping AppearanceExtractor,
        masker: @escaping (CGImage) -> CGImage? = VisionMaskArbiter.applyPersonMask,
        reidWeight: Double = 0.8,
        motionWeight: Double = 0.2,
        minCosine: Float = 0.55
    ) {
        self.appearanceExtractor = appearanceExtractor
        self.masker = masker
        self.reidWeight = reidWeight
        self.motionWeight = motionWeight
        self.minCosine = minCosine
    }

    /// 默认掩码：Apple Vision 原生人体实例分割，仅保留最居中的目标人体
    public static func applyPersonMask(_ image: CGImage) -> CGImage? {
        PersonMaskHelper.applyCenterPersonMask(to: image)
    }

    public func beginConflict(group: OcclusionConflictGroup, frame: CGImage, tracks: [Int: FullGameTrack]) {
        for tid in group.trackIds {
            guard let track = tracks[tid] else { continue }
            states[tid] = TrackState(
                appearance: track.averageEmbedding,
                lastCenter: CGPoint(x: track.box.midX, y: track.box.midY),
                direction: track.observationDirection
            )
        }
    }

    public func resolveFrame(
        group: OcclusionConflictGroup,
        frame: CGImage,
        detections: [ByteTrackDetection],
        tracks: [Int: FullGameTrack]
    ) -> ArbiterMatchPairs {
        let trackIds = group.trackIds.filter { states[$0] != nil || tracks[$0] != nil }
        let detIndices = group.detectionIndices.filter { $0 >= 0 && $0 < detections.count }
        guard trackIds.count >= 2, detIndices.count >= 2 else { return [] }

        // 1. 冲突组内每个检测框的提纯外观特征（掩码去背景后再提特征，只算 2~4 个小裁片）
        var detVectors: [Int: [Float]] = [:]
        for dIdx in detIndices {
            let det = detections[dIdx]
            if let vec = det.appearance {
                detVectors[dIdx] = vec
                continue
            }
            // 命中短时缓存（同一人 0.4s 内位置略变）就不重复跑掩码 + ReID
            if let cached = cachedVector(for: det.box, at: group.timestamp) {
                detVectors[dIdx] = cached
                continue
            }
            guard let crop = Self.crop(frame, normalizedTopLeftRect: det.box) else { continue }
            let masked = masker(crop) ?? crop
            if let vec = appearanceExtractor(masked) {
                detVectors[dIdx] = vec
                storeVector(vec, box: det.box, at: group.timestamp)
            }
        }

        // 2. 代价矩阵：外观余弦 + 运动方向一致性（遮挡期间外观不可信时由运动项托底）
        var trackVectors: [Int: [Float]] = [:]
        var scores: [[Double]] = []
        scores.reserveCapacity(trackIds.count)
        for tid in trackIds {
            let state = states[tid] ?? tracks[tid].map {
                TrackState(
                    appearance: $0.averageEmbedding,
                    lastCenter: CGPoint(x: $0.box.midX, y: $0.box.midY),
                    direction: $0.observationDirection
                )
            }
            if let vec = state?.appearance {
                trackVectors[tid] = vec
            }
            var row: [Double] = []
            row.reserveCapacity(detIndices.count)
            for dIdx in detIndices {
                let det = detections[dIdx]
                var appearanceScore: Double?
                if let detVec = detVectors[dIdx],
                   let trackVec = state?.appearance,
                   (detVec.count == trackVec.count || min(detVec.count, trackVec.count) == 512) {
                    appearanceScore = Double(ShooterClusterer.compatibleCosineSimilarity(detVec, trackVec))
                }
                var motionCos: Double?
                if let state {
                    let dx = det.box.midX - state.lastCenter.x
                    let dy = det.box.midY - state.lastCenter.y
                    let norm = hypot(dx, dy)
                    if norm > 0.005, let dir = state.direction {
                        motionCos = Double((dx * dir.dx + dy * dir.dy) / norm)
                    }
                }
                switch (appearanceScore, motionCos) {
                case let (a?, m?):
                    row.append(reidWeight * a + motionWeight * m)
                case let (a?, nil):
                    row.append(reidWeight * a)
                case let (nil, m?):
                    // 外观不可用（严重遮挡/掩码失败）时只靠运动维持过渡，并压低整体可信度
                    row.append(motionWeight * m * 0.8)
                case (nil, nil):
                    row.append(-1.0)
                }
            }
            scores.append(row)
        }

        // 3. 2~4 人的小规模全局最优匹配（全排列，最多 5! = 120 种，耗时可忽略）
        let assignment = Self.optimalAssignment(scores, trackCount: trackIds.count, detCount: detIndices.count)

        // 4. 过滤低置信匹配；外观项可用的必须过余弦门槛，纯运动项只在接近阈值时放行
        var pairs: ArbiterMatchPairs = []
        for (ti, di) in assignment {
            let dIdx = detIndices[di]
            let tid = trackIds[ti]
            // 异队明暗护栏：仲裁结果也不允许把白队与深色队互换
            if let detLum = detections[dIdx].jerseyLuminance,
               let trackLum = tracks[tid]?.averageJerseyColor?.luminance,
               abs(detLum - trackLum) > 0.24 {
                continue
            }
            if let detVec = detVectors[dIdx], let trackVec = trackVectors[tid],
               (detVec.count == trackVec.count || min(detVec.count, trackVec.count) == 512) {
                let sim = ShooterClusterer.compatibleCosineSimilarity(detVec, trackVec)
                guard sim >= minCosine else { continue }
            } else if scores[ti][di] <= 0.0 {
                continue
            }
            pairs.append((tid, dIdx))
        }
        return pairs
    }

    public func endConflict(trackIds: Set<Int>) {
        for tid in trackIds {
            states.removeValue(forKey: tid)
        }
    }

    // MARK: - 短时外观缓存

    private func cachedVector(for box: CGRect, at timestamp: TimeInterval) -> [Float]? {
        vectorCache.removeAll { timestamp - $0.timestamp > 0.4 }
        for entry in vectorCache where Double(SimpleIoUTracker.iou(entry.box, box)) >= 0.6 {
            return entry.vector
        }
        return nil
    }

    private func storeVector(_ vector: [Float], box: CGRect, at timestamp: TimeInterval) {
        vectorCache.append((box: box, timestamp: timestamp, vector: vector))
        if vectorCache.count > 32 {
            vectorCache.removeFirst(vectorCache.count - 32)
        }
    }

    // MARK: - 小规模最优匹配

    /// 全排列求解矩形指派问题（行数 ≤ 列数或反之均可），返回 (row, col) 对
    static func optimalAssignment(
        _ scores: [[Double]],
        trackCount: Int,
        detCount: Int
    ) -> [(Int, Int)] {
        guard trackCount > 0, detCount > 0, scores.count == trackCount else { return [] }
        let n = min(trackCount, detCount)
        var bestTotal = -Double.infinity
        var best: [(Int, Int)] = []

        var usedCols = Set<Int>()
        var current: [(Int, Int)] = []

        func search(_ row: Int) {
            if current.count == n {
                let total = current.reduce(0.0) { $0 + scores[$1.0][$1.1] }
                if total > bestTotal {
                    bestTotal = total
                    best = current
                }
                return
            }
            guard row < trackCount else { return }
            // 该行不参与匹配（轨迹数多于检测框时必然出现）
            search(row + 1)
            // 该行匹配到某个空闲检测框
            for col in 0..<detCount where !usedCols.contains(col) {
                usedCols.insert(col)
                current.append((row, col))
                search(row + 1)
                current.removeLast()
                usedCols.remove(col)
            }
        }
        search(0)
        return best
    }

    // MARK: - 工具

    private static func crop(_ image: CGImage, normalizedTopLeftRect rect: CGRect) -> CGImage? {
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
}
