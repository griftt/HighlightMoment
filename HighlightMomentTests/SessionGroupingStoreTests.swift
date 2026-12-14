import Testing
import Foundation
@testable import HighlightMoment

struct SessionGroupingStoreTests {
    @Test("槽位稳定且合并保留目标槽位")
    func slotsAreStable() {
        var meta = SessionGroupingMeta()
        #expect(meta.allocateSlot(for: "A") == 0)
        #expect(meta.allocateSlot(for: "B") == 1)
        #expect(meta.allocateSlot(for: "A") == 0)
        meta.releaseSlot(for: "A")
        #expect(meta.allocateSlot(for: "C") == 2)
    }

    @Test("释放槽位后复用空出的槽位")
    func releasedSlotIsReused() {
        var meta = SessionGroupingMeta()
        #expect(meta.allocateSlot(for: "A") == 0)
        #expect(meta.allocateSlot(for: "B") == 1)
        meta.releaseSlot(for: "B")
        #expect(meta.allocateSlot(for: "C") == 1)
    }

    @Test("释放中间槽位后可复用空位")
    func middleHoleIsReused() {
        var meta = SessionGroupingMeta()
        for index in 0...9 {
            #expect(meta.allocateSlot(for: "g\(index)") == index)
        }
        meta.releaseSlot(for: "g5")
        #expect(meta.allocateSlot(for: "g10") == 5)
    }

    @Test("槽位最多 10 个（0–9），第 11 个组返回 nil")
    func slotAllocationStopsAtNine() {
        var meta = SessionGroupingMeta()
        for index in 0...9 {
            #expect(meta.allocateSlot(for: "g\(index)") == index)
        }
        #expect(meta.allocateSlot(for: "g10") == nil)
        #expect(meta.slots.count == 10)
    }

    @Test("手动组可以零片段存在并持久化")
    func manualGroupSurvivesWithoutClips() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("session_grouping.json")
        let store = SessionGroupingStore(fileURL: url)
        var meta = SessionGroupingMeta()
        meta.manualGroups = [
            ManualPlayerGroup(groupId: "manual-1", displayName: "老王", avatarPath: nil, slot: 1)
        ]
        store.save(["S": meta])
        let loaded = store.load()
        #expect(loaded["S"]?.manualGroups.first?.displayName == "老王")
        #expect(loaded["S"]?.manualGroups.first?.slot == 1)
    }

    @Test("重新识别默认跳过人工指派")
    func regroupSkipsManualAssignment() {
        #expect(PlayerGroupingPolicy.shouldApply(source: .manual, replaceManual: false) == false)
        #expect(PlayerGroupingPolicy.shouldApply(source: .auto, replaceManual: false) == true)
        #expect(PlayerGroupingPolicy.shouldApply(source: .manual, replaceManual: true) == true)
    }

    @Test("重叠足够时继承旧组槽位")
    func inheritsSlotByOverlap() {
        let a = UUID()
        let b = UUID()
        let matches = SlotInheritance.matches(
            old: ["old1": Set([a, b]), "old2": Set([b])],
            new: ["new1": Set([a, b]), "new2": Set([b])]
        )
        #expect(matches["new1"] == "old1")
        #expect(matches["new2"] == "old2")
    }

    @Test("旧新组 ID 相同时返回自映射")
    func selfMappingIsReturned() {
        let a = UUID()
        let b = UUID()
        let matches = SlotInheritance.matches(
            old: ["g1": Set([a, b])],
            new: ["g1": Set([a, b])]
        )
        #expect(matches["g1"] == "g1")
    }

    @Test("重叠不足时不继承")
    func doesNotInheritBelowThreshold() {
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let d = UUID()
        let matches = SlotInheritance.matches(
            old: ["old1": Set([a, b])],
            new: ["new1": Set([c, d])]
        )
        #expect(matches.isEmpty)
    }
}
