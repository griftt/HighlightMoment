import Testing
import Foundation
@testable import HighlightMoment

struct ReviewUndoStackTests {
    @Test("撤销回到上一个选择状态并保留排除前状态")
    func undoSelection() {
        let stack = ReviewUndoStack()
        let id = UUID()
        let action = ReviewAction.selection(
            clipId: id,
            from: .excluded,
            to: .keep,
            beforeExclusion: .pending
        )
        stack.push(action)
        #expect(stack.undo() == action)
        #expect(stack.undo() == nil)
        #expect(action != .selection(clipId: id, from: .excluded, to: .keep, beforeExclusion: nil))
    }

    @Test("深度不超过 50 且丢弃最旧记录")
    func capsDepth() {
        let stack = ReviewUndoStack()
        let ids = (0..<60).map { _ in UUID() }
        for id in ids {
            stack.push(.selection(clipId: id, from: .keep, to: .excluded, beforeExclusion: nil))
        }

        var popped: [ReviewAction] = []
        while let action = stack.undo() { popped.append(action) }

        #expect(popped.count == 50)
        // 最早 10 条被丢弃，剩余 50 条按后进先出弹出；第 50 次弹出是最初第 11 条（index 10）
        #expect(popped.last == .selection(clipId: ids[10], from: .keep, to: .excluded, beforeExclusion: nil))
        for id in ids.prefix(10) {
            #expect(!popped.contains(.selection(clipId: id, from: .keep, to: .excluded, beforeExclusion: nil)))
        }
    }

    @Test("AssignmentSnapshot 完整往返")
    func assignmentSnapshotRoundTrip() {
        let id = UUID()
        let snapshot = AssignmentSnapshot(
            clipId: id,
            groupId: "manual-1",
            groupName: "老王",
            avatarPath: "/tmp/manual-1.jpg",
            needsReview: true,
            slot: 3,
            source: .manual
        )
        let action = ReviewAction.assignment(before: snapshot)
        let stack = ReviewUndoStack()
        stack.push(action)

        #expect(stack.undo() == action)
        #expect(snapshot == AssignmentSnapshot(
            clipId: id,
            groupId: "manual-1",
            groupName: "老王",
            avatarPath: "/tmp/manual-1.jpg",
            needsReview: true,
            slot: 3,
            source: .manual
        ))
        #expect(snapshot != AssignmentSnapshot(
            clipId: id,
            groupId: "manual-1",
            groupName: "老王",
            avatarPath: "/tmp/manual-1.jpg",
            needsReview: false,
            slot: 3,
            source: .manual
        ))
    }

    @Test("合并动作完整往返")
    func mergeActionRoundTrip() {
        let first = AssignmentSnapshot(
            clipId: UUID(),
            groupId: "a",
            groupName: "A",
            avatarPath: nil,
            needsReview: false,
            slot: 1,
            source: .auto
        )
        let second = AssignmentSnapshot(
            clipId: UUID(),
            groupId: "b",
            groupName: "B",
            avatarPath: "/tmp/b.jpg",
            needsReview: true,
            slot: 2,
            source: .manual
        )
        let manualGroup = ManualPlayerGroup(
            groupId: "manual-b",
            displayName: "B",
            avatarPath: "/tmp/b.jpg",
            slot: 2
        )
        let slots = ["a": 1, "b": 2]
        let action = ReviewAction.merge(
            session: "S1",
            snapshot: [first, second],
            removedManualGroups: [manualGroup],
            previousSlots: slots
        )
        let stack = ReviewUndoStack()
        stack.push(action)

        #expect(stack.undo() == action)
        #expect(action == .merge(
            session: "S1",
            snapshot: [first, second],
            removedManualGroups: [manualGroup],
            previousSlots: slots
        ))
    }
}
