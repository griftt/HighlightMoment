import Testing
import Foundation
@testable import HighlightMoment

struct ExportPlannerTests {
    private func clip(
        _ n: Int,
        status: ClipSelectionStatus,
        group: String?,
        groupId: String? = nil,
        session: String = "3月12日",
        number: Int? = nil,
        url: URL? = nil
    ) -> HighlightClip {
        HighlightClip(
            title: "c\(n)",
            videoURL: url ?? URL(fileURLWithPath: "/tmp/c\(n).mp4"),
            thumbnail: nil,
            duration: 1,
            timestamp: Date(timeIntervalSince1970: 0),
            goalsCount: 1,
            sessionName: session,
            goalTimestamp: TimeInterval(n),
            playerGroupId: groupId ?? group,
            playerGroupName: group,
            clipNumber: number ?? n,
            selectionStatus: status
        )
    }

    @Test("只导出 keep，单段命名补零")
    func singleFileNames() {
        let clips = [
            clip(1, status: .keep, group: "张三"),
            clip(2, status: .pending, group: "张三"),
            clip(3, status: .excluded, group: nil)
        ]
        let plan = ExportPlanner.plan(clips: clips, mode: .single, sessionName: "3月12日")
        #expect(plan.files.map(\.name) == ["3月12日_01.mp4"])
    }

    @Test("按球员导出时未分配单独成片")
    func perPlayerUnassigned() {
        let clips = [
            clip(1, status: .keep, group: "张三"),
            clip(2, status: .keep, group: nil)
        ]
        let plan = ExportPlanner.plan(clips: clips, mode: .perPlayer, sessionName: "3月12日")
        #expect(Set(plan.files.map(\.name)) == ["3月12日_张三.mp4", "3月12日_未分配.mp4"])
    }

    @Test("按球员导出时重名球员加序号")
    func perPlayerDuplicateNames() {
        let clips = [
            clip(1, status: .keep, group: "张三", groupId: "a"),
            clip(2, status: .keep, group: "张三", groupId: "b")
        ]
        let plan = ExportPlanner.plan(clips: clips, mode: .perPlayer, sessionName: "3月12日")
        #expect(Set(plan.files.map(\.name)) == ["3月12日_张三.mp4", "3月12日_张三_2.mp4"])
    }

    @Test("按球员导出时字面 _2 名称也不冲突")
    func perPlayerLiteralSuffixCollision() {
        let clips = [
            clip(1, status: .keep, group: "张三", groupId: "a"),
            clip(2, status: .keep, group: "张三", groupId: "b"),
            clip(3, status: .keep, group: "张三_2", groupId: "c")
        ]
        let plan = ExportPlanner.plan(clips: clips, mode: .perPlayer, sessionName: "3月12日")
        let names = plan.files.map(\.name)
        #expect(names.count == 3)
        #expect(Set(names).count == 3)
        #expect(Set(names) == ["3月12日_张三.mp4", "3月12日_张三_2.mp4", "3月12日_张三_2_2.mp4"])
    }

    @Test("单段导出时重复/缺失片段编号也不重名")
    func singleFileNamesDeduplicated() {
        let clips = [
            clip(1, status: .keep, group: nil, number: nil),
            clip(2, status: .keep, group: nil, number: nil),
            clip(3, status: .keep, group: nil, number: 1),
            clip(4, status: .keep, group: nil, number: 1)
        ]
        let plan = ExportPlanner.plan(clips: clips, mode: .single, sessionName: "3月12日")
        let names = plan.files.map(\.name)
        #expect(names.count == 4)
        #expect(Set(names).count == 4)
    }

    @Test("文件名过滤非法字符")
    func sanitizesSessionName() {
        let clips = [clip(1, status: .keep, group: nil, session: "3/12:主场比赛")]
        let plan = ExportPlanner.plan(clips: clips, mode: .single, sessionName: "3/12:主场比赛")
        #expect(plan.sessionName == "3-12-主场比赛")
        #expect(plan.files.map(\.name) == ["3-12-主场比赛_01.mp4"])
    }

    @Test("点号场次名不会生成 . 或 ..")
    func sanitizesDotOnlySessionName() {
        let clips = [clip(1, status: .keep, group: nil, session: "..")]
        let plan = ExportPlanner.plan(clips: clips, mode: .single, sessionName: "..")
        #expect(plan.sessionName == "未命名")
        #expect(plan.files.map(\.name) == ["未命名_01.mp4"])
    }

    @Test("计划只包含指定场次")
    func scopesClipsToSession() {
        let clips = [
            clip(1, status: .keep, group: nil, session: "3月12日"),
            clip(2, status: .keep, group: nil, session: "3月13日")
        ]
        let plan = ExportPlanner.plan(clips: clips, mode: .single, sessionName: "3月12日")
        #expect(plan.files.count == 1)
        #expect(plan.files.first?.clips.first?.sessionName == "3月12日")
    }

    @Test("没有 keep 片段时不生成文件")
    func emptyWhenNoKeep() {
        let clips = [
            clip(1, status: .pending, group: nil),
            clip(2, status: .excluded, group: nil),
            clip(3, status: .pending, group: "张三", groupId: "a"),
            clip(4, status: .pending, group: "张三", groupId: "b")
        ]
        for mode in ExportMode.allCases {
            let plan = ExportPlanner.plan(clips: clips, mode: mode, sessionName: "3月12日")
            #expect(plan.files.isEmpty)
        }
    }

    @Test("导出不覆盖已有同名文件")
    func exportDoesNotOverwriteExistingFile() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("ExportPlannerTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        let sessionDir = root.appendingPathComponent("3月12日", isDirectory: true)
        try fileManager.createDirectory(at: sessionDir, withIntermediateDirectories: true)

        let existingData = Data("old".utf8)
        let existingURL = sessionDir.appendingPathComponent("3月12日_01.mp4")
        try existingData.write(to: existingURL)

        let sourceURL = root.appendingPathComponent("source.mp4")
        let sourceData = Data("new".utf8)
        try sourceData.write(to: sourceURL)

        let clip = clip(1, status: .keep, group: nil, url: sourceURL)
        let plan = ExportPlan(
            sessionName: "3月12日",
            files: [ExportFile(name: "3月12日_01.mp4", clips: [clip])]
        )
        let result = try await ClipManager.shared.export(plan: plan, to: root) { _ in }

        #expect(result.produced == 1)
        #expect(result.skippedNumbers.isEmpty)
        let untouched = try Data(contentsOf: existingURL)
        #expect(untouched == existingData)
        let secondURL = sessionDir.appendingPathComponent("3月12日_01_2.mp4")
        #expect(fileManager.fileExists(atPath: secondURL.path))
        let written = try Data(contentsOf: secondURL)
        #expect(written == sourceData)
    }

    @Test("导出防御性过滤：已排除片段既不成片也不计跳过")
    func exportIgnoresNonKeepClipsInPlan() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("ExportPlannerTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

        let keepSource = root.appendingPathComponent("keep.mp4")
        let excludedSource = root.appendingPathComponent("excluded.mp4")
        try Data("keep".utf8).write(to: keepSource)
        try Data("excluded".utf8).write(to: excludedSource)

        let keepClip = clip(1, status: .keep, group: nil, number: 1, url: keepSource)
        let excludedClip = clip(2, status: .excluded, group: nil, number: 2, url: excludedSource)
        let plan = ExportPlan(
            sessionName: "3月12日",
            files: [ExportFile(name: "3月12日_01.mp4", clips: [keepClip, excludedClip])]
        )
        let result = try await ClipManager.shared.export(plan: plan, to: root) { _ in }

        #expect(result.produced == 1)
        #expect(result.skippedNumbers.isEmpty)
        let sessionDir = root.appendingPathComponent("3月12日", isDirectory: true)
        let contents = try fileManager.contentsOfDirectory(atPath: sessionDir.path)
        #expect(contents.count == 1)
        #expect(try Data(contentsOf: sessionDir.appendingPathComponent(contents[0])) == Data("keep".utf8))
    }

    @Test("缺失源视频会记录跳过编号")
    func exportReportsMissingSources() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("ExportPlannerTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

        let missing = clip(
            1,
            status: .keep,
            group: nil,
            url: root.appendingPathComponent("missing.mp4")
        )
        let plan = ExportPlan(
            sessionName: "3月12日",
            files: [ExportFile(name: "3月12日_01.mp4", clips: [missing])]
        )
        let result = try await ClipManager.shared.export(plan: plan, to: root) { _ in }

        #expect(result.produced == 0)
        #expect(result.skippedNumbers == [1])
        let sessionDir = root.appendingPathComponent("3月12日", isDirectory: true)
        let contents = try fileManager.contentsOfDirectory(atPath: sessionDir.path)
        #expect(contents.isEmpty)
    }
}
