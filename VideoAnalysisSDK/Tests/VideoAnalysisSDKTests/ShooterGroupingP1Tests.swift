//
//  ShooterGroupingP1Tests.swift
//  VideoAnalysisSDKTests
//
//  针对 Step B + P1 核心提分改动的单元测试：
//  - hoop 剔除不混入 rims
//  - DINOv2 等比 Letterbox 几何计算
//  - 前景 Mask 内 CIELAB/HSV 抗阴影颜色采样与距离
//  - 离群帧加权平均 + Set-to-Set 跨帧匹配
//  - 场内特征去均值中心化（Scene Centering）
//  - 聚类后 Leave-One-Out 质心重分配精炼
//  - 退防散开窗安全补采低重叠干净帧
//

import XCTest
import CoreGraphics
import CoreVideo
@testable import VideoAnalysisSDK

final class ShooterGroupingP1Tests: XCTestCase {

    // MARK: - Step B: hoop 严禁混入 rims

    func testIsRimDetectionLabelExcludesHoop() {
        XCTAssertTrue(BallMotionMarker.isRimDetectionLabel("rim"))
        XCTAssertTrue(BallMotionMarker.isRimDetectionLabel("Rim"))
        XCTAssertFalse(BallMotionMarker.isRimDetectionLabel("hoop"))
        XCTAssertFalse(BallMotionMarker.isRimDetectionLabel("Hoop"))
        XCTAssertFalse(BallMotionMarker.isRimDetectionLabel("basketball"))
        XCTAssertFalse(BallMotionMarker.isRimDetectionLabel("person"))
    }

    // MARK: - P1: DINOv2 等比 Letterbox

    func testLetterboxTransformPreservesPortraitAspectRatioAndCenters() {
        // 典型 1:2.4 瘦高人体框 (93 x 224) 缩放到 224 x 224
        let fit = LetterboxTransform.compute(
            sourceSize: CGSize(width: 93, height: 224),
            targetSize: CGSize(width: 224, height: 224)
        )
        XCTAssertEqual(fit.height, 224, accuracy: 0.01)
        XCTAssertEqual(fit.width, 93, accuracy: 0.01)
        XCTAssertEqual(fit.origin.x, (224 - 93) * 0.5, accuracy: 0.01)
        XCTAssertEqual(fit.origin.y, 0, accuracy: 0.01)

        // 宽图居中留上下灰边
        let wideFit = LetterboxTransform.compute(
            sourceSize: CGSize(width: 400, height: 200),
            targetSize: CGSize(width: 224, height: 224)
        )
        XCTAssertEqual(wideFit.width, 224, accuracy: 0.01)
        XCTAssertEqual(wideFit.height, 112, accuracy: 0.01)
        XCTAssertEqual(wideFit.origin.y, 56, accuracy: 0.01)
    }

    // MARK: - P1: 前景 Mask 取色 + CIELAB 抗阴影球衣距离

    func testSampleMaskedTorsoColorIgnoresBackgroundPixels() {
        // 构造 40x40 图：背景全亮白 (255,255,255)，中心 16x16 前景为深蓝球衣 (25, 65, 190)
        let w = 40, h = 40
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for y in 12..<28 {
            for x in 12..<28 {
                let off = (y * w + x) * 4
                rgba[off] = 25
                rgba[off + 1] = 65
                rgba[off + 2] = 190
                rgba[off + 3] = 255
            }
        }
        let ctx = CGContext(
            data: &rgba,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let cgImage = ctx.makeImage()!

        // 构造对应的 instanceMask PixelBuffer：仅中心 16x16 为 instanceId=1，其余为背景 0
        var maskPB: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_OneComponent8, nil, &maskPB)
        let pb = maskPB!
        CVPixelBufferLockBaseAddress(pb, [])
        let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        for y in 0..<h {
            for x in 0..<w {
                base[y * bpr + x] = (x >= 12 && x < 28 && y >= 12 && y < 28) ? 1 : 0
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])

        // 躯干框故意包含大量白色背景（0.1~0.9），前景 Mask 取色应完全不受白色背景污染
        let sample = PersonMaskHelper.sampleMaskedTorsoColor(
            croppedImage: cgImage,
            maskBuffer: pb,
            instanceId: 1,
            normalizedTorsoRect: CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        )
        XCTAssertNotNil(sample)
        XCTAssertLessThan(sample!.r, 0.20, "不应受白色背景污染")
        XCTAssertGreaterThan(sample!.b, 0.65, "应精准提取前景蓝色球衣")
    }

    func testPerceptualLabDistanceIsRobustToShadowOnColoredJerseyYetSeparatesBlackWhiteAndRedBlue() {
        let brightBlue = JerseyColorSample(r: 0.14, g: 0.34, b: 0.82)
        let shadowBlue = JerseyColorSample(r: 0.08, g: 0.20, b: 0.52) // 同件蓝衣进入阴影变暗
        let brightRed  = JerseyColorSample(r: 0.80, g: 0.16, b: 0.16)
        let white      = JerseyColorSample(r: 0.86, g: 0.87, b: 0.85)
        let black      = JerseyColorSample(r: 0.12, g: 0.13, b: 0.14)

        let sameBlueShadowDist = brightBlue.perceptualDistance(to: shadowBlue)
        let blueVsRedDist = brightBlue.perceptualDistance(to: brightRed)
        let blueVsWhiteDist = brightBlue.perceptualDistance(to: white)
        let blackVsWhiteDist = black.perceptualDistance(to: white)

        XCTAssertLessThan(sameBlueShadowDist, 0.32, "同件蓝衣进阴影不应触发重罚或硬冲突")
        XCTAssertGreaterThan(blueVsRedDist, 0.70, "蓝衣与红衣应保持极高色度距离")
        XCTAssertGreaterThan(blueVsWhiteDist, 0.55, "蓝衣与白衣应清晰分离")
        XCTAssertGreaterThan(blackVsWhiteDist, 0.70, "黑衣与白衣应清晰分离")
    }

    // MARK: - P1: 离群帧过滤 + Set-to-Set 匹配

    func testRobustAverageDropsOutlierFrameAndSetToSetBoostsCrossViewMatch() {
        var clean1 = [Float](repeating: 0, count: 64); clean1[0] = 0.98; clean1[1] = 0.20
        var clean2 = [Float](repeating: 0, count: 64); clean2[0] = 0.99; clean2[1] = 0.14
        var outlier = [Float](repeating: 0, count: 64); outlier[10] = 1.0 // 串号脏帧

        let m1 = ModalityEmbedding(osnet: clean1, foundation: nil)
        let m2 = ModalityEmbedding(osnet: clean2, foundation: nil)
        let mOut = ModalityEmbedding(osnet: outlier, foundation: nil)

        let res = ModalityEmbedding.robustAverage([(m1, 1.0), (m2, 1.0), (mOut, 1.0)])
        XCTAssertNotNil(res)
        XCTAssertEqual(res?.keptFrames.count, 2, "应自动剔除 1 帧明显离群的串号脏帧")
        XCTAssertGreaterThan(res!.prototype.similarity(to: m1), 0.99)

        // Set-to-Set：片段 A（2正1背）vs 片段 B（1正2背）
        var front = [Float](repeating: 0, count: 64); front[0] = 1.0
        var back  = [Float](repeating: 0, count: 64); back[1] = 1.0
        let mf = ModalityEmbedding(osnet: front, foundation: nil)
        let mb = ModalityEmbedding(osnet: back, foundation: nil)
        let framesA = [mf, mf, mb]
        let framesB = [mf, mb, mb]
        let protoA = ModalityEmbedding.average(framesA)!
        let protoB = ModalityEmbedding.average(framesB)!

        let protoOnly = protoA.similarity(to: protoB)
        let setSim = ModalityEmbedding.setToSetSimilarity(protoA: protoA, framesA: framesA, protoB: protoB, framesB: framesB)
        XCTAssertGreaterThan(setSim, protoOnly + 0.05, "Set-to-Set 跨视角匹配应显著拉近同人相似度")
    }

    // MARK: - P1: 场内特征去均值中心化（Scene Centering）

    func testSceneCenteringSuppressesSharedBackgroundBias() {
        // 模拟同一球馆背景在 dim 0 上注入 0.85 公共底噪，导致两个完全不同的人（dim 1 vs dim 2）原始余弦高达 ~0.72
        func makeItem(_ id: String, playerDim: Int, jitter: Float) -> ClusterInput {
            var v = [Float](repeating: 0, count: 64)
            v[0] = 0.85
            v[playerDim] = 0.50 + jitter
            let mod = ModalityEmbedding(osnet: v, foundation: nil)
            return ClusterInput(clipId: id, vector: mod.fusedVector, modalityEmbedding: mod)
        }
        let items = [
            makeItem("a1", playerDim: 1, jitter: 0.01),
            makeItem("a2", playerDim: 1, jitter: -0.01),
            makeItem("b1", playerDim: 2, jitter: 0.01),
            makeItem("b2", playerDim: 2, jitter: -0.01),
            makeItem("c1", playerDim: 3, jitter: 0.01),
            makeItem("c2", playerDim: 3, jitter: -0.01)
        ]

        let rawSame = items[0].modalityEmbedding!.similarity(to: items[1].modalityEmbedding!)
        let rawDiff = items[0].modalityEmbedding!.similarity(to: items[2].modalityEmbedding!)
        let rawMargin = rawSame - rawDiff

        let (centered, applied) = ShooterClusterer.applySceneCentering(to: items, beta: 0.70)
        XCTAssertTrue(applied)
        let cenSame = centered[0].modalityEmbedding!.similarity(to: centered[1].modalityEmbedding!)
        let cenDiff = centered[0].modalityEmbedding!.similarity(to: centered[2].modalityEmbedding!)
        let cenMargin = cenSame - cenDiff

        XCTAssertGreaterThan(cenMargin, rawMargin * 2.0, "场内去均值中心化应大幅拉开类内与类间间隔")
    }

    // MARK: - P1: 质心重分配精炼（Leave-One-Out Reassignment）

    func testCentroidRefinementFixesMisassignedMemberWhileRespectingHardConflict() {
        let blue = BodyProfile(relativeHeight: 1.0, aspectRatio: 0.32, skeletonBuildRatio: 0.45,
                               jerseyColor: JerseyColorSample(r: 0.15, g: 0.30, b: 0.78), sampleCount: 3)
        let red  = BodyProfile(relativeHeight: 1.0, aspectRatio: 0.32, skeletonBuildRatio: 0.45,
                               jerseyColor: JerseyColorSample(r: 0.80, g: 0.15, b: 0.15), sampleCount: 3)
        // 0,1 在簇 0；2,3 在簇 1；但 1 实际和簇 1（2,3）高度相似且同色，应被迁入簇 1；4 穿红衣即使向量像簇 1 也不应迁入
        let items = [
            ClusterInput(clipId: "0", vector: [1, 0, 0, 0], bodyProfile: blue),
            ClusterInput(clipId: "1", vector: [0.1, 0.99, 0, 0], bodyProfile: blue),
            ClusterInput(clipId: "2", vector: [0, 1, 0, 0], bodyProfile: blue),
            ClusterInput(clipId: "3", vector: [0, 0.98, 0.2, 0], bodyProfile: blue),
            ClusterInput(clipId: "4", vector: [0, 0.99, 0.1, 0], bodyProfile: red)
        ]
        var sim = Array(repeating: Array(repeating: Float(0), count: 5), count: 5)
        for i in 0..<5 {
            for j in 0..<5 {
                sim[i][j] = ShooterClusterer.cosineSimilarity(items[i].vector, items[j].vector)
            }
        }
        let refined = ShooterClusterer.refineClustersByCentroid(
            clusters: [[0, 1], [2, 3], [4]],
            items: items,
            sim: sim,
            minAcceptSim: 0.65
        )
        let groupOf1 = refined.first { $0.contains(1) }!
        let groupOf4 = refined.first { $0.contains(4) }!
        XCTAssertTrue(groupOf1.contains(2) && groupOf1.contains(3), "错分同色成员 1 应被精炼迁移至簇 [2,3]")
        XCTAssertFalse(groupOf4.contains(2), "异色红衣成员 4 受硬冲突护栏保护绝不应迁入蓝衣簇")
    }

    // MARK: - P1: 篮下高重叠时安全从退防散开窗补采干净帧

    func testCleanFrameSelectorPullsPostShotLowOverlapFrameWhenPrimaryIsCrowded() {
        let tShot: TimeInterval = 2.8
        let box = CGRect(x: 0.40, y: 0.35, width: 0.08, height: 0.24)
        let snapshots = [
            // 出手主窗口 ±1.0s 内全部处于篮下高重叠
            CleanFrameSnapshot(timestamp: 2.50, shooterBox: box, shooterConfidence: 0.85, maxOverlap: 0.35),
            CleanFrameSnapshot(timestamp: 2.80, shooterBox: box, shooterConfidence: 0.85, maxOverlap: 0.42),
            CleanFrameSnapshot(timestamp: 3.10, shooterBox: box, shooterConfidence: 0.85, maxOverlap: 0.28),
            // 退防散开窗 (tShot + 1.35s) 无串号且 0 重叠
            CleanFrameSnapshot(timestamp: 4.15, shooterBox: box.offsetBy(dx: 0.03, dy: 0), shooterConfidence: 0.90, maxOverlap: 0.00)
        ]

        let picked = CleanFrameSelector.select(snapshots: snapshots, shotTimestamp: tShot, maxFrames: 4)
        XCTAssertTrue(picked.contains { abs($0.timestamp - 4.15) < 0.01 }, "主窗口全高重叠时应安全采纳退防散开零重叠帧")
        XCTAssertEqual(picked.first?.timestamp ?? 0, 4.15, accuracy: 0.01, "零重叠无串号退防帧应排首位用于代表头像")
    }
}
