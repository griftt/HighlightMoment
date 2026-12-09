import Testing
import Foundation
@testable import HighlightMoment

struct SessionGroupingMetaTests {
    @Test("pruneSlots 只保留活跃/手动组并回收 nextSlot")
    func pruneSlotsKeepsActiveAndManualGroups() {
        var meta = SessionGroupingMeta()
        meta.slots = ["auto-old": 1, "auto-active": 3, "manual-1": 5]
        meta.nextSlot = 6
        meta.manualGroups = [
            ManualPlayerGroup(groupId: "manual-1", displayName: "老王", avatarPath: nil, slot: 5)
        ]

        meta.pruneSlots(keeping: ["auto-active", "manual-1"])

        #expect(meta.slots == ["auto-active": 3, "manual-1": 5])
        #expect(meta.nextSlot == 6)
    }

    @Test("pruneSlots 删除高槽位后 nextSlot 回到最小可用值")
    func pruneSlotsRecomputesNextSlot() {
        var meta = SessionGroupingMeta()
        meta.slots = ["auto-active": 1, "auto-stale": 7]
        meta.nextSlot = 8

        meta.pruneSlots(keeping: ["auto-active"])

        #expect(meta.slots == ["auto-active": 1])
        #expect(meta.nextSlot == 2)
    }

    @Test("pruneSlots 清空槽位后 nextSlot 重置为 1")
    func pruneSlotsResetsEmptySlots() {
        var meta = SessionGroupingMeta()
        meta.slots = ["auto-stale": 4]
        meta.nextSlot = 5

        meta.pruneSlots(keeping: [])

        #expect(meta.slots.isEmpty)
        #expect(meta.nextSlot == 1)
    }
}
