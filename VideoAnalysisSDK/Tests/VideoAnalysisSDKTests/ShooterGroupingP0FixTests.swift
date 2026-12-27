//
//  ShooterGroupingP0FixTests.swift
//  VideoAnalysisSDKTests
//
//  针对球员分组 5 项 P0 硬 Bug 修复的回归单元测试
//

import XCTest
import CoreGraphics
@testable import VideoAnalysisSDK

final class ShooterGroupingP0FixTests: XCTestCase {

    // MARK: - P0-1: 512d vs 1280d 维度不匹配静默归 0 与多帧平均丢帧

    func testModalityEmbeddingSimilarityDoesNotZeroOutWhenFoundationMissing() {
        var osnetA = [Float](repeating: 0, count: 512)
        osnetA[0] = 0.98
        osnetA[1] = 0.20
        var osnetB = [Float](repeating: 0, count: 512)
        osnetB[0] = 0.99
        osnetB[1] = 0.14
        var dinoA = [Float](repeating: 0, count: 768)
        dinoA[0] = 1.0

        let fullModality = ModalityEmbedding(osnet: osnetA, foundation: dinoA, osnetWeight: 0.60)
        let osnetOnlyModality = ModalityEmbedding(osnet: osnetB, foundation: nil, osnetWeight: 0.60)

        // 旧行为：1280d 与 512d 余弦直接归 0；新行为应按共有 OSNet 模态重归一化
        let sim = fullModality.similarity(to: osnetOnlyModality)
        XCTAssertGreaterThan(sim, 0.99, "缺失 foundation 路时应按共有 OSNet 模态计算高相似度，而非静默归 0")

        // 聚类时两者应成功归为同一组
        let (assignments, groupCount) = ShooterClusterer.cluster(
            items: [
                ClusterInput(clipId: "c1", vector: fullModality.fusedVector, modalityEmbedding: fullModality),
                ClusterInput(clipId: "c2", vector: osnetOnlyModality.fusedVector, modalityEmbedding: osnetOnlyModality)
            ],
            threshold: 0.78
        )
        XCTAssertEqual(groupCount, 1)
        XCTAssertEqual(assignments["c1"], assignments["c2"])
    }

    func testModalityEmbeddingAveragePreservesAllFramesWhenFirstFrameDegrades() {
        var o1 = [Float](repeating: 0, count: 512); o1[0] = 1.0
        var o2 = [Float](repeating: 0, count: 512); o2[0] = 0.9; o2[1] = 0.4
        var d2 = [Float](repeating: 0, count: 768); d2[3] = 1.0

        // 首帧缺失 foundation（仅 512d），后续两帧完整（512d + 768d）
        let frames = [
            ModalityEmbedding(osnet: o1, foundation: nil, osnetWeight: 0.60),
            ModalityEmbedding(osnet: o2, foundation: d2, osnetWeight: 0.60),
            ModalityEmbedding(osnet: o2, foundation: d2, osnetWeight: 0.60)
        ]
        let avg = ModalityEmbedding.average(frames)
        XCTAssertNotNil(avg)
        XCTAssertEqual(avg?.osnet?.count, 512)
        XCTAssertEqual(avg?.foundation?.count, 768, "首帧退化不应导致后续帧的 foundation 特征被丢弃")
        XCTAssertEqual(avg?.fusedVector.count, 1280)
    }

    func testAverageAndNormalizeUsesMajorityDimensionInsteadOfFirst() {
        let degradedFirst = [Float](repeating: 0.1, count: 512)
        var fullA = [Float](repeating: 0, count: 1280); fullA[0] = 1.0
        var fullB = [Float](repeating: 0, count: 1280); fullB[0] = 1.0

        let avg = ShooterClusterer.averageAndNormalize([degradedFirst, fullA, fullB])
        XCTAssertEqual(avg.count, 1280, "应按主维度（1280d）聚合，而不是被首帧 512d 劫持")
        XCTAssertEqual(avg[0], 1.0, accuracy: 1e-4)
    }

    func testCompatibleCosineSimilarityHandles512dVs1280d() {
        var osnet = [Float](repeating: 0, count: 512); osnet[0] = 0.8; osnet[1] = 0.6
        var dino = [Float](repeating: 0, count: 768); dino[0] = 1.0
        let fused = EnhancedReIDExtractor.fuse(osnet: osnet, visionFP: dino, osnetWeight: 0.60)!
        let osnetNorm = ShooterClusterer.l2Normalize(osnet)

        XCTAssertEqual(fused.count, 1280)
        XCTAssertEqual(osnetNorm.count, 512)
        XCTAssertEqual(ShooterClusterer.cosineSimilarity(fused, osnetNorm), 0, accuracy: 1e-6)
        let compatSim = ShooterClusterer.compatibleCosineSimilarity(fused, osnetNorm)
        XCTAssertEqual(compatSim, 1.0, accuracy: 1e-4, "跨 512d vs 1280d 应对前 512 维重归一化后求余弦")
    }

    // MARK: - P0-2: 单片段 ballApproachingRim 不应因首帧位移略小而过早 break

    func testBallMotionMarkerDoesNotBreakEarlyOnSmallFirstStep() {
        let rim = CGPoint(x: 0.50, y: 0.15)
        // 模拟 20fps 起飞：相邻首帧位移仅 ~0.005（< 0.008），但第 2~3 帧明显上升并朝篮筐靠近
        let balls: [CGRect?] = [
            CGRect(x: 0.300, y: 0.400, width: 0.02, height: 0.02), // index 0 (t=0.00)
            CGRect(x: 0.304, y: 0.396, width: 0.02, height: 0.02), // index 1 (t=0.05, 微移)
            CGRect(x: 0.318, y: 0.382, width: 0.02, height: 0.02), // index 2 (t=0.10, 上升且趋近)
            CGRect(x: 0.335, y: 0.365, width: 0.02, height: 0.02)  // index 3 (t=0.15)
        ]

        let trend = BallMotionMarker.evaluateBallTrend(at: 0, balls: balls, rimAnchor: rim)
        XCTAssertTrue(trend.rising, "第 2~3 帧已上升超过 0.015，不应在 index=1 过早 break")
        XCTAssertTrue(trend.approachingRim, "第 2~3 帧已明显靠近篮筐，不应在 index=1 过早 break")
    }

    func testBallMotionMarkerRejectsBallMovingAwayFromRim() {
        let rim = CGPoint(x: 0.50, y: 0.15)
        // 传球远离篮筐
        let balls: [CGRect?] = [
            CGRect(x: 0.45, y: 0.40, width: 0.02, height: 0.02),
            CGRect(x: 0.35, y: 0.38, width: 0.02, height: 0.02),
            CGRect(x: 0.25, y: 0.36, width: 0.02, height: 0.02)
        ]

        let trend = BallMotionMarker.evaluateBallTrend(at: 0, balls: balls, rimAnchor: rim)
        XCTAssertFalse(trend.approachingRim, "远离篮筐的横向传球不应判为朝筐靠近")
    }

    // MARK: - P0-3: 干净帧采样收紧窗口 + 去除近景大框偏向 + 跨深度串号拦截

    func testCleanFrameSelectorPrefersPrimaryWindowOverDistantLargerFrame() {
        let tShot: TimeInterval = 2.8
        let shooterBox = CGRect(x: 0.40, y: 0.35, width: 0.08, height: 0.24)
        // tShot + 1.95s 处串号成了一个更大的近景无重叠框（旧代码在 ±2.2s 且有 -0.4*phRatio 会优先挑它）
        let distantLargeBox = CGRect(x: 0.55, y: 0.30, width: 0.14, height: 0.44)

        let snapshots = [
            CleanFrameSnapshot(timestamp: 2.55, shooterBox: shooterBox, shooterConfidence: 0.85, maxOverlap: 0.02),
            CleanFrameSnapshot(timestamp: 2.80, shooterBox: shooterBox, shooterConfidence: 0.85, maxOverlap: 0.05),
            CleanFrameSnapshot(timestamp: 3.10, shooterBox: shooterBox, shooterConfidence: 0.85, maxOverlap: 0.00),
            CleanFrameSnapshot(timestamp: 4.75, shooterBox: distantLargeBox, shooterConfidence: 0.95, maxOverlap: 0.00)
        ]

        let picked = CleanFrameSelector.select(snapshots: snapshots, shotTimestamp: tShot, maxFrames: 3)
        XCTAssertEqual(picked.count, 3)
        XCTAssertTrue(picked.allSatisfy { abs($0.timestamp - tShot) <= 1.0 }, "主窗口已有充足干净帧时不应跨出 ±1.0s")
        XCTAssertFalse(picked.contains { abs($0.timestamp - 4.75) < 0.01 }, "绝不应选中 1.95s 外的串号大框")
    }

    func testCleanFrameSelectorRejectsCrossDepthIDSwitch() {
        let tShot: TimeInterval = 3.0
        let shooterBox = CGRect(x: 0.35, y: 0.32, width: 0.07, height: 0.20) // maxY = 0.52
        // 0.45s 后跨深度跳到更靠近镜头但框反而更小（反透视）且瞬跳位移很大的路人
        let switchedBox = CGRect(x: 0.65, y: 0.50, width: 0.06, height: 0.15) // maxY = 0.65 (footDelta=+0.13, height=-25%)

        let snapshots = [
            CleanFrameSnapshot(timestamp: 2.70, shooterBox: shooterBox, shooterConfidence: 0.85, maxOverlap: 0.04),
            CleanFrameSnapshot(timestamp: 3.00, shooterBox: shooterBox, shooterConfidence: 0.88, maxOverlap: 0.06),
            CleanFrameSnapshot(timestamp: 3.45, shooterBox: switchedBox, shooterConfidence: 0.95, maxOverlap: 0.00)
        ]

        let picked = CleanFrameSelector.select(snapshots: snapshots, shotTimestamp: tShot, maxFrames: 2)
        XCTAssertEqual(picked.count, 2)
        XCTAssertTrue(picked.allSatisfy { !$0.suspectedIDSwitch }, "跨深度反透视/瞬跳串号帧应被过滤")
        XCTAssertFalse(picked.contains { abs($0.timestamp - 3.45) < 0.01 })
    }

    func testCleanFrameSelectorExtendsWindowOnlyWhenPrimaryHasFewerThanTwoFrames() {
        let tShot: TimeInterval = 3.0
        let box = CGRect(x: 0.40, y: 0.35, width: 0.08, height: 0.24)
        let snapshots = [
            CleanFrameSnapshot(timestamp: 0.90, shooterBox: box, shooterConfidence: 0.90, maxOverlap: 0.0), // dt=2.1 > 1.8
            CleanFrameSnapshot(timestamp: 1.50, shooterBox: box, shooterConfidence: 0.90, maxOverlap: 0.0), // dt=1.5 in extended
            CleanFrameSnapshot(timestamp: 3.00, shooterBox: box, shooterConfidence: 0.90, maxOverlap: 0.0)  // dt=0 in primary
        ]

        let picked = CleanFrameSelector.select(snapshots: snapshots, shotTimestamp: tShot, maxFrames: 5)
        XCTAssertEqual(picked.count, 2, "主窗口仅 1 帧时应从 ±1.8s 补足至 2 帧，但绝不超出 ±1.8s")
        XCTAssertFalse(picked.contains { abs($0.timestamp - 0.90) < 0.01 })
    }

    // MARK: - P0-4: maxClusters=10 强制归并必须校验硬冲突与相似度底线

    func testMaxClustersForceMergeBlocksHardColorConflictAndLowSimilarity() {
        // 构造 12 组正交向量（彼此余弦 = 0），且前 6 组穿黑衣、后 6 组穿白衣
        let black = BodyProfile(
            relativeHeight: 1.0, aspectRatio: 0.33, skeletonBuildRatio: 0.45,
            jerseyColor: JerseyColorSample(r: 0.12, g: 0.12, b: 0.14),
            sampleCount: 3
        )
        let white = BodyProfile(
            relativeHeight: 1.0, aspectRatio: 0.33, skeletonBuildRatio: 0.45,
            jerseyColor: JerseyColorSample(r: 0.86, g: 0.86, b: 0.84),
            sampleCount: 3
        )
        var items: [ClusterInput] = []
        for i in 0..<12 {
            var vec = [Float](repeating: 0, count: 12)
            vec[i] = 1.0
            items.append(ClusterInput(clipId: "p\(i)", vector: vec, bodyProfile: i < 6 ? black : white))
        }

        let (assignments, groupCount) = ShooterClusterer.cluster(items: items, threshold: 0.78, maxClusters: 10)
        // 因为两两相似度全为 0（远低于底线），且黑白衣存在硬冲突，不应强行合并
        XCTAssertEqual(groupCount, 12, "低于相似度底线或存在颜色硬冲突时宁可多留组也不应乱合")
        for i in 0..<6 {
            for j in 6..<12 {
                XCTAssertNotEqual(assignments["p\(i)"], assignments["p\(j)"], "黑衣与白衣绝不应在强制归并中被捏合")
            }
        }
    }

    func testMaxClustersForceMergeStillMergesCompatibleModerateSimilarityPair() {
        // 11 个片段，前 9 个正交独立，最后 2 个同色无冲突且余弦约 0.62（低于主阈值 0.78 但高于强制归并底线 0.48）
        let blue = BodyProfile(
            relativeHeight: 1.0, aspectRatio: 0.33, skeletonBuildRatio: 0.45,
            jerseyColor: JerseyColorSample(r: 0.15, g: 0.25, b: 0.65),
            sampleCount: 3
        )
        var items: [ClusterInput] = []
        for i in 0..<9 {
            var vec = [Float](repeating: 0, count: 12)
            vec[i] = 1.0
            items.append(ClusterInput(clipId: "u\(i)", vector: vec, bodyProfile: blue))
        }
        var vA = [Float](repeating: 0, count: 12); vA[9] = 0.80; vA[10] = 0.60
        var vB = [Float](repeating: 0, count: 12); vB[9] = 0.80; vB[11] = 0.60 // dot = 0.64
        items.append(ClusterInput(clipId: "pairA", vector: vA, bodyProfile: blue))
        items.append(ClusterInput(clipId: "pairB", vector: vB, bodyProfile: blue))

        let (assignments, groupCount) = ShooterClusterer.cluster(items: items, threshold: 0.78, maxClusters: 10)
        XCTAssertEqual(groupCount, 10)
        XCTAssertEqual(assignments["pairA"], assignments["pairB"], "无硬冲突且高于底线的相似对仍应被归并至 maxClusters")
    }

    // MARK: - P0-5: BodyProfile 独立样本数 + 全场补采样先于跨轨迹归并

    func testBodyProfileIndependentSampleCountsPreventColorSamplesFromTriggeringHeightHardPenalty() {
        let vec = ShooterClusterer.l2Normalize([1.0, 0.2, 0.1, 0.0])
        let jersey = JerseyColorSample(r: 0.2, g: 0.3, b: 0.7)

        // 身高仅 1 帧有效，但球衣颜色有 4 帧（旧代码 sampleCount = 4 会误触发 >=2 帧的 -0.12 身高硬惩罚及满置信度）
        let profileOneHeight = BodyProfile(
            relativeHeight: 1.20,
            aspectRatio: nil,
            skeletonBuildRatio: nil,
            jerseyColor: jersey,
            sampleCount: 4,
            heightSampleCount: 1,
            buildSampleCount: 0,
            colorSampleCount: 4
        )
        let profileTwoHeightShort = BodyProfile(
            relativeHeight: 0.96,
            aspectRatio: nil,
            skeletonBuildRatio: nil,
            jerseyColor: jersey,
            sampleCount: 4,
            heightSampleCount: 3,
            buildSampleCount: 0,
            colorSampleCount: 4
        )
        let profileTwoHeightTall = BodyProfile(
            relativeHeight: 1.20,
            aspectRatio: nil,
            skeletonBuildRatio: nil,
            jerseyColor: jersey,
            sampleCount: 4,
            heightSampleCount: 3,
            buildSampleCount: 0,
            colorSampleCount: 4
        )

        let simWithSingleHeight = ShooterClusterer.combinedSimilarity(
            vectorA: vec, bodyA: profileOneHeight,
            vectorB: vec, bodyB: profileTwoHeightShort
        )
        let simWithMultiHeight = ShooterClusterer.combinedSimilarity(
            vectorA: vec, bodyA: profileTwoHeightTall,
            vectorB: vec, bodyB: profileTwoHeightShort
        )

        // 1 帧身高样本应为 0.5 置信度且不加 -0.12 硬隔离；>=2 帧身高样本才加满置信度与 -0.12 硬隔离
        XCTAssertGreaterThan(simWithSingleHeight, simWithMultiHeight + 0.15)
        XCTAssertFalse(ShooterClusterer.hasHardConflict(bodyA: profileOneHeight, bodyB: profileTwoHeightShort))
        XCTAssertTrue(ShooterClusterer.hasHardConflict(bodyA: profileTwoHeightTall, bodyB: profileTwoHeightShort))
    }

    func testMergeBrokenTracksBenefitsFromPreMergePostSampleEmbedding() {
        let t1 = FullGameTrack(id: 1, box: .zero, time: 0.0)
        t1.lastSeenTime = 10.0
        t1.embeddings = [ShooterClusterer.l2Normalize([1, 0, 0])]

        let t2 = FullGameTrack(id: 2, box: .zero, time: 30.0)
        t2.lastSeenTime = 40.0
        // 混战期间 t2 没有干净帧 embedding，必须靠进球后散开补采样注入后再 merge
        let mergedBefore = ByteTrackEngine.mergeBrokenTracks(goalTrackIds: [1, 2], tracksById: [1: t1, 2: t2])
        XCTAssertNotEqual(mergedBefore[1], mergedBefore[2])

        t2.embeddings.append(ShooterClusterer.l2Normalize([0.99, 0.10, 0]))
        let mergedAfter = ByteTrackEngine.mergeBrokenTracks(goalTrackIds: [1, 2], tracksById: [1: t1, 2: t2])
        XCTAssertEqual(mergedAfter[1], mergedAfter[2], "补采样向量先于 mergeBrokenTracks 写入后应能归并断链轨迹")
    }
}
