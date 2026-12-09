import Testing
@testable import HighlightMoment

struct ClipLoadingPolicyTests {
    @Test("缩略图只预取前 24 个")
    func thumbnailLimit() {
        #expect(ClipLoadingPolicy.prefetchThumbnailCount(for: 1000) == 24)
    }

    @Test("不足 24 个时按实际数量")
    func thumbnailLimitSmallList() {
        #expect(ClipLoadingPolicy.prefetchThumbnailCount(for: 7) == 7)
    }

    @Test("0 个时段返回 0")
    func thumbnailLimitZero() {
        #expect(ClipLoadingPolicy.prefetchThumbnailCount(for: 0) == 0)
    }

    @Test("负数按 0 处理")
    func thumbnailLimitNegative() {
        #expect(ClipLoadingPolicy.prefetchThumbnailCount(for: -5) == 0)
    }

    @Test("正好 24 个时返回 24")
    func thumbnailLimitExact() {
        #expect(ClipLoadingPolicy.prefetchThumbnailCount(for: 24) == 24)
    }
}
