import XCTest
@testable import VideoAnalysisSDK

final class GoalVerdictTests: XCTestCase {
    func testEvidenceRoundTrips() throws {
        let evidence = GoalEvidence(
            stage1Passed: true,
            entryOffset: 0.21,
            stage2Outcome: .insufficientFrames,
            belowZoneFrames: 1,
            dropDistance: 0.031,
            horizontalDrift: 0.012
        )
        let data = try JSONEncoder().encode(evidence)
        let decoded = try JSONDecoder().decode(GoalEvidence.self, from: data)
        XCTAssertEqual(decoded, evidence)
        XCTAssertEqual(decoded.stage2Outcome, .insufficientFrames)
    }

    func testClipResultDefaultsToMade() {
        let result = ClipResult(
            url: URL(fileURLWithPath: "/tmp/clip.mp4"),
            index: 1,
            timestamp: 10.0,
            duration: 6.0,
            fileSize: 1024
        )
        XCTAssertEqual(result.verdict, .made)
        XCTAssertNil(result.evidence)
    }
}
