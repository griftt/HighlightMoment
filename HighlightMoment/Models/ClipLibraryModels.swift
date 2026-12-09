import Foundation
import VideoAnalysisSDK

enum ClipSelectionStatus: String, Codable, Sendable, Equatable {
    case keep
    case excluded
    case pending
}

enum PlayerAssignmentSource: String, Codable, Sendable, Equatable {
    case auto
    case manual
}

struct ManualPlayerGroup: Codable, Sendable, Equatable, Identifiable {
    let groupId: String
    var displayName: String
    var avatarPath: String?
    var slot: Int?
    var id: String { groupId }
}

struct SessionGroupingMeta: Codable, Sendable, Equatable {
    var lastGroupedAt: Date? = nil
    var slots: [String: Int] = [:]
    var nextSlot: Int = 1
    var manualGroups: [ManualPlayerGroup] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastGroupedAt = try c.decodeIfPresent(Date.self, forKey: .lastGroupedAt)
        slots = try c.decodeIfPresent([String: Int].self, forKey: .slots) ?? [:]
        nextSlot = try c.decodeIfPresent(Int.self, forKey: .nextSlot) ?? 1
        manualGroups = try c.decodeIfPresent([ManualPlayerGroup].self, forKey: .manualGroups) ?? []
    }

    mutating func allocateSlot(for groupId: String) -> Int? {
        if let existing = slots[groupId] { return existing }
        let used = Set(slots.values)
        var candidate = nextSlot
        if candidate < 1 || candidate > 9 || used.contains(candidate) {
            candidate = (1...9).first { !used.contains($0) } ?? 0
        }
        guard candidate >= 1 else { return nil }
        slots[groupId] = candidate
        nextSlot = max(nextSlot, candidate + 1)
        return candidate
    }

    mutating func releaseSlot(for groupId: String) {
        slots.removeValue(forKey: groupId)
        // 释放后回收到最小可用槽位，避免删除球员后 1...9 被永久耗尽
        nextSlot = max(1, (slots.values.max() ?? 0) + 1)
    }

    mutating func removeManualGroup(_ groupId: String) {
        manualGroups.removeAll { $0.groupId == groupId }
        releaseSlot(for: groupId)
    }

    /// 只保留仍活跃的组槽位；手动组由调用方放进 active。
    mutating func pruneSlots(keeping active: Set<String>) {
        let stale = slots.keys.filter { !active.contains($0) }
        for gid in stale { slots.removeValue(forKey: gid) }
        nextSlot = max(1, (slots.values.max() ?? 0) + 1)
    }
}
