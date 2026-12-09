import Testing
import Foundation
import VideoAnalysisSDK
@testable import HighlightMoment

struct ClipMetadataMigrationTests {
    @Test("旧元数据缺少新字段时使用默认值")
    func decodesLegacyMetadata() throws {
        let json = #"{"rotate180":false}"#.data(using: .utf8)!
        let entry = try JSONDecoder().decode(ClipMetadataEntry.self, from: json)
        #expect(entry.verdict == .made)
        #expect(entry.selectionStatus == .keep)
        #expect(entry.playerAssignmentSource == .auto)
        #expect(entry.clipNumber == nil)
        #expect(entry.sessionNameOverride == nil)
    }

    @Test("新字段可以往返编码")
    func roundTripsNewFields() throws {
        var entry = ClipMetadataEntry()
        let evidence = GoalEvidence(
            stage1Passed: true,
            entryOffset: 0.2,
            stage2Outcome: .ballLost,
            belowZoneFrames: 1,
            dropDistance: 0.03,
            horizontalDrift: 0.01
        )
        entry.clipNumber = 3
        entry.verdict = .ambiguous
        entry.selectionStatus = .excluded
        entry.selectionStatusBeforeExclusion = .pending
        entry.playerAssignmentSource = .manual
        entry.sessionNameOverride = "3月12日 · 周三晚场"
        entry.evidence = evidence
        entry.duration = 4.5
        let data = try JSONEncoder().encode(entry)
        let decoded = try JSONDecoder().decode(ClipMetadataEntry.self, from: data)
        #expect(decoded == entry)
        #expect(decoded.clipNumber == 3)
        #expect(decoded.verdict == .ambiguous)
        #expect(decoded.selectionStatus == .excluded)
        #expect(decoded.selectionStatusBeforeExclusion == .pending)
        #expect(decoded.playerAssignmentSource == .manual)
        #expect(decoded.sessionNameOverride == "3月12日 · 周三晚场")
        #expect(decoded.evidence == evidence)
        #expect(decoded.duration == 4.5)
    }

    @Test("重命名场次后优先使用元数据覆盖名")
    func sessionOverrideWinsOverFolder() {
        #expect(SessionNameResolver.resolve(sessionOverride: "3月12日 · 周三晚场", folderName: "Video_20260312") == "3月12日 · 周三晚场")
        #expect(SessionNameResolver.resolve(sessionOverride: "   ", folderName: "Video_20260312") == "Video_20260312")
        #expect(SessionNameResolver.resolve(sessionOverride: nil, folderName: "Video_20260312") == "Video_20260312")
    }
}
