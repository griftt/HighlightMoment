import CoreGraphics
import Foundation
import Testing
import VideoAnalysisSDK
@testable import HighlightMomentIOS

struct IOSPlayerGroupingRimAnchorTests {
    private func makeClip(
        rimBox: CGRect? = nil,
        leadTime: TimeInterval = 4.0,
        goalTimestamp: TimeInterval = 42.5,
        rotate180: Bool = false,
        sourceVideoRelativePath: String? = nil
    ) -> IOSClipItem {
        IOSClipItem(
            sessionName: "Game_RimAnchor",
            relativeVideoPath: "Clips/Game_RimAnchor/goal_1.mp4",
            clipNumber: 1,
            duration: 6.0,
            timestamp: goalTimestamp,
            goalTimestamp: goalTimestamp,
            leadTime: leadTime,
            trailTime: 2.0,
            rotate180: rotate180,
            rimBox: rimBox,
            sourceVideoRelativePath: sourceVideoRelativePath
        )
    }

    @Test("clip 带 rimBox 时透传精确的归一化中心 CGPoint(midX, midY) 作为 rimAnchor")
    func clipWithRimBoxForwardsExactCenterAsRimAnchor() {
        let rimBox = CGRect(x: 0.41, y: 0.22, width: 0.14, height: 0.09)
        let clip = makeClip(rimBox: rimBox)

        let input = IOSPlayerGroupingService.makeGroupingInput(for: clip)

        #expect(input.rimAnchor == CGPoint(x: rimBox.midX, y: rimBox.midY))
        #expect(input.rimAnchor?.x == 0.48)
        #expect(input.rimAnchor?.y == 0.265)
    }

    @Test("clip 无 rimBox（或 rimBox 无效）时安全回退为 nil rimAnchor")
    func clipWithoutValidRimBoxPassesNilRimAnchor() {
        let clipWithoutRimBox = makeClip(rimBox: nil)
        #expect(IOSPlayerGroupingService.makeGroupingInput(for: clipWithoutRimBox).rimAnchor == nil)

        let zeroSizedClip = makeClip(rimBox: CGRect(x: 0.4, y: 0.2, width: 0, height: 0.09))
        #expect(IOSPlayerGroupingService.makeGroupingInput(for: zeroSizedClip).rimAnchor == nil)

        let nanClip = makeClip(rimBox: CGRect(x: .nan, y: 0.2, width: 0.14, height: 0.09))
        #expect(IOSPlayerGroupingService.makeGroupingInput(for: nanClip).rimAnchor == nil)
    }

    @Test("goalTimestampInClip/sourceGoalTimestamp/sourceVideoURL/rotate180 正确透传且 V1 策略保持低内存端侧约束")
    func forwardsTimestampsSourceVideoAndRotationWhileV1PolicyStaysLocal() {
        let sourceRelativePath = "Imports/source_game_\(UUID().uuidString).mp4"
        let clip = makeClip(
            rimBox: CGRect(x: 0.42, y: 0.24, width: 0.12, height: 0.08),
            leadTime: 3.75,
            goalTimestamp: 61.25,
            rotate180: true,
            sourceVideoRelativePath: sourceRelativePath
        )
        let expectedSourceURL = IOSAppPaths.resolve(relativePath: sourceRelativePath)

        let input = IOSPlayerGroupingService.makeGroupingInput(for: clip)

        #expect(input.clipId == clip.id.uuidString)
        #expect(input.videoURL == clip.videoURL)
        #expect(input.goalTimestampInClip == 3.75)
        #expect(input.goalTimestampInClip == clip.leadTime)
        #expect(input.sourceGoalTimestamp == 61.25)
        #expect(input.sourceGoalTimestamp == clip.goalTimestamp)
        #expect(input.sourceVideoURL == expectedSourceURL)
        #expect(input.sourceVideoURL == clip.sourceVideoURL)
        #expect(input.rotate180 == true)
        #expect(input.rotate180 == clip.rotate180)

        // 即使请求云端配置或全场追踪，iOS V1 策略也必须强制关闭云端并保持 maskDebackground + 低内存串行加载
        let requestedCloud = GeminiShooterConfig(
            provider: .gemini,
            apiKey: "unit-test-key"
        )
        let config = IOSV1Policy.makeShooterGroupingConfig(
            similarityThreshold: 0.78,
            frameStride: 2,
            overlapReviewThreshold: 0.15,
            requestedGeminiConfig: requestedCloud,
            localStrategy: .fullGameTracking,
            requestedLowMemorySerialLoading: false
        )
        #expect(config.geminiConfig == nil)
        #expect(config.localStrategy == .maskDebackground)
        #expect(config.lowMemorySerialLoading == true)
    }
}
