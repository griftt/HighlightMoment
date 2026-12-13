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

    // MARK: - 方案 1：抛物线轨迹拟合与反推出手点

    /// 运球/传球离群点 + 真实空中抛物线混合时，RANSAC 应只拟合飞向篮筐的真实抛物线，并能准确回溯出手点。
    func testBallTrajectoryModelFitsArcAndIgnoresDribbleOutliers() {
        let tGoal = 5.0
        let rim = CGPoint(x: 0.50, y: 0.16)
        // 真实投篮抛物线：tau = t - 5.0，x(tau) = 0.50 + 0.30 * tau，y(tau) = 0.80 * tau^2 + 0.45 * tau + 0.16
        // 在 t = 4.0 (tau = -1.0) 时，x = 0.20, y = 0.80 - 0.45 + 0.16 = 0.51
        var samples: [BallSample] = [
            // 早期运球离群点（不在抛物线上）
            BallSample(timestamp: 3.1, position: CGPoint(x: 0.18, y: 0.78)),
            BallSample(timestamp: 3.3, position: CGPoint(x: 0.19, y: 0.62)),
            BallSample(timestamp: 3.5, position: CGPoint(x: 0.20, y: 0.80)),
            BallSample(timestamp: 3.7, position: CGPoint(x: 0.21, y: 0.64))
        ]
        // 空中飞行段（t = 4.15 ... 4.90，故意省略 t = 4.0 出手瞬间模拟手部遮挡漏检）
        for t in stride(from: 4.15, through: 4.90, by: 0.125) {
            let tau = t - tGoal
            let x = 0.50 + 0.30 * tau
            let y = 0.80 * tau * tau + 0.45 * tau + 0.16
            samples.append(BallSample(timestamp: t, position: CGPoint(x: x, y: y)))
        }

        let model = BallTrajectoryModel.fit(samples: samples, goalTimestamp: tGoal, rimAnchor: rim)
        XCTAssertNotNil(model)
        guard let model else { return }

        XCTAssertEqual(model.halfG, 0.80, accuracy: 0.05)
        XCTAssertGreaterThanOrEqual(model.inlierCount, 6)
        // 反推漏检的出手点 t = 4.0 应精确落在 (0.20, 0.51) 附近
        let launchPred = model.predict(at: 4.0)
        XCTAssertEqual(launchPred.x, 0.20, accuracy: 0.025)
        XCTAssertEqual(launchPred.y, 0.51, accuracy: 0.025)
        XCTAssertTrue(model.isInLaunchBacktrackWindow(4.0))
        XCTAssertTrue(model.isAfterLaunchPhase(4.65))

        // 真正射手手腕在 t = 4.0 附近应得到高吻合分，而空中中后段防守人应为 0
        let shooterBonus = model.launchAlignmentBonus(at: 4.0, wristPoint: CGPoint(x: 0.21, y: 0.50), personHeight: 0.30)
        let lateDefenderBonus = model.launchAlignmentBonus(at: 4.65, wristPoint: model.predict(at: 4.65), personHeight: 0.30)
        XCTAssertGreaterThan(shooterBonus, 0.6)
        XCTAssertEqual(lateDefenderBonus, 0.0, accuracy: 0.001)
    }

    // MARK: - 方案 2：多帧投篮动作时序几何评分

    private func makePoseSample(
        t: TimeInterval,
        box: CGRect,
        nose: CGPoint,
        shoulder: CGPoint,
        elbow: CGPoint,
        wrist: CGPoint
    ) -> TrackedPoseSample {
        var kpts = Array(repeating: (x: CGFloat(0), y: CGFloat(0), conf: Float(0)), count: 17)
        kpts[0] = (nose.x, nose.y, 0.9)
        // 右侧投篮臂：6=右肩, 8=右肘, 10=右腕；同时补左肩 5
        kpts[5] = (shoulder.x - 0.03, shoulder.y, 0.9)
        kpts[6] = (shoulder.x, shoulder.y, 0.9)
        kpts[8] = (elbow.x, elbow.y, 0.9)
        kpts[10] = (wrist.x, wrist.y, 0.9)
        kpts[11] = (shoulder.x - 0.02, box.minY + box.height * 0.55, 0.9)
        kpts[12] = (shoulder.x, box.minY + box.height * 0.55, 0.9)
        return TrackedPoseSample(
            timestamp: t,
            box: box,
            pose: PoseDetection(box: box, confidence: 0.9, keypoints: kpts)
        )
    }

    /// 完整投篮动作（蓄力弯肘 -> 伸臂推射 + 手腕上冲 + 起跳 + 面向篮筐 + 压腕跟随）得分应显著高于静止背对篮筐举手的防守人。
    func testShootingMotionAnalyzerScoresRealShotHigherThanBackFacingDefender() {
        let rim = CGPoint(x: 0.70, y: 0.15)
        let ballAtRelease = CGPoint(x: 0.30, y: 0.28)

        // 真正射手（位于左侧 x≈0.25，面向右侧篮筐，t=4.20 出手）
        let shooterSamples: [TrackedPoseSample] = [
            // t=3.95：站立蓄力，肘弯曲约 85°
            makePoseSample(
                t: 3.95,
                box: CGRect(x: 0.20, y: 0.42, width: 0.10, height: 0.32),
                nose: CGPoint(x: 0.26, y: 0.45),
                shoulder: CGPoint(x: 0.25, y: 0.50),
                elbow: CGPoint(x: 0.28, y: 0.53),
                wrist: CGPoint(x: 0.28, y: 0.46)
            ),
            // t=4.20：起跳出手（footY 从 0.74 抬升到 0.69），肘高抬且手臂伸展至 >150°，手腕上冲指向篮筐
            makePoseSample(
                t: 4.20,
                box: CGRect(x: 0.20, y: 0.37, width: 0.10, height: 0.32),
                nose: CGPoint(x: 0.265, y: 0.40),
                shoulder: CGPoint(x: 0.25, y: 0.44),
                elbow: CGPoint(x: 0.275, y: 0.37),
                wrist: CGPoint(x: 0.295, y: 0.29)
            ),
            // t=4.35：压腕跟随滞留
            makePoseSample(
                t: 4.35,
                box: CGRect(x: 0.20, y: 0.40, width: 0.10, height: 0.32),
                nose: CGPoint(x: 0.265, y: 0.43),
                shoulder: CGPoint(x: 0.25, y: 0.47),
                elbow: CGPoint(x: 0.275, y: 0.40),
                wrist: CGPoint(x: 0.295, y: 0.32)
            )
        ]

        // 防守人（位于 x≈0.36，背对右侧篮筐面向左侧射手，手臂一直僵直举高，出手后才补防起跳）
        let defenderSamples: [TrackedPoseSample] = [
            makePoseSample(
                t: 3.95,
                box: CGRect(x: 0.32, y: 0.42, width: 0.10, height: 0.32),
                nose: CGPoint(x: 0.34, y: 0.45),
                shoulder: CGPoint(x: 0.37, y: 0.50),
                elbow: CGPoint(x: 0.35, y: 0.42),
                wrist: CGPoint(x: 0.33, y: 0.33)
            ),
            makePoseSample(
                t: 4.20,
                box: CGRect(x: 0.32, y: 0.42, width: 0.10, height: 0.32),
                nose: CGPoint(x: 0.34, y: 0.45),
                shoulder: CGPoint(x: 0.37, y: 0.50),
                elbow: CGPoint(x: 0.35, y: 0.42),
                wrist: CGPoint(x: 0.33, y: 0.33)
            ),
            // 滞后起跳补防
            makePoseSample(
                t: 4.45,
                box: CGRect(x: 0.32, y: 0.36, width: 0.10, height: 0.32),
                nose: CGPoint(x: 0.34, y: 0.39),
                shoulder: CGPoint(x: 0.37, y: 0.44),
                elbow: CGPoint(x: 0.35, y: 0.36),
                wrist: CGPoint(x: 0.33, y: 0.27)
            )
        ]

        let shooterScore = ShootingMotionAnalyzer.evaluate(
            at: 4.20,
            ballCenter: ballAtRelease,
            samples: shooterSamples,
            rimAnchor: rim,
            baselineFootY: 0.74
        )
        let defenderScore = ShootingMotionAnalyzer.evaluate(
            at: 4.20,
            ballCenter: ballAtRelease,
            samples: defenderSamples,
            rimAnchor: rim,
            baselineFootY: 0.74
        )

        XCTAssertGreaterThan(shooterScore.armExtensionScore, 0.35)
        XCTAssertGreaterThan(shooterScore.wristImpulseScore, 0.25)
        XCTAssertGreaterThan(shooterScore.jumpLiftScore, 0.15)
        XCTAssertGreaterThan(shooterScore.facingRimScore, 0.15)
        XCTAssertLessThan(defenderScore.facingRimScore, 0.0)
        XCTAssertLessThan(defenderScore.jumpLiftScore, 0.0)
        XCTAssertGreaterThan(shooterScore.total, defenderScore.total + 0.8)
    }

    /// 接球即投（prePossessionFrames == 0）时，抛物线起飞吻合度 + 投篮动作分仍能击败更晚发生的篮下空中防守干扰。
    func testShooterFinderUsesTrajectoryAndMotionToBeatLateAirDefender() {
        let events = [
            ShooterEvent(
                timestamp: 4.10,
                score: 1.25,
                trackId: 7,
                raised: true,
                ballRising: true,
                ballApproachingRim: true,
                prePossessionFrames: 0,
                shootingActionScore: 1.05,
                trajectoryBonus: 0.85,
                isAfterTrajectoryLaunch: false
            ),
            ShooterEvent(
                timestamp: 4.65,
                score: 1.45,
                trackId: 9,
                raised: true,
                ballRising: true,
                ballApproachingRim: true,
                prePossessionFrames: 0,
                shootingActionScore: -0.10,
                trajectoryBonus: 0.0,
                isAfterTrajectoryLaunch: true
            )
        ]

        let selection = ShooterFinder.selectShooter(events: events, goalTimestamp: 5.0)
        XCTAssertEqual(selection?.trackId, 7)
        XCTAssertEqual(selection?.shotTimestamp ?? 0, 4.10, accuracy: 0.001)
    }

    // MARK: - 方案 3：端侧轻量骨架时序动作分类器特征提取与概率融合

    func testShootingActionFeatureExtractorProducesNormalized12x40Tensor() {
        let rim = CGPoint(x: 0.70, y: 0.15)
        let box = CGRect(x: 0.20, y: 0.37, width: 0.10, height: 0.32)
        let sample = makePoseSample(
            t: 4.20,
            box: box,
            nose: CGPoint(x: 0.26, y: 0.40),
            shoulder: CGPoint(x: 0.25, y: 0.44),
            elbow: CGPoint(x: 0.275, y: 0.37),
            wrist: CGPoint(x: 0.295, y: 0.29)
        )
        let ball = BallSample(timestamp: 4.20, position: CGPoint(x: 0.30, y: 0.28))

        let features = ShootingActionFeatureExtractor.extract(
            at: 4.20,
            samples: [sample],
            ballSamples: [ball],
            rimAnchor: rim,
            baselineFootY: 0.74
        )

        XCTAssertEqual(
            features.count,
            ShootingActionFeatureExtractor.sequenceLength * ShootingActionFeatureExtractor.featureDim
        )
        // t=4.20 位于 [3.65, 4.45] 中的第 7~8 帧，球可见标志应为 1.0，起跳抬升量 > 0，且篮筐方向 x > 0
        let frameIdx = 7
        let base = frameIdx * ShootingActionFeatureExtractor.featureDim
        XCTAssertEqual(features[base + 36], 1.0, accuracy: 0.001)
        XCTAssertGreaterThan(features[base + 37], 0.5) // 篮筐在右侧 -> dir_rim_x > 0
        XCTAssertGreaterThan(features[base + 39], 0.1) // footY 0.69 < baseline 0.74 -> lift > 0
    }

    func testShooterFinderFusesActionClassifierProbability() {
        let events = [
            // 候选 1：外观/几何分数略低，但动作分类器高度确认在投篮 (0.94)
            ShooterEvent(
                timestamp: 4.30,
                score: 1.15,
                trackId: 11,
                raised: true,
                ballRising: true,
                ballApproachingRim: true,
                prePossessionFrames: 1,
                shootingActionScore: 0.30,
                trajectoryBonus: 0.40,
                shootingActionProbability: 0.94
            ),
            // 候选 2：单帧分数略高，但动作分类器判定不是投篮动作 (0.08)
            ShooterEvent(
                timestamp: 4.32,
                score: 1.30,
                trackId: 22,
                raised: true,
                ballRising: true,
                ballApproachingRim: true,
                prePossessionFrames: 1,
                shootingActionScore: 0.30,
                trajectoryBonus: 0.40,
                shootingActionProbability: 0.08
            )
        ]

        let selection = ShooterFinder.selectShooter(events: events, goalTimestamp: 5.0)
        XCTAssertEqual(selection?.trackId, 11)
    }

    // MARK: - Gemini Set-of-Mark 响应解析

    func testGeminiResponseParserHandlesFencedAndNullJSON() {
        let fenced = """
        ```json
        {"shooter_box_id": 3, "shot_timestamp": 2.8, "confidence": "high", "reason": "Right corner 3pt"}
        ```
        """
        let parsed = GeminiShooterResolver.parseResponseJSON(fenced)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.shooter_box_id, 3)
        XCTAssertEqual(parsed?.shot_timestamp ?? 0, 2.8, accuracy: 0.001)
        XCTAssertEqual(parsed?.confidence, "high")

        let nullBox = #"{"shooter_box_id": null, "shot_timestamp": null, "confidence": "low", "reason": "occluded"}"#
        let parsedNull = GeminiShooterResolver.parseResponseJSON(nullBox)
        XCTAssertNotNil(parsedNull)
        XCTAssertNil(parsedNull?.shooter_box_id)
    }

    func testGeminiModelsListParserFiltersAndOrdersModels() {
        let json = """
        {
          "models": [
            {"name": "models/text-embedding-004", "supportedGenerationMethods": ["embedContent"]},
            {"name": "models/gemini-2.0-flash", "supportedGenerationMethods": ["generateContent"]},
            {"name": "models/gemini-2.5-pro", "supportedGenerationMethods": ["generateContent"]},
            {"name": "models/gemini-2.5-flash", "supportedGenerationMethods": ["generateContent"]},
            {"name": "models/imagen-3.0-generate-002", "supportedGenerationMethods": ["predict"]}
          ]
        }
        """
        let models = GeminiShooterResolver.parseModelsListJSON(Data(json.utf8))
        XCTAssertEqual(models, ["gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.0-flash"])
    }

    /// 黑白球衣在同侧背景下即使 OSNet 余弦相似度 > 0.80，也应被上衣主色调差异惩罚拆开。
    func testClusterSeparatesBlackAndWhiteJerseyPlayers() {
        let vA1 = ShooterClusterer.l2Normalize([0.90, 0.40, 0.15, 0.05])
        let vA2 = ShooterClusterer.l2Normalize([0.89, 0.42, 0.15, 0.05])
        let vB1 = ShooterClusterer.l2Normalize([0.82, 0.52, 0.20, 0.08])
        XCTAssertGreaterThan(ShooterClusterer.cosineSimilarity(vA1, vB1), 0.80)

        let blackJersey = BodyProfile(
            relativeHeight: 1.0,
            aspectRatio: 0.32,
            skeletonBuildRatio: 0.45,
            jerseyColor: JerseyColorSample(r: 0.14, g: 0.15, b: 0.16),
            sampleCount: 2
        )
        let whiteJersey = BodyProfile(
            relativeHeight: 1.0,
            aspectRatio: 0.32,
            skeletonBuildRatio: 0.45,
            jerseyColor: JerseyColorSample(r: 0.78, g: 0.79, b: 0.76),
            sampleCount: 2
        )

        let (assignments, groupCount) = ShooterClusterer.cluster(
            items: [
                ClusterInput(clipId: "black_1", vector: vA1, bodyProfile: blackJersey),
                ClusterInput(clipId: "black_2", vector: vA2, bodyProfile: blackJersey),
                ClusterInput(clipId: "white_1", vector: vB1, bodyProfile: whiteJersey)
            ],
            threshold: 0.78
        )

        XCTAssertEqual(groupCount, 2)
        XCTAssertEqual(assignments["black_1"], assignments["black_2"])
        XCTAssertNotEqual(assignments["black_1"], assignments["white_1"])
    }

    func testGeminiGroupingJSONParsers() {
        let batchRaw = """
        ```json
        {"groups": [[1, 3], [2, 4, 5]]}
        ```
        """
        let groups = GeminiShooterResolver.parseGroupingGroupsJSON(batchRaw, maxIndex: 5)
        XCTAssertEqual(groups, [[1, 3], [2, 4, 5]])

        let incRaw = #"{"assignments": {"1": "G1", "2": "N1"}}"#
        let map = GeminiShooterResolver.parseIncrementalGroupingJSON(incRaw)
        XCTAssertEqual(map?["1"], "G1")
        XCTAssertEqual(map?["2"], "N1")
    }

    func testLiveGemini5ClipsE2E() async throws {
        guard let keyFile = ProcessInfo.processInfo.environment["HM_GEMINI_KEY_FILE"],
              let outDir = ProcessInfo.processInfo.environment["HM_GEMINI_OUT_DIR"],
              let rawKey = try? String(contentsOfFile: keyFile, encoding: .utf8) else {
            throw XCTSkip("跳过在线 Gemini 端到端测试（未设置 HM_GEMINI_KEY_FILE）")
        }
        let apiKey = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw XCTSkip("Gemini API Key 为空")
        }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let resDir = repoRoot.appendingPathComponent("HighlightMoment/Resources")
        let clipsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/HighlightClips/DJI_20261208203828_0212_D")

        let clipNames = [
            "clip_10_201s.mp4",
            "clip_11_243s.mp4",
            "clip_12_260s.mp4",
            "clip_14_303s.mp4",
            "clip_15_309s.mp4"
        ]
        let inputs = clipNames.map { name in
            ClipGroupingInput(
                clipId: name,
                videoURL: clipsDir.appendingPathComponent(name),
                goalTimestampInClip: 4.0
            )
        }

        let geminiCfg = GeminiShooterConfig(
            apiKey: apiKey,
            model: "gemini-flash-latest",
            fallbackMode: .allClips
        )

        let service = try ShooterGroupingService(
            detectorModelURL: resDir.appendingPathComponent("best.mlpackage"),
            poseModelURL: resDir.appendingPathComponent("yolo11n-pose.mlpackage"),
            reidModelURL: resDir.appendingPathComponent("osnet_x1_0_msmt17.mlpackage"),
            config: ShooterGroupingConfig(
                similarityThreshold: 0.78,
                frameStride: 2,
                overlapReviewThreshold: 0.15,
                geminiConfig: geminiCfg
            )
        )

        let result = await service.groupClips(inputs)
        let outURL = URL(fileURLWithPath: outDir)
        try FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        print("=== GEMINI E2E RESULT (groups=\(result.groupCount)) ===")
        for item in result.items {
            let shotStr = item.shotTimestamp.map { String(format: "%.2fs", $0) } ?? "nil"
            print("CLIP=\(item.clipId) | group=\(item.groupId ?? "nil") | needsReview=\(item.needsReview) | shot=\(shotStr) | overlap=\(String(format: "%.2f", item.bestOverlap)) | avatarBytes=\(item.avatarJPEGData?.count ?? 0)")
            if let data = item.avatarJPEGData {
                let dst = outURL.appendingPathComponent(item.clipId.replacingOccurrences(of: ".mp4", with: "_avatar.jpg"))
                try data.write(to: dst)
            }
        }
        XCTAssertEqual(result.items.count, 5)
    }

    /// 对比第 1–10 个真实片段：纯本地内置引擎 vs 纯 Gemini AI 引擎（全 AI 找人 + 全 AI 分组）
    func testCompare1To10BothEngines() async throws {
        guard let keyFile = ProcessInfo.processInfo.environment["HM_GEMINI_KEY_FILE"],
              let outDir = ProcessInfo.processInfo.environment["HM_COMPARE_OUT_DIR"],
              let rawKey = try? String(contentsOfFile: keyFile, encoding: .utf8) else {
            throw XCTSkip("跳过 1-10 双引擎对比测试（未设置 HM_GEMINI_KEY_FILE / HM_COMPARE_OUT_DIR）")
        }
        let apiKey = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { throw XCTSkip("Gemini API Key 为空") }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let resDir = repoRoot.appendingPathComponent("HighlightMoment/Resources")
        let clipsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/HighlightClips/DJI_20261208203828_0212_D")

        let clipNames = [
            "clip_2_35s.mp4",
            "clip_3_43s.mp4",
            "clip_4_90s.mp4",
            "clip_5_98s.mp4",
            "clip_6_120s.mp4",
            "clip_7_175s.mp4",
            "clip_8_188s.mp4",
            "clip_9_199s.mp4",
            "clip_10_201s.mp4",
            "clip_11_243s.mp4"
        ]
        let inputs = clipNames.map { name in
            ClipGroupingInput(
                clipId: name,
                videoURL: clipsDir.appendingPathComponent(name),
                goalTimestampInClip: 4.0
            )
        }

        let builtInService = try ShooterGroupingService(
            detectorModelURL: resDir.appendingPathComponent("best.mlpackage"),
            poseModelURL: resDir.appendingPathComponent("yolo11n-pose.mlpackage"),
            reidModelURL: resDir.appendingPathComponent("osnet_x1_0_msmt17.mlpackage"),
            config: ShooterGroupingConfig(
                similarityThreshold: 0.78,
                frameStride: 2,
                overlapReviewThreshold: 0.15,
                geminiConfig: nil
            )
        )
        let builtInRes = await builtInService.groupClips(inputs)

        let aiService = try ShooterGroupingService(
            detectorModelURL: resDir.appendingPathComponent("best.mlpackage"),
            poseModelURL: resDir.appendingPathComponent("yolo11n-pose.mlpackage"),
            reidModelURL: resDir.appendingPathComponent("osnet_x1_0_msmt17.mlpackage"),
            config: ShooterGroupingConfig(
                similarityThreshold: 0.78,
                frameStride: 2,
                overlapReviewThreshold: 0.15,
                geminiConfig: GeminiShooterConfig(apiKey: apiKey, model: "gemini-flash-latest")
            )
        )
        let aiRes = await aiService.groupClips(inputs)

        let outURL = URL(fileURLWithPath: outDir)
        try FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        struct CompareItem: Codable {
            let clipId: String
            let builtInGroup: String?
            let builtInNeedsReview: Bool
            let builtInShot: Double?
            let builtInOverlap: Double
            let builtInAvatar: String?
            let aiGroup: String?
            let aiNeedsReview: Bool
            let aiShot: Double?
            let aiOverlap: Double
            let aiAvatar: String?
        }
        struct CompareReport: Codable {
            let builtInGroupCount: Int
            let aiGroupCount: Int
            let items: [CompareItem]
        }

        let builtInMap = Dictionary(uniqueKeysWithValues: builtInRes.items.map { ($0.clipId, $0) })
        let aiMap = Dictionary(uniqueKeysWithValues: aiRes.items.map { ($0.clipId, $0) })

        var rows: [CompareItem] = []
        for name in clipNames {
            let b = builtInMap[name]
            let a = aiMap[name]
            let stem = name.replacingOccurrences(of: ".mp4", with: "")
            var bFile: String?
            if let data = b?.avatarJPEGData {
                let fn = "builtin_\(stem).jpg"
                try data.write(to: outURL.appendingPathComponent(fn))
                bFile = fn
            }
            var aFile: String?
            if let data = a?.avatarJPEGData {
                let fn = "ai_\(stem).jpg"
                try data.write(to: outURL.appendingPathComponent(fn))
                aFile = fn
            }
            rows.append(CompareItem(
                clipId: name,
                builtInGroup: b?.groupId,
                builtInNeedsReview: b?.needsReview ?? true,
                builtInShot: b?.shotTimestamp,
                builtInOverlap: b?.bestOverlap ?? 1.0,
                builtInAvatar: bFile,
                aiGroup: a?.groupId,
                aiNeedsReview: a?.needsReview ?? true,
                aiShot: a?.shotTimestamp,
                aiOverlap: a?.bestOverlap ?? 1.0,
                aiAvatar: aFile
            ))
        }

        let report = CompareReport(
            builtInGroupCount: builtInRes.groupCount,
            aiGroupCount: aiRes.groupCount,
            items: rows
        )
        let jsonData = try JSONEncoder().encode(report)
        try jsonData.write(to: outURL.appendingPathComponent("results.json"))
        print("=== COMPARE 1-10 DONE: builtInGroups=\(builtInRes.groupCount) aiGroups=\(aiRes.groupCount) ===")
        XCTAssertEqual(rows.count, 10)
    }

    func testCompare1124First20() async throws {
        guard ProcessInfo.processInfo.environment["HM_1124_COMPARE"] == "1",
              let keyFile = ProcessInfo.processInfo.environment["HM_GEMINI_KEY_FILE"],
              let outDir = ProcessInfo.processInfo.environment["HM_COMPARE_OUT_DIR"],
              let rawKey = try? String(contentsOfFile: keyFile, encoding: .utf8) else {
            throw XCTSkip("跳过 1124 前 20 个视频对比测试")
        }
        let apiKey = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { throw XCTSkip("Gemini API Key 为空") }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let resDir = repoRoot.appendingPathComponent("HighlightMoment/Resources")
        let clipsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/HighlightClips/DJI_20261124191809_0207_D")

        let allFiles = (try? FileManager.default.contentsOfDirectory(atPath: clipsDir.path)) ?? []
        let mp4s = allFiles.filter { $0.hasSuffix(".mp4") }.sorted { a, b in
            func num(_ s: String) -> (Int, Int) {
                let parts = s.split(separator: "_")
                let n1 = parts.count > 1 ? (Int(parts[1]) ?? 999999) : 999999
                let n2 = parts.count > 2 ? (Int(parts[2].replacingOccurrences(of: "s.mp4", with: "")) ?? 999999) : 999999
                return (n1, n2)
            }
            return num(a) < num(b)
        }
        let clipNames = Array(mp4s.prefix(20))
        let inputs = clipNames.map {
            ClipGroupingInput(clipId: $0, videoURL: clipsDir.appendingPathComponent($0), goalTimestampInClip: 4.0)
        }

        let builtInService = try ShooterGroupingService(
            detectorModelURL: resDir.appendingPathComponent("best.mlpackage"),
            poseModelURL: resDir.appendingPathComponent("yolo11n-pose.mlpackage"),
            reidModelURL: resDir.appendingPathComponent("osnet_x1_0_msmt17.mlpackage"),
            config: ShooterGroupingConfig(similarityThreshold: 0.78, frameStride: 2, overlapReviewThreshold: 0.15, geminiConfig: nil)
        )
        let builtInRes = await builtInService.groupClips(inputs)

        let aiService = try ShooterGroupingService(
            detectorModelURL: resDir.appendingPathComponent("best.mlpackage"),
            poseModelURL: resDir.appendingPathComponent("yolo11n-pose.mlpackage"),
            reidModelURL: resDir.appendingPathComponent("osnet_x1_0_msmt17.mlpackage"),
            config: ShooterGroupingConfig(
                similarityThreshold: 0.78,
                frameStride: 2,
                overlapReviewThreshold: 0.15,
                geminiConfig: GeminiShooterConfig(apiKey: apiKey, model: "gemini-flash-latest")
            )
        )
        let aiRes = await aiService.groupClips(inputs)

        let outURL = URL(fileURLWithPath: outDir)
        try FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        struct CompareItem: Codable {
            let clipId: String
            let builtInGroup: String?
            let builtInNeedsReview: Bool
            let builtInShot: Double?
            let builtInOverlap: Double
            let builtInAvatar: String?
            let aiGroup: String?
            let aiNeedsReview: Bool
            let aiShot: Double?
            let aiOverlap: Double
            let aiAvatar: String?
        }
        struct CompareReport: Codable {
            let builtInGroupCount: Int
            let aiGroupCount: Int
            let items: [CompareItem]
        }

        let builtInMap = Dictionary(uniqueKeysWithValues: builtInRes.items.map { ($0.clipId, $0) })
        let aiMap = Dictionary(uniqueKeysWithValues: aiRes.items.map { ($0.clipId, $0) })

        var rows: [CompareItem] = []
        for name in clipNames {
            let b = builtInMap[name]
            let a = aiMap[name]
            let stem = name.replacingOccurrences(of: ".mp4", with: "")
            var bFile: String?
            if let data = b?.avatarJPEGData {
                let fn = "builtin_\(stem).jpg"
                try data.write(to: outURL.appendingPathComponent(fn))
                bFile = fn
            }
            var aFile: String?
            if let data = a?.avatarJPEGData {
                let fn = "ai_\(stem).jpg"
                try data.write(to: outURL.appendingPathComponent(fn))
                aFile = fn
            }
            rows.append(CompareItem(
                clipId: name,
                builtInGroup: b?.groupId,
                builtInNeedsReview: b?.needsReview ?? true,
                builtInShot: b?.shotTimestamp,
                builtInOverlap: b?.bestOverlap ?? 1.0,
                builtInAvatar: bFile,
                aiGroup: a?.groupId,
                aiNeedsReview: a?.needsReview ?? true,
                aiShot: a?.shotTimestamp,
                aiOverlap: a?.bestOverlap ?? 1.0,
                aiAvatar: aFile
            ))
        }

        let report = CompareReport(builtInGroupCount: builtInRes.groupCount, aiGroupCount: aiRes.groupCount, items: rows)
        let jsonData = try JSONEncoder().encode(report)
        try jsonData.write(to: outURL.appendingPathComponent("results.json"))
        print("=== COMPARE 1124 (20) DONE: builtInGroups=\(builtInRes.groupCount) aiGroups=\(aiRes.groupCount) ===")
        XCTAssertEqual(rows.count, clipNames.count)
    }

    func testWeightedCombineAndTeamUniformClustering() {
        let combined = ShooterClusterer.weightedCombine([
            ([1, 0, 0], 0.55),
            ([0, 1, 0], 0.25),
            ([0, 0, 1], 0.20)
        ])
        XCTAssertNotNil(combined)
        if let v = combined {
            let norm = sqrt(v.map { $0 * $0 }.reduce(0, +))
            XCTAssertEqual(norm, 1.0, accuracy: 1e-4)
            XCTAssertGreaterThan(v[0], v[1])
            XCTAssertGreaterThan(v[1], v[2])
        }

        // 白队 2 球 vs 蓝队 2 球，即使向量接近，按队服亮暗分桶也不应跨队合并
        let whiteA = BodyProfile(
            relativeHeight: 1.0,
            aspectRatio: 0.35,
            skeletonBuildRatio: 0.5,
            jerseyColor: JerseyColorSample(r: 0.90, g: 0.90, b: 0.90),
            sampleCount: 3
        )
        let blueA = BodyProfile(
            relativeHeight: 1.0,
            aspectRatio: 0.35,
            skeletonBuildRatio: 0.5,
            jerseyColor: JerseyColorSample(r: 0.12, g: 0.22, b: 0.65),
            sampleCount: 3
        )
        let items: [ClusterInput] = [
            ClusterInput(clipId: "w1", vector: [0.95, 0.31], bodyProfile: whiteA),
            ClusterInput(clipId: "w2", vector: [0.93, 0.36], bodyProfile: whiteA),
            ClusterInput(clipId: "b1", vector: [0.95, 0.31], bodyProfile: blueA),
            ClusterInput(clipId: "b2", vector: [0.92, 0.39], bodyProfile: blueA)
        ]
        let (assign, count) = ShooterClusterer.clusterTeamUniform(items: items)
        XCTAssertEqual(count, 2)
        XCTAssertEqual(assign["w1"], assign["w2"])
        XCTAssertEqual(assign["b1"], assign["b2"])
        XCTAssertNotEqual(assign["w1"], assign["b1"])
    }

    func testEnhancedReIDFusionMathAndByteTrackContinuity() {
        // 1. 验证块级加权拼接保持单位向量且满足余弦加权性质
        let fusedA = EnhancedReIDExtractor.fuse(osnet: [1, 0], visionFP: [1, 0, 0], osnetWeight: 0.60)
        let fusedB = EnhancedReIDExtractor.fuse(osnet: [1, 0], visionFP: [0, 1, 0], osnetWeight: 0.60)
        XCTAssertNotNil(fusedA)
        XCTAssertNotNil(fusedB)
        if let a = fusedA, let b = fusedB {
            XCTAssertEqual(a.count, 5)
            let sim = ShooterClusterer.cosineSimilarity(a, b)
            // osnet 完全相同(1.0 * 0.60) + vision 正交(0.0 * 0.40) => 0.60
            XCTAssertEqual(sim, 0.60, accuracy: 1e-4)
        }

        // 2. 验证 ByteTrack 在低置信度遮挡帧保持同一 trackId，且断链可通过 ReID 重连
        let engine = ByteTrackEngine(highConfThreshold: 0.42, lowConfThreshold: 0.18, maxLostDuration: 14.0, reidReattachThreshold: 0.78)
        let m1 = engine.update(detections: [
            ByteTrackDetection(box: CGRect(x: 0.20, y: 0.30, width: 0.08, height: 0.25), confidence: 0.85)
        ], timestamp: 0.0)
        XCTAssertEqual(m1.count, 1)
        let tid = m1[0].trackId
        engine.activeTracks.first(where: { $0.id == tid })?.embeddings.append([1, 0, 0])

        // 遮挡帧置信度跌到 0.25（低于 highConf 但高于 lowConf），ByteTrack 阶段 2 应保持原 ID
        let m2 = engine.update(detections: [
            ByteTrackDetection(box: CGRect(x: 0.21, y: 0.30, width: 0.08, height: 0.25), confidence: 0.25)
        ], timestamp: 0.1)
        XCTAssertEqual(m2.first?.trackId, tid, "低置信度遮挡帧应保持同一轨迹 ID")

        // 消失 3 秒后出现在新位置，但 ReID 相同，阶段 3b 应重连回原 ID
        _ = engine.update(detections: [], timestamp: 0.6)
        let m3 = engine.update(
            detections: [ByteTrackDetection(box: CGRect(x: 0.60, y: 0.32, width: 0.08, height: 0.25), confidence: 0.80)],
            timestamp: 3.6,
            reidProvider: { _ in [0.99, 0.14, 0] }
        )
        XCTAssertEqual(m3.first?.trackId, tid, "短暂消失后应通过融合 ReID 重连回同一轨迹 ID")

        // 3. 跨轨迹归并：同时在场的轨迹绝不合并，非重叠且高相似轨迹应合并
        let t1 = FullGameTrack(id: 1, box: .zero, time: 0.0)
        t1.lastSeenTime = 20.0
        t1.embeddings = [[1, 0, 0]]
        let t2 = FullGameTrack(id: 2, box: .zero, time: 5.0)
        t2.lastSeenTime = 25.0 // 与 t1 重叠 15 秒 -> 必为两人
        t2.embeddings = [[1, 0, 0]]
        let t3 = FullGameTrack(id: 3, box: .zero, time: 40.0)
        t3.lastSeenTime = 60.0 // 与 t1 无重叠且高相似 -> 应合并
        t3.embeddings = [[0.98, 0.20, 0]]

        let merged = ByteTrackEngine.mergeBrokenTracks(goalTrackIds: [1, 2, 3], tracksById: [1: t1, 2: t2, 3: t3])
        XCTAssertNotEqual(merged[1], merged[2], "同时在场的两条轨迹绝不应合并")
        XCTAssertEqual(merged[1], merged[3], "时间不重叠且 ReID 高度相似的断链轨迹应合并")
    }

    func testByteTrackJerseyLuminancePreventsCrossTeamSwap() {
        let engine = ByteTrackEngine(highConfThreshold: 0.4, lowConfThreshold: 0.2, maxLostDuration: 10.0)
        // 白队防守人初始化（高明度 0.80）
        let m1 = engine.update(
            detections: [
                ByteTrackDetection(
                    box: CGRect(x: 0.20, y: 0.30, width: 0.08, height: 0.24),
                    confidence: 0.85,
                    jerseyLuminance: 0.80
                )
            ],
            timestamp: 0.0
        )
        let whiteId = try! XCTUnwrap(m1.first?.trackId)
        engine.allTracksById[whiteId]?.jerseyColors = [JerseyColorSample(r: 0.82, g: 0.82, b: 0.80)]

        // 下一帧：白队短暂被挡漏检，贴身位置只出现蓝队进攻人（低明度 0.20，与白队框有部分重叠但 < 0.72）
        let m2 = engine.update(
            detections: [
                ByteTrackDetection(
                    box: CGRect(x: 0.23, y: 0.30, width: 0.08, height: 0.24),
                    confidence: 0.85,
                    jerseyLuminance: 0.20
                )
            ],
            timestamp: 0.1
        )
        let blueId = try! XCTUnwrap(m2.first?.trackId)
        XCTAssertNotEqual(blueId, whiteId, "阵营球衣明暗差距明显时，贴身重叠不应把白队轨迹串号给蓝队球员")
    }

    // MARK: - 方案 A：观测引导动量 + 混战仲裁

    func testObservationMomentumReestimatesVelocityAfterOcclusion() {
        let track = FullGameTrack(
            id: 1,
            box: CGRect(x: 0.20, y: 0.30, width: 0.05, height: 0.20),
            time: 0.0
        )
        track.update(with: CGRect(x: 0.21, y: 0.30, width: 0.05, height: 0.20), at: 0.1)
        // 被遮挡 0.8s 后向右重新出现：应按真实位移定速，而不是把旧速度外推或归零
        track.update(with: CGRect(x: 0.28, y: 0.31, width: 0.05, height: 0.20), at: 1.0)
        XCTAssertGreaterThan(track.vx, 0.02, "遮挡后重新观测应按真实位移给出向右速度")
        XCTAssertGreaterThan(track.vy, 0, "纵向位移也应反映到速度上")

        // 超过 1.2s 的断档运动已不可信：速度归零
        track.update(with: CGRect(x: 0.40, y: 0.31, width: 0.05, height: 0.20), at: 3.5)
        XCTAssertEqual(track.vx, 0, accuracy: 1e-6)
        XCTAssertEqual(track.vy, 0, accuracy: 1e-6)
    }

    func testConflictDetectorGroupsOnlyOverlappingDetections() {
        let a = CGRect(x: 0.20, y: 0.20, width: 0.10, height: 0.30)
        let b = CGRect(x: 0.22, y: 0.20, width: 0.10, height: 0.30)
        let c = CGRect(x: 0.70, y: 0.20, width: 0.10, height: 0.30)
        let dets = [
            ByteTrackDetection(box: a, confidence: 0.9),
            ByteTrackDetection(box: b, confidence: 0.9),
            ByteTrackDetection(box: c, confidence: 0.9)
        ]
        let tracks: [Int: FullGameTrack] = [
            1: FullGameTrack(id: 1, box: a, time: 0),
            2: FullGameTrack(id: 2, box: b, time: 0),
            3: FullGameTrack(id: 3, box: c, time: 0)
        ]
        let conflicts = OcclusionConflictDetector.detect(detections: dets, timestamp: 0.1, tracks: tracks)
        XCTAssertEqual(conflicts.count, 1, "只有重叠的两人应组成一个混战组")
        XCTAssertEqual(Set(conflicts.first?.detectionIndices ?? []), [0, 1])
        XCTAssertEqual(Set(conflicts.first?.trackIds ?? []), [1, 2])
    }

    func testConflictDetectorRelaxesThresholdInsideGoalWindow() {
        let a = CGRect(x: 0.20, y: 0.20, width: 0.10, height: 0.30)
        let b = CGRect(x: 0.268, y: 0.20, width: 0.10, height: 0.30)
        let iou = Double(SimpleIoUTracker.iou(a, b))
        XCTAssertGreaterThan(iou, 0.15)
        XCTAssertLessThan(iou, 0.25)
        let dets = [
            ByteTrackDetection(box: a, confidence: 0.9),
            ByteTrackDetection(box: b, confidence: 0.9)
        ]
        let tracks: [Int: FullGameTrack] = [
            1: FullGameTrack(id: 1, box: a, time: 0),
            2: FullGameTrack(id: 2, box: b, time: 0)
        ]
        XCTAssertTrue(OcclusionConflictDetector.detect(detections: dets, timestamp: 0.1, tracks: tracks).isEmpty,
                      "常规帧 0.15~0.25 的重叠不足以触发混战")
        XCTAssertFalse(OcclusionConflictDetector.detect(
            detections: dets, timestamp: 0.1, tracks: tracks, isGoalWindow: true
        ).isEmpty, "进球窗口内应放宽到 0.15 触发混战仲裁")
    }

    func testOptimalAssignmentChoosesGloballyBestPairs() {
        // 贪心会先拿 (0,0)=0.90 导致总分 1.00；全局最优应为 (0,1)+(1,0)=1.69
        let scores: [[Double]] = [[0.90, 0.85], [0.84, 0.10]]
        let pairs = VisionMaskArbiter.optimalAssignment(scores, trackCount: 2, detCount: 2)
        XCTAssertEqual(pairs.count, 2)
        XCTAssertEqual(Set(pairs.map { "\($0.0)-\($0.1)" }), ["0-1", "1-0"])
    }

    func testHintPairsForceIdentityThroughCrowd() {
        let engine = ByteTrackEngine(highConfThreshold: 0.42, lowConfThreshold: 0.18)
        let a = CGRect(x: 0.20, y: 0.30, width: 0.05, height: 0.20)
        let b = CGRect(x: 0.27, y: 0.30, width: 0.05, height: 0.20)
        let first = engine.update(detections: [
            ByteTrackDetection(box: a, confidence: 0.9),
            ByteTrackDetection(box: b, confidence: 0.9)
        ], timestamp: 0.0)
        XCTAssertEqual(first.count, 2)
        let idAtA = try! XCTUnwrap(first.first(where: { $0.detIndex == 0 })?.trackId)
        let idAtB = try! XCTUnwrap(first.first(where: { $0.detIndex == 1 })?.trackId)

        // 两人在篮下交换位置：仲裁器给出的匹配对必须优先于运动代价
        let swappedA = CGRect(x: 0.265, y: 0.30, width: 0.05, height: 0.20)
        let swappedB = CGRect(x: 0.205, y: 0.30, width: 0.05, height: 0.20)
        let second = engine.update(
            detections: [
                ByteTrackDetection(box: swappedA, confidence: 0.9),
                ByteTrackDetection(box: swappedB, confidence: 0.9)
            ],
            timestamp: 0.1,
            hintPairs: [(trackId: idAtA, detIndex: 1), (trackId: idAtB, detIndex: 0)]
        )
        XCTAssertEqual(second.count, 2)
        XCTAssertEqual(engine.allTracksById[idAtA]?.box, swappedB, "仲裁结果应把 A 的 ID 绑到交换后的位置")
        XCTAssertEqual(engine.allTracksById[idAtB]?.box, swappedA, "仲裁结果应把 B 的 ID 绑到交换后的位置")
    }

    func testCleanFrameAppearanceWeightDrivesMatching() {
        let engine = ByteTrackEngine(highConfThreshold: 0.42, lowConfThreshold: 0.18)
        let a = CGRect(x: 0.20, y: 0.30, width: 0.05, height: 0.20)
        let b = CGRect(x: 0.27, y: 0.30, width: 0.05, height: 0.20)
        let first = engine.update(detections: [
            ByteTrackDetection(box: a, confidence: 0.9),
            ByteTrackDetection(box: b, confidence: 0.9)
        ], timestamp: 0.0)
        let idAtA = try! XCTUnwrap(first.first(where: { $0.detIndex == 0 })?.trackId)
        let idAtB = try! XCTUnwrap(first.first(where: { $0.detIndex == 1 })?.trackId)
        engine.allTracksById[idAtA]?.embeddings = [[1, 0, 0]]
        engine.allTracksById[idAtB]?.embeddings = [[0, 1, 0]]

        // 两人的框挨得很近但都不重叠（干净帧）：位置更贴 A，但外观属于 B，应靠外观拉回 B
        let nearA = CGRect(x: 0.205, y: 0.30, width: 0.05, height: 0.20)
        let nearB = CGRect(x: 0.29, y: 0.30, width: 0.05, height: 0.20)
        _ = engine.update(detections: [
            ByteTrackDetection(box: nearA, confidence: 0.9, appearance: [0, 1, 0]),
            ByteTrackDetection(box: nearB, confidence: 0.9, appearance: [1, 0, 0])
        ], timestamp: 0.1)
        XCTAssertEqual(engine.allTracksById[idAtB]?.box, nearA, "干净帧外观相似度应把 B 拉回它自己的检测框")
        XCTAssertEqual(engine.allTracksById[idAtA]?.box, nearB, "A 应被外观拉回另一侧检测框")
    }
}
