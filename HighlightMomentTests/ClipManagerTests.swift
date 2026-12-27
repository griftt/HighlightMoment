import Testing
import Foundation
import Combine
import VideoAnalysisSDK
@testable import HighlightMoment

@MainActor
struct ClipManagerTests {

    private func makeClip(
        id: UUID = UUID(),
        title: String,
        url: URL,
        timestamp: TimeInterval = 0,
        session: String = "S",
        source: URL? = nil,
        goal: TimeInterval? = nil,
        clipNumber: Int? = nil,
        duration: TimeInterval = 1
    ) -> HighlightClip {
        HighlightClip(
            id: id,
            title: title,
            videoURL: url,
            thumbnail: nil,
            duration: duration,
            timestamp: Date(timeIntervalSince1970: timestamp),
            goalsCount: 1,
            sessionName: session,
            sourceVideoURL: source,
            goalTimestamp: goal,
            clipNumber: clipNumber
        )
    }

    @Test("扫描加载优先复用内存 id，其次缓存 id，最后才生成新 id")
    func resolvedClipIDsPrefersInMemoryThenCache() {
        let memoryURL = URL(fileURLWithPath: "/tmp/memory.mp4")
        let cachedURL = URL(fileURLWithPath: "/tmp/cached.mp4")
        let freshURL = URL(fileURLWithPath: "/tmp/fresh.mp4")
        let memoryID = UUID()
        let staleCachedID = UUID()
        let cachedID = UUID()
        let generatedID = UUID()

        let result = ClipManager.resolvedClipIDs(
            videoURLs: [memoryURL, cachedURL, freshURL],
            inMemoryIDs: [memoryURL: memoryID],
            cachedIDs: [memoryURL: staleCachedID, cachedURL: cachedID],
            makeID: { generatedID }
        )

        #expect(result.ids[ClipManager.normalizedClipURL(memoryURL)] == memoryID)
        #expect(result.ids[ClipManager.normalizedClipURL(cachedURL)] == cachedID)
        #expect(result.ids[ClipManager.normalizedClipURL(freshURL)] == generatedID)
        #expect(result.newlyGenerated.count == 1)
        #expect(result.newlyGenerated[ClipManager.normalizedClipURL(freshURL)] == generatedID)
    }

    @Test("扫描合并保留扫描期间新增片段，并优先保留内存中的同 URL 片段")
    func mergeLoadedClipsKeepsClipsAddedDuringScan() {
        let existingURL = URL(fileURLWithPath: "/tmp/HighlightClips/S/existing.mp4")
        let newURL = URL(fileURLWithPath: "/tmp/HighlightClips/S/new.mp4")
        let deletedURL = URL(fileURLWithPath: "/tmp/HighlightClips/S/deleted.mp4")

        let baselineClip = makeClip(title: "old", url: existingURL, timestamp: 10, clipNumber: 1)
        let updatedInMemory = makeClip(
            id: baselineClip.id,
            title: "old-updated",
            url: existingURL,
            timestamp: 10,
            clipNumber: 1
        )
        let addedDuringScan = makeClip(title: "new", url: newURL, timestamp: 20, clipNumber: 2)
        let deletedBaseline = makeClip(title: "deleted", url: deletedURL, timestamp: 5, clipNumber: 3)

        let scannedExisting = makeClip(title: "old", url: existingURL, timestamp: 10, clipNumber: 1)
        // 极端竞态：扫描也发现了扫描期间新增的 URL，此时仍应保留内存片段 id
        let scannedNewRace = makeClip(title: "scan-new", url: newURL, timestamp: 20, clipNumber: 2)

        let merged = ClipManager.mergeLoadedClips(
            scanned: [scannedNewRace, scannedExisting],
            current: [addedDuringScan, updatedInMemory, deletedBaseline],
            baselineURLs: [existingURL, deletedURL]
        )

        #expect(merged.count == 2)
        let mergedExisting = merged.first { $0.videoURL == existingURL }
        #expect(mergedExisting?.id == baselineClip.id)
        #expect(mergedExisting?.title == "old-updated")
        let mergedNew = merged.first { $0.videoURL == newURL }
        #expect(mergedNew?.id == addedDuringScan.id)
        #expect(mergedNew?.title == "new")
        #expect(!merged.contains { $0.id == deletedBaseline.id })
    }

    @Test("局部数组一次性完成插入去重、缓存缩略图与场次重编号")
    func preparingInsertedClipsIsSinglePass() {
        let session = "SessionA"
        let source = URL(fileURLWithPath: "/tmp/source.mp4")
        let oldURL = URL(fileURLWithPath: "/tmp/HighlightClips/SessionA/old.mp4")
        let newURL = URL(fileURLWithPath: "/tmp/HighlightClips/SessionA/new.mp4")
        let old = makeClip(
            title: "old",
            url: oldURL,
            timestamp: 10,
            session: session,
            source: source,
            goal: 5,
            clipNumber: 2
        )
        let duplicatedOld = makeClip(
            title: "stale",
            url: newURL,
            timestamp: 1,
            session: session,
            source: source,
            goal: 1,
            clipNumber: 9
        )
        let newClip = makeClip(
            title: "new",
            url: newURL,
            timestamp: 20,
            session: session,
            source: source,
            goal: 15
        )

        let prepared = ClipManager.preparingInsertedClips(
            inserting: newClip,
            into: [old, duplicatedOld],
            cachedThumbnail: nil
        )

        #expect(prepared.clips.count == 2)
        #expect(prepared.clips.first?.id == newClip.id)
        #expect(prepared.clips.first { $0.id == old.id }?.clipNumber == 1)
        #expect(prepared.clips.first { $0.id == newClip.id }?.clipNumber == 2)
        #expect(prepared.numbers[newClip.id] == 2)
        #expect(prepared.numbers[old.id] == 1)
    }

    @Test("addClip 只发布一次 clips，并写入稳定 id 缓存")
    func addClipPublishesOnceAndCachesID() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipManagerTests-\(UUID().uuidString)", isDirectory: true)
        let sessionDir = root.appendingPathComponent("SessionA", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let manager = ClipManager(clipsDirectory: root)
        let oldURL = sessionDir.appendingPathComponent("old.mp4")
        let newURL = sessionDir.appendingPathComponent("new.mp4")
        let sourceURL = URL(fileURLWithPath: "/tmp/source.mp4")
        let old = makeClip(
            title: "old",
            url: oldURL,
            timestamp: 10,
            session: "SessionA",
            source: sourceURL,
            goal: 5,
            clipNumber: 1
        )
        manager.clips = [old]
        try Data().write(to: newURL)

        var emissions: [[HighlightClip]] = []
        let cancellable = manager.$clips
            .dropFirst()
            .sink { emissions.append($0) }
        defer { cancellable.cancel() }

        manager.addClip(
            videoURL: newURL,
            title: "New",
            goalsCount: 1,
            sourceVideoURL: sourceURL,
            goalTimestamp: 15
        )

        #expect(emissions.count == 1)
        #expect(manager.clips.count == 2)
        let added = try #require(manager.clips.first { $0.videoURL == newURL })
        #expect(manager.clips.first?.id == added.id)
        #expect(manager.cachedClipID(for: newURL) == added.id)
        #expect(manager.clips.first { $0.id == old.id }?.clipNumber == 1)
        #expect(added.clipNumber == 2)
    }
}
