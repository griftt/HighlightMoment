import Foundation
import Testing
import VideoAnalysisSDK
@testable import HighlightMomentIOS

struct ImportSessionMultiSegmentTests {
    @Test("ImportSession 多段视频排序、180° 倒置标记与同场自动合并元数据")
    func importSessionMultiSegmentOrderingRotationAndMergeMetadata() {
        let urls = [
            URL(fileURLWithPath: "/tmp/DJI_0001.MP4"),
            URL(fileURLWithPath: "/tmp/DJI_0002.MP4"),
            URL(fileURLWithPath: "/tmp/DJI_0003.MP4")
        ]
        let session = ImportSession(videoURLs: urls, videoDuration: 180)
        session.durationsByURL = [
            urls[0]: 180,
            urls[1]: 210,
            urls[2]: 150
        ]
        session.rotate180 = true
        session.mergeAsSameGame = true
        session.manualRimEnabled = true

        #expect(session.isBatch == true)
        #expect(session.isChapteredSeries == true)

        let mergedTasks = session.buildTasks()
        #expect(mergedTasks.count == 3)
        #expect(mergedTasks.map(\.url) == urls)
        #expect(mergedTasks.allSatisfy { $0.rotate180 == true })
        #expect(mergedTasks.allSatisfy { $0.manualRimBox == nil })

        let expectedShared = ImportSession.deriveSharedSessionName(from: urls)
        #expect(!expectedShared.isEmpty)
        #expect(mergedTasks.allSatisfy { $0.sharedSessionName == expectedShared })

        // 关闭同场合并后，不共享 sessionName；调整顺序后输出任务保持新顺序
        session.mergeAsSameGame = false
        session.rotate180 = false
        let reordered = [urls[2], urls[0], urls[1]]
        session.videoURLs = reordered

        let splitTasks = session.buildTasks()
        #expect(splitTasks.map(\.url) == reordered)
        #expect(splitTasks.allSatisfy { $0.rotate180 == false })
        #expect(splitTasks.allSatisfy { $0.sharedSessionName == nil })
    }

    @Test("IOSStudioImportDraft 多段排序、有效裁剪时长、180° 倒置与同场合并开关")
    func iosStudioImportDraftMultiSegmentMetadata() {
        let seg1 = IOSVideoSegment(
            relativePath: "Imports/part1.mp4",
            fileName: "DJI_0001.MP4",
            duration: 120,
            startTime: 10,
            endTime: 110,
            sourceKind: .photos
        )
        let seg2 = IOSVideoSegment(
            relativePath: "Imports/part2.mp4",
            fileName: "DJI_0002.MP4",
            duration: 90,
            startTime: 0,
            endTime: 90,
            sourceKind: .files
        )
        let seg3 = IOSVideoSegment(
            relativePath: "Imports/part3.mp4",
            fileName: "DJI_0003.MP4",
            duration: 60,
            startTime: 5,
            endTime: 75, // 超出 duration 时应自动钳位到 60
            sourceKind: .photos
        )

        var draft = IOSStudioImportDraft(
            sessionName: "SundayNightRun",
            segments: [seg1, seg2, seg3],
            mergeAsSameGame: true,
            rotate180: true,
            cameraMode: .dynamic
        )

        #expect(draft.segments.map(\.fileName) == ["DJI_0001.MP4", "DJI_0002.MP4", "DJI_0003.MP4"])
        #expect(draft.rotate180 == true)
        #expect(draft.mergeAsSameGame == true)
        #expect(draft.cameraMode == .dynamic)
        #expect(seg3.effectiveEndTime == 60)
        #expect(draft.totalEffectiveDuration == 100 + 90 + 55)

        // 模拟拖拽重排后保持新序列
        draft.segments.swapAt(0, 2)
        #expect(draft.segments.map(\.fileName) == ["DJI_0003.MP4", "DJI_0002.MP4", "DJI_0001.MP4"])
        #expect(draft.totalEffectiveDuration == 245)
    }
}
