//
//  ShooterGroupingTests.swift
//  VideoAnalysisSDKTests
//

import XCTest
import CoreGraphics
@testable import VideoAnalysisSDK

final class ShooterGroupingTests: XCTestCase {

    func testSimpleIoUTrackerMaintainsConsistentIDs() {
        let tracker = SimpleIoUTracker(iouThreshold: 0.22, maxMissed: 3)

        let f1 = tracker.update(detections: [
            (0.9, CGRect(x: 0.10, y: 0.20, width: 0.10, height: 0.30)),
            (0.85, CGRect(x: 0.60, y: 0.20, width: 0.10, height: 0.30))
        ])
        XCTAssertEqual(f1.count, 2)
        let idLeft = f1.first { $0.box.minX < 0.3 }!.trackId
        let idRight = f1.first { $0.box.minX > 0.5 }!.trackId
        XCTAssertNotEqual(idLeft, idRight)

        // 稍微移动后应保持原 ID
        let f2 = tracker.update(detections: [
            (0.88, CGRect(x: 0.61, y: 0.21, width: 0.10, height: 0.30)),
            (0.92, CGRect(x: 0.11, y: 0.20, width: 0.10, height: 0.30))
        ])
        XCTAssertEqual(f2.first { $0.box.minX < 0.3 }?.trackId, idLeft)
        XCTAssertEqual(f2.first { $0.box.minX > 0.5 }?.trackId, idRight)
    }

    func testShooterPoseScorerPrefersRaisedWristOverStandingBystander() {
        let ball = CGPoint(x: 0.25, y: 0.22)

        // 左侧举手投篮者（手腕在肩膀上方，离球近）
        let shooterBox = CGRect(x: 0.20, y: 0.25, width: 0.10, height: 0.35)
        var shooterKpts = Array(repeating: (x: CGFloat(0), y: CGFloat(0), conf: Float(0)), count: 17)
        shooterKpts[5] = (0.23, 0.32, 0.9) // left shoulder
        shooterKpts[6] = (0.27, 0.32, 0.9) // right shoulder
        shooterKpts[9] = (0.24, 0.24, 0.9) // left wrist raised
        shooterKpts[10] = (0.26, 0.23, 0.9) // right wrist raised
        shooterKpts[11] = (0.23, 0.44, 0.9)
        shooterKpts[12] = (0.27, 0.44, 0.9)

        // 旁边垂手站立的防守人（手腕在髋部下方）
        let bystanderBox = CGRect(x: 0.26, y: 0.25, width: 0.12, height: 0.40)
        var bystanderKpts = Array(repeating: (x: CGFloat(0), y: CGFloat(0), conf: Float(0)), count: 17)
        bystanderKpts[5] = (0.29, 0.33, 0.9)
        bystanderKpts[6] = (0.34, 0.33, 0.9)
        bystanderKpts[9] = (0.29, 0.52, 0.9) // wrist down
        bystanderKpts[10] = (0.34, 0.52, 0.9)
        bystanderKpts[11] = (0.29, 0.47, 0.9)
        bystanderKpts[12] = (0.34, 0.47, 0.9)

        let matches = ShooterPoseScorer.scoreFrame(
            ballCenter: ball,
            trackedPersons: [
                TrackedPerson(trackId: 1, confidence: 0.9, box: shooterBox),
                TrackedPerson(trackId: 2, confidence: 0.9, box: bystanderBox)
            ],
            poses: [
                PoseDetection(box: shooterBox, confidence: 0.9, keypoints: shooterKpts),
                PoseDetection(box: bystanderBox, confidence: 0.9, keypoints: bystanderKpts)
            ],
            ballRising: true
        )

        XCTAssertEqual(matches.first?.trackId, 1)
        XCTAssertEqual(matches.first?.raised, true)
    }

    // MARK: - 射手定位：最后一手优先 & 持球连续性防封盖防守人抢人

    private func event(
        _ timestamp: TimeInterval,
        score: Double,
        trackId: Int,
        raised: Bool,
        ballRising: Bool = true,
        ballApproachingRim: Bool = true,
        prePossessionFrames: Int = 0
    ) -> ShooterEvent {
        ShooterEvent(
            timestamp: timestamp,
            score: score,
            trackId: trackId,
            raised: raised,
            ballRising: ballRising,
            ballApproachingRim: ballApproachingRim,
            prePossessionFrames: prePossessionFrames
        )
    }

    /// A 传给 B、B 进球：A 在窗口里帧数再多也不能靠累计票数抢走分组。
    func testShooterFinderPrefersLastReleaseOverAccumulatedPasserVotes() {
        var events: [ShooterEvent] = []
        // 传球人 A：进球前 1.0–1.6s 大量靠近球的举手帧（模拟高吊传球）
        for i in 0..<10 {
            events.append(event(3.4 + Double(i) * 0.066, score: 1.0, trackId: 1, raised: true))
        }
        // 射手 B：进球前 0.5s 才真正出手
        events.append(event(4.5, score: 1.4, trackId: 2, raised: true))

        let selection = ShooterFinder.selectShooter(events: events, goalTimestamp: 5.0)

        XCTAssertEqual(selection?.trackId, 2)
        XCTAssertEqual(selection?.shotTimestamp ?? 0, 4.5, accuracy: 0.001)
        XCTAssertEqual(selection?.raised, true)
    }

    /// 射手在 t=4.2s 持球出手，篮下防守人在 t=4.65s 举手干扰飞过的球（此前未持球）：应选中真正射手而非防守人。
    func testShooterFinderPrefersPossessedShooterOverContestingDefender() {
        let events = [
            // 真正射手：出手前持续持球 3 帧
            event(4.15, score: 1.25, trackId: 10, raised: true, prePossessionFrames: 3),
            event(4.22, score: 1.35, trackId: 10, raised: true, prePossessionFrames: 3),
            // 扑防/篮下防守人：仅在球飞过头顶的 1 帧里举手靠近球（prePossessionFrames == 0）
            event(4.65, score: 1.40, trackId: 20, raised: true, prePossessionFrames: 0)
        ]

        let selection = ShooterFinder.selectShooter(events: events, goalTimestamp: 5.0)

        XCTAssertEqual(selection?.trackId, 10)
        XCTAssertEqual(selection?.shotTimestamp ?? 0, 4.22, accuracy: 0.001)
    }

    /// 没有明确的“最后一手”时，退回带时间衰减的投票：近期帧应压过更早的大量帧。
    func testShooterFinderFallsBackToTimeDecayedVotesWithoutRelease() {
        var events: [ShooterEvent] = []
        for _ in 0..<10 {
            events.append(event(3.5, score: 1.0, trackId: 1, raised: false, ballRising: false, ballApproachingRim: false))
        }
        events.append(event(4.7, score: 1.0, trackId: 2, raised: false, ballRising: false, ballApproachingRim: false))

        let selection = ShooterFinder.selectShooter(events: events, goalTimestamp: 5.0)

        XCTAssertEqual(selection?.trackId, 2)
    }

    /// 同一人连续两次出手时，取离进球最近的那一次作为出手时刻。
    func testShooterFinderUsesLatestReleaseTimestampOfWinningTrack() {
        let events = [
            event(4.2, score: 1.5, trackId: 2, raised: true),
            event(4.6, score: 1.2, trackId: 2, raised: true)
        ]

        let selection = ShooterFinder.selectShooter(events: events, goalTimestamp: 5.0)

        XCTAssertEqual(selection?.trackId, 2)
        XCTAssertEqual(selection?.shotTimestamp ?? 0, 4.6, accuracy: 0.001)
    }

    func testShooterFinderReturnsNilForEmptyEvents() {
        XCTAssertNil(ShooterFinder.selectShooter(events: [], goalTimestamp: 5.0))
    }

    // MARK: - 透视身高与体型融合聚类

    /// 远景高个子（像素更小）vs 近景矮个子（像素更大）：经透视回归校正后相对身高能正确区分。
    func testPerspectiveHeightModelEliminatesDepthBias() {
        // 真实透视规律：expectedHeight(footY) = 0.5 * footY - 0.05
        let samples: [PerspectiveHeightSample] = [
            PerspectiveHeightSample(footY: 0.40, height: 0.15),
            PerspectiveHeightSample(footY: 0.45, height: 0.175),
            PerspectiveHeightSample(footY: 0.50, height: 0.20),
            PerspectiveHeightSample(footY: 0.55, height: 0.225),
            PerspectiveHeightSample(footY: 0.60, height: 0.25),
            PerspectiveHeightSample(footY: 0.65, height: 0.275),
            PerspectiveHeightSample(footY: 0.70, height: 0.30),
            PerspectiveHeightSample(footY: 0.75, height: 0.325),
            PerspectiveHeightSample(footY: 0.80, height: 0.35),
            PerspectiveHeightSample(footY: 0.85, height: 0.375),
            // 加入一个起跳离群点，验证两轮稳健拟合不被带偏
            PerspectiveHeightSample(footY: 0.60, height: 0.45)
        ]

        let model = PerspectiveHeightModel.fit(samples: samples)
        XCTAssertNotNil(model)

        // 高个子站在远处（footY=0.50，期望高度 0.20，实际 0.23 -> 相对身高 1.15）
        let tallFarBox = CGRect(x: 0.40, y: 0.27, width: 0.08, height: 0.23)
        // 矮个子站在近处（footY=0.80，期望高度 0.35，实际 0.30 -> 相对身高 0.857）
        let shortNearBox = CGRect(x: 0.40, y: 0.50, width: 0.12, height: 0.30)

        let tallRatio = model?.relativeHeight(for: tallFarBox) ?? 0
        let shortRatio = model?.relativeHeight(for: shortNearBox) ?? 0
        XCTAssertGreaterThan(tallRatio, 1.10)
        XCTAssertLessThan(shortRatio, 0.90)
    }

    func testBodyProfileExtractsSkeletonBuildRatio() {
        var broadKpts = Array(repeating: (x: CGFloat(0), y: CGFloat(0), conf: Float(0)), count: 17)
        broadKpts[5] = (0.40, 0.30, 0.9)
        broadKpts[6] = (0.56, 0.30, 0.9) // 宽肩 0.16
        broadKpts[11] = (0.42, 0.50, 0.9)
        broadKpts[12] = (0.54, 0.50, 0.9) // 宽髋 0.12，躯干 0.20

        var slimKpts = Array(repeating: (x: CGFloat(0), y: CGFloat(0), conf: Float(0)), count: 17)
        slimKpts[5] = (0.45, 0.30, 0.9)
        slimKpts[6] = (0.51, 0.30, 0.9) // 窄肩 0.06
        slimKpts[11] = (0.46, 0.50, 0.9)
        slimKpts[12] = (0.50, 0.50, 0.9) // 窄髋 0.04，躯干 0.20

        let broadRatio = BodyProfile.extractSkeletonBuildRatio(
            from: PoseDetection(box: CGRect(x: 0.38, y: 0.20, width: 0.20, height: 0.50), confidence: 0.9, keypoints: broadKpts)
        )
        let slimRatio = BodyProfile.extractSkeletonBuildRatio(
            from: PoseDetection(box: CGRect(x: 0.43, y: 0.20, width: 0.10, height: 0.50), confidence: 0.9, keypoints: slimKpts)
        )

        XCTAssertNotNil(broadRatio)
        XCTAssertNotNil(slimRatio)
        XCTAssertGreaterThan(broadRatio!, slimRatio! * 1.5)
    }

    /// 穿同色球衣（OSNet 余弦相似度高达 0.85 > 0.78）但身高/体型差异明显的两人应被拆开；同一人不同片段仍保持合并。
    func testClusterSeparatesSameJerseyPlayersWithDistinctHeightAndBuild() {
        // 两组外观非常接近的向量（余弦相似度约 0.85）
        let jerseyA1 = ShooterClusterer.l2Normalize([0.90, 0.40, 0.15, 0.05])
        let jerseyA2 = ShooterClusterer.l2Normalize([0.88, 0.43, 0.16, 0.06])
        let jerseyB1 = ShooterClusterer.l2Normalize([0.76, 0.58, 0.26, 0.12])
        let jerseyB2 = ShooterClusterer.l2Normalize([0.74, 0.60, 0.27, 0.13])

        // 验证纯 OSNet 下他们确实会被误合并（> 0.78）
        XCTAssertGreaterThan(ShooterClusterer.cosineSimilarity(jerseyA1, jerseyB1), 0.78)

        let tallSlim = BodyProfile(relativeHeight: 1.14, aspectRatio: 0.28, skeletonBuildRatio: 0.36, sampleCount: 3)
        let shortStocky = BodyProfile(relativeHeight: 0.88, aspectRatio: 0.46, skeletonBuildRatio: 0.62, sampleCount: 3)

        let (assignments, groupCount) = ShooterClusterer.cluster(
            items: [
                ClusterInput(clipId: "tall_1", vector: jerseyA1, bodyProfile: tallSlim),
                ClusterInput(clipId: "tall_2", vector: jerseyA2, bodyProfile: tallSlim),
                ClusterInput(clipId: "short_1", vector: jerseyB1, bodyProfile: shortStocky),
                ClusterInput(clipId: "short_2", vector: jerseyB2, bodyProfile: shortStocky)
            ],
            threshold: 0.78
        )

        XCTAssertEqual(groupCount, 2)
        XCTAssertEqual(assignments["tall_1"], assignments["tall_2"])
        XCTAssertEqual(assignments["short_1"], assignments["short_2"])
        XCTAssertNotEqual(assignments["tall_1"], assignments["short_1"])
    }

    func testAverageLinkageClusteringSeparatesDistinctPlayers() {
        let a1 = ShooterClusterer.l2Normalize([1.0, 0.1, 0.0, 0.0])
        let a2 = ShooterClusterer.l2Normalize([0.98, 0.15, 0.02, 0.0])
        let a3 = ShooterClusterer.l2Normalize([0.96, 0.12, -0.02, 0.0])
        let b1 = ShooterClusterer.l2Normalize([0.0, 0.05, 1.0, 0.1])
        let b2 = ShooterClusterer.l2Normalize([0.02, 0.0, 0.99, 0.08])

        let (assignments, count) = ShooterClusterer.cluster(
            embeddings: [
                ("c1", a1), ("c2", b1), ("c3", a2), ("c4", b2), ("c5", a3)
            ],
            threshold: 0.78
        )

        XCTAssertEqual(count, 2)
        // 3 个球的分组排在 Player_A，2 个球的分组排在 Player_B
        XCTAssertEqual(assignments["c1"], "Player_A")
        XCTAssertEqual(assignments["c3"], "Player_A")
        XCTAssertEqual(assignments["c5"], "Player_A")
        XCTAssertEqual(assignments["c2"], "Player_B")
        XCTAssertEqual(assignments["c4"], "Player_B")
    }
}
