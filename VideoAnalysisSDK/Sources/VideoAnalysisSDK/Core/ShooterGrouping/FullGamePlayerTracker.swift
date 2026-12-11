//
//  FullGamePlayerTracker.swift
//  VideoAnalysisSDK
//
//  全场连续追踪引擎（ByteTrack 两阶段关联 + 线性运动预测 + 升级版融合 ReID 断链重连）：
//  直接基于整场原视频连续追踪场上球员，把每次进球绑定到连续的全场轨迹 ID，
//  在统一队服、无号码、远景等纯外观难以区分的场景下也能跨分钟稳定归组。
//

import Foundation
import CoreGraphics
import AVFoundation
import CoreImage

// MARK: - ByteTrack 纯算法核心（可独立单元测试）

public struct ByteTrackDetection: Sendable {
    public let box: CGRect
    public let confidence: Float
    public let pose: PoseDetection?
    /// 可选：胸口球衣明暗度（0~1），用于在篮下贴身对抗时防止白队与深色队互相串号
    public let jerseyLuminance: Double?

    public init(
        box: CGRect,
        confidence: Float,
        pose: PoseDetection? = nil,
        jerseyLuminance: Double? = nil
    ) {
        self.box = box
        self.confidence = confidence
        self.pose = pose
        self.jerseyLuminance = jerseyLuminance
    }
}

public final class FullGameTrack {
    public let id: Int
    public var box: CGRect
    public var vx: CGFloat = 0
    public var vy: CGFloat = 0
    public var firstSeenTime: TimeInterval
    public var lastSeenTime: TimeInterval
    public var hitCount: Int = 1
    public var isLost: Bool = false
    public var embeddings: [[Float]] = []
    public var jerseyColors: [JerseyColorSample] = []
    public var standingHeights: [Double] = []
    public var bestAvatarJPEG: Data?
    public var bestAvatarOverlap: Double = 1.0

    public init(id: Int, box: CGRect, time: TimeInterval) {
        self.id = id
        self.box = box
        self.firstSeenTime = time
        self.lastSeenTime = time
    }

    public func predictedBox(at time: TimeInterval) -> CGRect {
        let dt = CGFloat(min(max(0, time - lastSeenTime), 0.5))
        return box.offsetBy(dx: vx * dt, dy: vy * dt)
    }

    public func update(with newBox: CGRect, at time: TimeInterval) {
        let dt = CGFloat(time - lastSeenTime)
        if dt > 0.01 && dt <= 0.6 {
            let instVx = (newBox.midX - box.midX) / dt
            let instVy = (newBox.midY - box.midY) / dt
            // 指数滑动平均速度，抑制单帧抖动
            vx = vx * 0.65 + instVx * 0.35
            vy = vy * 0.65 + instVy * 0.35
        } else if dt > 0.6 {
            vx = 0
            vy = 0
        }
        box = newBox
        lastSeenTime = time
        hitCount += 1
        isLost = false
    }

    public var averageEmbedding: [Float]? {
        guard !embeddings.isEmpty else { return nil }
        return ShooterClusterer.averageAndNormalize(embeddings)
    }

    public var averageJerseyColor: JerseyColorSample? {
        guard !jerseyColors.isEmpty else { return nil }
        let n = Double(jerseyColors.count)
        let r = jerseyColors.map(\.r).reduce(0, +) / n
        let g = jerseyColors.map(\.g).reduce(0, +) / n
        let b = jerseyColors.map(\.b).reduce(0, +) / n
        return JerseyColorSample(r: r, g: g, b: b)
    }
}

/// 两阶段 ByteTrack + ReID 断链重连追踪器
public final class ByteTrackEngine {
    public let highConfThreshold: Float
    public let lowConfThreshold: Float
    public let maxLostDuration: TimeInterval
    public let reidReattachThreshold: Float

    private var nextTrackId: Int = 1
    public private(set) var activeTracks: [FullGameTrack] = []
    public private(set) var lostTracks: [FullGameTrack] = []
    public private(set) var finishedTracks: [FullGameTrack] = []

    public init(
        highConfThreshold: Float = 0.42,
        lowConfThreshold: Float = 0.18,
        maxLostDuration: TimeInterval = 14.0,
        reidReattachThreshold: Float = 0.78
    ) {
        self.highConfThreshold = highConfThreshold
        self.lowConfThreshold = lowConfThreshold
        self.maxLostDuration = maxLostDuration
        self.reidReattachThreshold = reidReattachThreshold
    }

    public var allTracksById: [Int: FullGameTrack] {
        var map: [Int: FullGameTrack] = [:]
        for t in finishedTracks { map[t.id] = t }
        for t in lostTracks { map[t.id] = t }
        for t in activeTracks { map[t.id] = t }
        return map
    }

    /// 输入当前帧检测框，返回 `(trackId, detectionIndex)` 匹配结果
    public func update(
        detections: [ByteTrackDetection],
        timestamp: TimeInterval,
        reidProvider: ((CGRect) -> [Float]?)? = nil
    ) -> [(trackId: Int, detIndex: Int)] {
        var highIndices: [Int] = []
        var lowIndices: [Int] = []
        for (i, d) in detections.enumerated() {
            if d.confidence >= highConfThreshold {
                highIndices.append(i)
            } else if d.confidence >= lowConfThreshold {
                lowIndices.append(i)
            }
        }

        var matchedPairs: [(trackId: Int, detIndex: Int)] = []
        var matchedTrackIds = Set<Int>()
        var matchedDetIndices = Set<Int>()

        // 阶段 1：高置信度框 vs 活跃轨迹（预测框 IoU + 中心距离）
        let stage1 = greedyMatch(
            tracks: activeTracks,
            detIndices: highIndices,
            detections: detections,
            timestamp: timestamp,
            minScore: 0.22
        )
        for (tIdx, dIdx) in stage1 {
            let track = activeTracks[tIdx]
            track.update(with: detections[dIdx].box, at: timestamp)
            matchedPairs.append((track.id, dIdx))
            matchedTrackIds.insert(track.id)
            matchedDetIndices.insert(dIdx)
        }

        // 阶段 2：低置信度框 vs 剩余未匹配活跃轨迹 & 刚丢失不久的轨迹（ByteTrack 核心，抗篮下遮挡）
        let remainingActive = activeTracks.filter { !matchedTrackIds.contains($0.id) }
        let recentLost = lostTracks.filter { (timestamp - $0.lastSeenTime) <= 2.5 }
        let stage2Pool = remainingActive + recentLost
        let stage2 = greedyMatch(
            tracks: stage2Pool,
            detIndices: lowIndices,
            detections: detections,
            timestamp: timestamp,
            minScore: 0.20,
            iouOnly: true
        )
        for (tIdx, dIdx) in stage2 {
            let track = stage2Pool[tIdx]
            track.update(with: detections[dIdx].box, at: timestamp)
            matchedPairs.append((track.id, dIdx))
            matchedTrackIds.insert(track.id)
            matchedDetIndices.insert(dIdx)
        }

        // 阶段 3：剩余高置信度框尝试与丢失轨迹重连（先空间邻近，再用升级版 ReID 外观相似度）
        let unmatchedHigh = highIndices.filter { !matchedDetIndices.contains($0) }
        let availableLost = lostTracks.filter { !matchedTrackIds.contains($0.id) }
        for dIdx in unmatchedHigh {
            let det = detections[dIdx]
            var bestTrack: FullGameTrack?
            var bestScore: Float = -1

            // 3a. 短时空间邻近重连（<= 2.0s 且预测位置接近；异队球衣明暗差异过大时禁止空间误连）
            for track in availableLost where !matchedTrackIds.contains(track.id) {
                let age = timestamp - track.lastSeenTime
                guard age <= 2.0 else { continue }
                if let detLum = det.jerseyLuminance,
                   let trackLum = track.averageJerseyColor?.luminance,
                   abs(detLum - trackLum) > 0.24 {
                    continue
                }
                let pred = track.predictedBox(at: timestamp)
                let iou = Float(rectIoU(pred, det.box))
                let dist = Float(hypot(pred.midX - det.box.midX, pred.midY - det.box.midY))
                let maxDist = Float(max(pred.height, det.box.height, 0.05)) * 1.4
                if iou >= 0.15 || dist <= maxDist * 0.45 {
                    let score = iou + max(0, 1.0 - dist / max(maxDist, 0.01)) * 0.4
                    if score > bestScore {
                        bestScore = score
                        bestTrack = track
                    }
                }
            }

            // 3b. ReID 外观断链重连（适用于篮下遮挡超过 2 秒或短暂出画再进）
            if bestTrack == nil, let reidProvider, !availableLost.isEmpty, let detVec = reidProvider(det.box) {
                var bestSim: Float = reidReattachThreshold
                for track in availableLost where !matchedTrackIds.contains(track.id) {
                    if let detLum = det.jerseyLuminance,
                       let trackLum = track.averageJerseyColor?.luminance,
                       abs(detLum - trackLum) > 0.24 {
                        continue
                    }
                    guard let trackVec = track.averageEmbedding else { continue }
                    let sim = ShooterClusterer.cosineSimilarity(detVec, trackVec)
                    if sim >= bestSim {
                        bestSim = sim
                        bestTrack = track
                    }
                }
            }

            if let track = bestTrack {
                track.update(with: det.box, at: timestamp)
                matchedPairs.append((track.id, dIdx))
                matchedTrackIds.insert(track.id)
                matchedDetIndices.insert(dIdx)
            } else {
                // 新建轨迹
                let newTrack = FullGameTrack(id: nextTrackId, box: det.box, time: timestamp)
                nextTrackId += 1
                activeTracks.append(newTrack)
                matchedPairs.append((newTrack.id, dIdx))
                matchedTrackIds.insert(newTrack.id)
                matchedDetIndices.insert(dIdx)
            }
        }

        // 状态迁移：重新激活 matched 的 lostTracks，将超时未见的 activeTracks 移入 lostTracks，超期移入 finishedTracks
        let reactivated = lostTracks.filter { matchedTrackIds.contains($0.id) }
        lostTracks.removeAll { matchedTrackIds.contains($0.id) }
        activeTracks.append(contentsOf: reactivated)

        var stillActive: [FullGameTrack] = []
        for track in activeTracks {
            if matchedTrackIds.contains(track.id) || (timestamp - track.lastSeenTime) <= 0.35 {
                stillActive.append(track)
            } else {
                track.isLost = true
                lostTracks.append(track)
            }
        }
        activeTracks = stillActive

        var stillLost: [FullGameTrack] = []
        for track in lostTracks {
            if (timestamp - track.lastSeenTime) <= maxLostDuration {
                stillLost.append(track)
            } else {
                finishedTracks.append(track)
            }
        }
        lostTracks = stillLost

        return matchedPairs
    }

    /// 跨轨迹归并：将时间上不重叠且 ReID 高度相似的断链轨迹合并为同一球员（如中途换人或出画超过 14 秒）
    /// 采用相似度优先贪心合并 + 簇级时间互斥约束，杜绝通过第三条轨迹传递合并同时在场的两人。
    public static func mergeBrokenTracks(
        goalTrackIds: Set<Int>,
        tracksById: [Int: FullGameTrack],
        reidThreshold: Float = 0.78
    ) -> [Int: Int] {
        let sortedIds = goalTrackIds.sorted()
        var parent: [Int: Int] = Dictionary(uniqueKeysWithValues: sortedIds.map { ($0, $0) })
        var members: [Int: [Int]] = Dictionary(uniqueKeysWithValues: sortedIds.map { ($0, [$0]) })

        func find(_ x: Int) -> Int {
            var cur = x
            while let p = parent[cur], p != cur { cur = p }
            return cur
        }

        func overlapsInTime(_ a: FullGameTrack, _ b: FullGameTrack) -> Bool {
            let overlapStart = max(a.firstSeenTime, b.firstSeenTime)
            let overlapEnd = min(a.lastSeenTime, b.lastSeenTime)
            return (overlapEnd - overlapStart) > 1.0
        }

        // 收集所有满足局部条件的候选对，按相似度降序贪心合并
        var candidates: [(idA: Int, idB: Int, sim: Float)] = []
        for i in 0..<sortedIds.count {
            for j in (i + 1)..<sortedIds.count {
                let idA = sortedIds[i]
                let idB = sortedIds[j]
                guard let tA = tracksById[idA], let tB = tracksById[idB] else { continue }
                if overlapsInTime(tA, tB) { continue }

                guard let vecA = tA.averageEmbedding, let vecB = tB.averageEmbedding else { continue }
                let sim = ShooterClusterer.cosineSimilarity(vecA, vecB)
                guard sim >= reidThreshold else { continue }

                // 若球衣明暗差距明显（如白队 vs 蓝队），禁止合并
                if let colA = tA.averageJerseyColor, let colB = tB.averageJerseyColor {
                    if abs(colA.luminance - colB.luminance) > 0.22 { continue }
                }

                candidates.append((idA, idB, sim))
            }
        }
        candidates.sort { lhs, rhs in
            if lhs.sim != rhs.sim { return lhs.sim > rhs.sim }
            return lhs.idA < rhs.idA
        }

        for cand in candidates {
            let rA = find(cand.idA)
            let rB = find(cand.idB)
            guard rA != rB else { continue }

            let groupA = members[rA] ?? [rA]
            let groupB = members[rB] ?? [rB]
            // 簇级互斥检查：任一成员同时在场则禁止传递合并
            var hasConflict = false
            for mA in groupA where !hasConflict {
                guard let tA = tracksById[mA] else { continue }
                for mB in groupB {
                    guard let tB = tracksById[mB] else { continue }
                    if overlapsInTime(tA, tB) {
                        hasConflict = true
                        break
                    }
                }
            }
            guard !hasConflict else { continue }

            let keepRoot = min(rA, rB)
            let dropRoot = max(rA, rB)
            parent[dropRoot] = keepRoot
            members[keepRoot] = (members[keepRoot] ?? []) + (members[dropRoot] ?? [])
            members.removeValue(forKey: dropRoot)
        }

        var resolved: [Int: Int] = [:]
        for id in sortedIds {
            resolved[id] = find(id)
        }
        return resolved
    }

    private func greedyMatch(
        tracks: [FullGameTrack],
        detIndices: [Int],
        detections: [ByteTrackDetection],
        timestamp: TimeInterval,
        minScore: Double,
        iouOnly: Bool = false
    ) -> [(trackIdx: Int, detIdx: Int)] {
        guard !tracks.isEmpty, !detIndices.isEmpty else { return [] }
        struct Pair {
            let tIdx: Int
            let dIdx: Int
            let score: Double
        }
        var pairs: [Pair] = []
        pairs.reserveCapacity(tracks.count * detIndices.count)

        for (tIdx, track) in tracks.enumerated() {
            let pred = track.predictedBox(at: timestamp)
            let refH = max(Double(pred.height), 0.05)
            let trackLum = track.averageJerseyColor?.luminance
            for dIdx in detIndices {
                let det = detections[dIdx]
                let box = det.box
                let iou = rectIoU(pred, box)
                var score: Double
                if iouOnly {
                    score = iou
                } else {
                    let dist = Double(hypot(pred.midX - box.midX, pred.midY - box.midY))
                    let prox = max(0.0, 1.0 - dist / (refH * 1.4))
                    score = iou * 0.65 + prox * 0.35
                }
                // 阵营球衣明暗护栏：当白队与深色队在篮下贴身重叠时，大幅压低异队匹配分，防止 ID 互换
                if let tLum = trackLum, let dLum = det.jerseyLuminance {
                    let lumDiff = abs(tLum - dLum)
                    if lumDiff > 0.24 {
                        // 除非几乎完全重合且无其它候选，否则禁止异队直接抢占轨迹
                        if iou < 0.72 { continue }
                        score -= 0.45
                    }
                }
                if score >= minScore {
                    pairs.append(Pair(tIdx: tIdx, dIdx: dIdx, score: score))
                }
            }
        }

        pairs.sort { $0.score > $1.score }
        var usedT = Set<Int>()
        var usedD = Set<Int>()
        var result: [(Int, Int)] = []
        for p in pairs {
            if !usedT.contains(p.tIdx) && !usedD.contains(p.dIdx) {
                usedT.insert(p.tIdx)
                usedD.insert(p.dIdx)
                result.append((p.tIdx, p.dIdx))
            }
        }
        return result
    }

    private func rectIoU(_ a: CGRect, _ b: CGRect) -> Double {
        let inter = a.intersection(b)
        guard !inter.isNull, inter.width > 0, inter.height > 0 else { return 0 }
        let interArea = Double(inter.width * inter.height)
        let unionArea = Double(a.width * a.height + b.width * b.height) - interArea
        return unionArea > 0 ? interArea / unionArea : 0
    }
}
