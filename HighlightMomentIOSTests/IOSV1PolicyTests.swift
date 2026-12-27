import CoreGraphics
import Foundation
import Testing
import VideoAnalysisSDK
@testable import HighlightMomentIOS

struct IOSV1PolicyTests {
    @Test("iOS V1 强制关闭第三方云端模型（BYOK）")
    func disablesCloudModelsOnIOS() {
        #expect(IOSV1Policy.disablesCloudModels == true)
        #expect(IOSV1Policy.resolvedUseAIDecision(true) == false)
        #expect(IOSV1Policy.resolvedUseAIDecision(false) == false)

        let gemini = GeminiShooterConfig(
            provider: .gemini,
            apiKey: "test-gemini-key",
            model: "gemini-flash-latest"
        )
        let openAI = GeminiShooterConfig(
            provider: .openAICompatible,
            apiKey: "test-openai-key",
            model: "gpt-4o-mini"
        )
        #expect(IOSV1Policy.resolvedGeminiShooterConfig(gemini) == nil)
        #expect(IOSV1Policy.resolvedGeminiShooterConfig(openAI) == nil)
    }

    @Test("iOS V1 强制禁用手动标筐")
    func disablesManualRimBoxOnIOS() {
        #expect(IOSV1Policy.disablesManualRimBox == true)
        let manualBox = CGRect(x: 0.42, y: 0.21, width: 0.12, height: 0.09)
        #expect(IOSV1Policy.resolvedManualRimBox(manualBox) == nil)
        #expect(IOSV1Policy.resolvedManualRimBox(nil) == nil)
    }

    @Test("iOS V1 强制原比例导出（禁用 9:16 竖屏重编）")
    func enforcesOriginalAspectExportOnIOS() {
        #expect(IOSV1Policy.enforcesOriginalAspectExport == true)
        #expect(IOSV1Policy.resolvedMergeAspectMode(.vertical9x16) == .original)
        #expect(IOSV1Policy.resolvedMergeAspectMode(.original) == .original)
    }

    @Test("iOS V1 端侧球员分组强制串行低内存加载并在分组前清理模型缓存")
    func enforcesLowMemorySerialGroupingAndClearsCache() {
        #expect(IOSV1Policy.usesLowMemorySerialLoading == true)

        let requestedCloud = GeminiShooterConfig(
            provider: .gemini,
            apiKey: "should-be-stripped"
        )
        let config = IOSV1Policy.makeShooterGroupingConfig(
            similarityThreshold: 0.78,
            frameStride: 2,
            overlapReviewThreshold: 0.15,
            requestedGeminiConfig: requestedCloud,
            localStrategy: .maskDebackground,
            requestedLowMemorySerialLoading: false
        )

        #expect(config.geminiConfig == nil)
        #expect(config.lowMemorySerialLoading == true)
        #expect(config.localStrategy == .maskDebackground)

        var clearCacheCalledCount = 0
        IOSV1Policy.prepareMemoryForShooterGrouping {
            clearCacheCalledCount += 1
        }
        #expect(clearCacheCalledCount == 1)
    }
}
