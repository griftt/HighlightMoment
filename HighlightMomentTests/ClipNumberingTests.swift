import Testing
import Foundation
import VideoAnalysisSDK
@testable import HighlightMoment

struct ClipNumberingTests {
    private static let evidence = GoalEvidence(
        stage1Passed: true,
        entryOffset: 0.2,
        stage2Outcome: .ballLost,
        belowZoneFrames: 1,
        dropDistance: 0.03,
        horizontalDrift: 0.01
    )

    private func clip(_ name: String, source: String, goal: TimeInterval) -> HighlightClip {
        HighlightClip(
            title: name,
            videoURL: URL(fileURLWithPath: "/tmp/\(name).mp4"),
            thumbnail: nil,
            duration: 1,
            timestamp: Date(timeIntervalSince1970: 0),
            goalsCount: 1,
            sessionName: "S",
            sourceVideoURL: URL(fileURLWithPath: source),
            goalTimestamp: goal
        )
    }

    private func clip(
        id: UUID = UUID(),
        name: String = "a",
        clipNumber: Int? = 3,
        verdict: GoalVerdict = .ambiguous,
        selectionStatus: ClipSelectionStatus = .keep,
        selectionStatusBeforeExclusion: ClipSelectionStatus? = .pending,
        evidence: GoalEvidence? = ClipNumberingTests.evidence,
        playerAssignmentSource: PlayerAssignmentSource = .manual
    ) -> HighlightClip {
        HighlightClip(
            id: id,
            title: name,
            videoURL: URL(fileURLWithPath: "/tmp/\(name).mp4"),
            thumbnail: nil,
            duration: 1,
            timestamp: Date(timeIntervalSince1970: 0),
            goalsCount: 1,
            sessionName: "S",
            sourceVideoURL: URL(fileURLWithPath: "/tmp/v1.mp4"),
            goalTimestamp: 10,
            clipNumber: clipNumber,
            verdict: verdict,
            selectionStatus: selectionStatus,
            selectionStatusBeforeExclusion: selectionStatusBeforeExclusion,
            evidence: evidence,
            playerAssignmentSource: playerAssignmentSource
        )
    }

    @Test("按源视频顺序与进球时间编号")
    func ordersBySourceThenGoal() {
        let a = clip("a", source: "/tmp/v1.mp4", goal: 30)
        let b = clip("b", source: "/tmp/v1.mp4", goal: 10)
        let c = clip("c", source: "/tmp/v2.mp4", goal: 5)
        let numbers = ClipNumbering.numbers(
            for: [c, a, b],
            sourceVideoOrder: ["/tmp/v1.mp4", "/tmp/v2.mp4"]
        )
        #expect(numbers[b.id] == 1)
        #expect(numbers[a.id] == 2)
        #expect(numbers[c.id] == 3)
    }

    @Test("withSelectionStatus 保留其余新字段")
    func withSelectionStatusPreservesOtherFields() {
        let original = clip()
        let updated = original.withSelectionStatus(.excluded, before: .keep)
        #expect(updated.selectionStatus == .excluded)
        #expect(updated.selectionStatusBeforeExclusion == .keep)
        #expect(updated.clipNumber == original.clipNumber)
        #expect(updated.verdict == original.verdict)
        #expect(updated.evidence == original.evidence)
        #expect(updated.playerAssignmentSource == original.playerAssignmentSource)
    }

    @Test("withClipNumber 与 withSessionName 保留其余新字段")
    func withClipNumberAndSessionNamePreserveNewFields() {
        let original = clip()

        let renumbered = original.withClipNumber(7)
        #expect(renumbered.clipNumber == 7)
        #expect(renumbered.verdict == original.verdict)
        #expect(renumbered.selectionStatus == original.selectionStatus)
        #expect(renumbered.selectionStatusBeforeExclusion == original.selectionStatusBeforeExclusion)
        #expect(renumbered.evidence == original.evidence)
        #expect(renumbered.playerAssignmentSource == original.playerAssignmentSource)

        let renamed = original.withSessionName("另一个场次")
        #expect(renamed.sessionName == "另一个场次")
        #expect(renamed.clipNumber == original.clipNumber)
        #expect(renamed.verdict == original.verdict)
        #expect(renamed.selectionStatus == original.selectionStatus)
        #expect(renamed.selectionStatusBeforeExclusion == original.selectionStatusBeforeExclusion)
        #expect(renamed.evidence == original.evidence)
        #expect(renamed.playerAssignmentSource == original.playerAssignmentSource)
    }

    @Test("相等性包含片段 id，并对六个新字段逐一敏感")
    func equalityIsSensitiveToEachNewField() {
        let base = clip()
        // 仅 id 不同、其余字段一致时不再视为相等（避免扫描重载后 LazyVGrid 身份漂移）
        #expect(base != clip())
        #expect(base == clip(id: base.id))

        let variants = [
            clip(id: base.id, clipNumber: 4),
            clip(id: base.id, verdict: .made),
            clip(id: base.id, selectionStatus: .pending),
            clip(id: base.id, selectionStatusBeforeExclusion: .excluded),
            clip(id: base.id, evidence: nil),
            clip(id: base.id, playerAssignmentSource: .auto)
        ]
        for variant in variants {
            #expect(base != variant)
        }
    }

    @Test("仅缩略图/时长变化时内容等价比较仍为同一片段")
    func mediaOnlyChangeKeepsContentEquivalent() {
        let base = clip()
        let durationChanged = base.withDuration(9)
        #expect(base != durationChanged)
        #expect(base.isSameContentIgnoringThumbnailAndDuration(as: durationChanged))
        #expect(!base.isSameContentIgnoringThumbnailAndDuration(as: clip()))
    }
}
