//
//  ReviewUndoStack.swift
//  HighlightMoment
//
//  审核台撤销栈：只记录可逆的少量状态，片段与元数据仍由 ClipManager 持有。
//

import Foundation

/// 单条片段的球员归属快照，撤销分配/清除分配时原样写回。
struct AssignmentSnapshot: Equatable {
    let clipId: UUID
    let groupId: String?
    let groupName: String?
    let avatarPath: String?
    let needsReview: Bool
    let slot: Int?
    let source: PlayerAssignmentSource
}

enum ReviewAction: Equatable {
    /// 记录排除前的状态，保证「pending → excluded → 恢复 → 撤销」仍能回到 pending
    case selection(
        clipId: UUID,
        from: ClipSelectionStatus,
        to: ClipSelectionStatus,
        beforeExclusion: ClipSelectionStatus?
    )
    /// 分配/清除分配前先存整条快照，撤销时原样写回
    case assignment(before: AssignmentSnapshot)
    /// 批量分配一次记录多条快照，撤销时逐条写回
    case batchAssignment(before: [AssignmentSnapshot])
    /// 合并额外保存手工组与槽位，撤销时整组还原；session 记录发生合并的场次
    case merge(
        session: String,
        snapshot: [AssignmentSnapshot],
        removedManualGroups: [ManualPlayerGroup],
        previousSlots: [String: Int]
    )
    case addPlayer(session: String, groupId: String, previousAssignment: AssignmentSnapshot?)
    /// 删除球员：手动组连同分组元数据一起还原，组内片段按快照恢复原归属与待确认状态
    case deletePlayer(session: String, group: ManualPlayerGroup?, before: [AssignmentSnapshot])
}

final class ReviewUndoStack {
    private var items: [ReviewAction] = []
    private let limit = 50

    func push(_ action: ReviewAction) {
        items.append(action)
        if items.count > limit { items.removeFirst(items.count - limit) }
    }

    func undo() -> ReviewAction? {
        items.popLast()
    }

    func clear() { items.removeAll() }
}
