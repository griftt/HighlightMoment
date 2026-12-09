import XCTest
import CoreGraphics
@testable import VideoAnalysisSDK

final class AnalysisEventPayloadTests: XCTestCase {

    private func sampleEvidence(
        stage2Outcome: GoalStage2Outcome = .ballLost,
        belowZoneFrames: Int? = 1
    ) -> GoalEvidence {
        GoalEvidence(
            stage1Passed: true,
            entryOffset: 0.2,
            stage2Outcome: stage2Outcome,
            belowZoneFrames: belowZoneFrames,
            dropDistance: 0.03,
            horizontalDrift: 0.01
        )
    }

    func testEventCarriesVerdict() {
        let event = AnalysisEvent.eventDetected(
            timestamp: 12.0,
            metadata: nil,
            verdict: .ambiguous,
            evidence: sampleEvidence()
        )
        guard case .eventDetected(let timestamp, _, let verdict, let evidence) = event else {
            return XCTFail("wrong event")
        }
        XCTAssertEqual(timestamp, 12.0)
        XCTAssertEqual(verdict, .ambiguous)
        XCTAssertEqual(evidence?.stage2Outcome, .ballLost)
    }

    // MARK: - enrichedMetadata

    func testEnrichedMetadataAddsVerdictEvidenceAndOverridesIndex() throws {
        let evidence = sampleEvidence(stage2Outcome: .insufficientFrames, belowZoneFrames: 2)
        let metadata = VideoAnalysisService.enrichedMetadata(
            base: ["index": 7, "k": "v"],
            verdict: .ambiguous,
            evidence: evidence,
            index: 1
        )

        XCTAssertEqual(metadata["index"] as? Int, 1)
        XCTAssertEqual(metadata["k"] as? String, "v")
        XCTAssertEqual(metadata["verdict"] as? String, "ambiguous")

        let json = try XCTUnwrap(metadata["evidence"] as? String)
        let decoded = try JSONDecoder().decode(GoalEvidence.self, from: Data(json.utf8))
        XCTAssertEqual(decoded, evidence)
    }

    func testEnrichedMetadataOmitsEvidenceWhenNil() {
        let metadata = VideoAnalysisService.enrichedMetadata(
            base: [:],
            verdict: .made,
            evidence: nil,
            index: 3
        )

        XCTAssertEqual(metadata["index"] as? Int, 3)
        XCTAssertEqual(metadata["verdict"] as? String, "made")
        XCTAssertNil(metadata["evidence"])
    }

    // MARK: - enrichedClipResult

    func testEnrichedClipResultCopiesFieldsAndFallsBackToVideoURL() {
        let clipURL = URL(fileURLWithPath: "/tmp/clip.mp4")
        let videoURL = URL(fileURLWithPath: "/tmp/video.mp4")
        let rimBox = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
        let evidence = sampleEvidence()

        let source = ClipResult(
            url: clipURL,
            index: 5,
            timestamp: 12.0,
            duration: 6.0,
            fileSize: 2048,
            sourceVideoURL: nil,
            leadTime: 3.0,
            trailTime: 1.5,
            rimBox: nil,
            rotate180: true
        )

        let enriched = VideoAnalysisService.enrichedClipResult(
            from: source,
            videoURL: videoURL,
            rimBox: rimBox,
            verdict: .ambiguous,
            evidence: evidence
        )

        XCTAssertEqual(enriched.url, clipURL)
        XCTAssertEqual(enriched.index, 5)
        XCTAssertEqual(enriched.timestamp, 12.0)
        XCTAssertEqual(enriched.duration, 6.0)
        XCTAssertEqual(enriched.fileSize, 2048)
        XCTAssertEqual(enriched.sourceVideoURL, videoURL)
        XCTAssertEqual(enriched.leadTime, 3.0)
        XCTAssertEqual(enriched.trailTime, 1.5)
        XCTAssertEqual(enriched.rimBox, rimBox)
        XCTAssertEqual(enriched.rotate180, true)
        XCTAssertEqual(enriched.verdict, .ambiguous)
        XCTAssertEqual(enriched.evidence, evidence)
    }

    func testEnrichedClipResultKeepsExistingSourceURLAndNilEvidence() {
        let clipURL = URL(fileURLWithPath: "/tmp/clip.mp4")
        let sourceURL = URL(fileURLWithPath: "/tmp/original-source.mp4")
        let videoURL = URL(fileURLWithPath: "/tmp/video.mp4")

        let source = ClipResult(
            url: clipURL,
            index: 9,
            timestamp: 20.0,
            duration: 5.0,
            fileSize: 4096,
            sourceVideoURL: sourceURL,
            leadTime: 4.0,
            trailTime: 2.0,
            rimBox: CGRect(x: 0.5, y: 0.5, width: 0.1, height: 0.1),
            rotate180: false
        )

        let enriched = VideoAnalysisService.enrichedClipResult(
            from: source,
            videoURL: videoURL,
            rimBox: nil,
            verdict: .made,
            evidence: nil
        )

        XCTAssertEqual(enriched.sourceVideoURL, sourceURL)
        XCTAssertNil(enriched.rimBox)
        XCTAssertEqual(enriched.verdict, .made)
        XCTAssertNil(enriched.evidence)
    }
}
