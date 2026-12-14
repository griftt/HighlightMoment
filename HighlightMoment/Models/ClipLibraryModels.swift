import Foundation
import CoreGraphics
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

/// 场次级分析源信息：记录源视频、已保存篮筐与是否手动标记，便于「重新识别进球」时沿用或重标
struct SessionAnalysisSource: Equatable {
    let sessionName: String
    let sourceVideoURLs: [URL]
    let savedRimBox: CGRect?
    let isManualRim: Bool
    let rotate180: Bool
}

enum SessionReanalysisMode: Equatable {
    case reuseSavedRim
    case reselectManualRim
    case autoRim
}

struct SessionReanalysisRequest: Identifiable, Equatable {
    let id = UUID()
    let source: SessionAnalysisSource
    let mode: SessionReanalysisMode
}

struct SessionGroupingMeta: Codable, Sendable, Equatable {
    var lastGroupedAt: Date? = nil
    var slots: [String: Int] = [:]
    var nextSlot: Int = 0
    var manualGroups: [ManualPlayerGroup] = []
    var sourceVideoPaths: [String] = []
    var savedRimX: Double? = nil
    var savedRimY: Double? = nil
    var savedRimW: Double? = nil
    var savedRimH: Double? = nil
    var isManualRim: Bool = false
    var rotate180: Bool = false

    var savedRimBox: CGRect? {
        get {
            guard let x = savedRimX, let y = savedRimY, let w = savedRimW, let h = savedRimH,
                  w > 0, h > 0 else { return nil }
            return CGRect(x: x, y: y, width: w, height: h)
        }
        set {
            if let r = newValue, r.width > 0, r.height > 0 {
                savedRimX = Double(r.origin.x)
                savedRimY = Double(r.origin.y)
                savedRimW = Double(r.size.width)
                savedRimH = Double(r.size.height)
            } else {
                savedRimX = nil
                savedRimY = nil
                savedRimW = nil
                savedRimH = nil
            }
        }
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastGroupedAt = try c.decodeIfPresent(Date.self, forKey: .lastGroupedAt)
        slots = try c.decodeIfPresent([String: Int].self, forKey: .slots) ?? [:]
        nextSlot = try c.decodeIfPresent(Int.self, forKey: .nextSlot) ?? 0
        manualGroups = try c.decodeIfPresent([ManualPlayerGroup].self, forKey: .manualGroups) ?? []
        sourceVideoPaths = try c.decodeIfPresent([String].self, forKey: .sourceVideoPaths) ?? []
        savedRimX = try c.decodeIfPresent(Double.self, forKey: .savedRimX)
        savedRimY = try c.decodeIfPresent(Double.self, forKey: .savedRimY)
        savedRimW = try c.decodeIfPresent(Double.self, forKey: .savedRimW)
        savedRimH = try c.decodeIfPresent(Double.self, forKey: .savedRimH)
        isManualRim = try c.decodeIfPresent(Bool.self, forKey: .isManualRim) ?? false
        rotate180 = try c.decodeIfPresent(Bool.self, forKey: .rotate180) ?? false
    }

    mutating func allocateSlot(for groupId: String) -> Int? {
        if let existing = slots[groupId] { return existing }
        let used = Set(slots.values)
        var candidate = nextSlot
        if candidate < 0 || candidate > 9 || used.contains(candidate) {
            candidate = (0...9).first { !used.contains($0) } ?? -1
        }
        guard candidate >= 0 else { return nil }
        slots[groupId] = candidate
        nextSlot = max(nextSlot, candidate + 1)
        return candidate
    }

    mutating func releaseSlot(for groupId: String) {
        slots.removeValue(forKey: groupId)
        // 释放后回收到最小可用槽位，避免删除球员后 0...9 被永久耗尽
        nextSlot = max(0, (slots.values.max() ?? -1) + 1)
    }

    mutating func removeManualGroup(_ groupId: String) {
        manualGroups.removeAll { $0.groupId == groupId }
        releaseSlot(for: groupId)
    }

    /// 只保留仍活跃的组槽位；手动组由调用方放进 active。
    mutating func pruneSlots(keeping active: Set<String>) {
        let stale = slots.keys.filter { !active.contains($0) }
        for gid in stale { slots.removeValue(forKey: gid) }
        nextSlot = max(0, (slots.values.max() ?? -1) + 1)
    }
}
