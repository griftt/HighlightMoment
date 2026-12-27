import Foundation

/// 场次分组元数据落盘（与 `ClipMetadataEntry` 分开保存，支持零片段手动球员组）
struct SessionGroupingStore {
    let fileURL: URL

    func load() -> [String: SessionGroupingMeta] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: SessionGroupingMeta].self, from: data) else {
            return [:]
        }
        return decoded
    }

    func save(_ value: [String: SessionGroupingMeta]) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

/// 重新识别结果是否覆盖某条片段
enum PlayerGroupingPolicy {
    static func shouldApply(
        source: PlayerAssignmentSource,
        replaceManual: Bool
    ) -> Bool {
        replaceManual || source == .auto
    }
}

/// 重新识别前后按片段重叠率继承旧分组的槽位
enum SlotInheritance {
    static func matches(
        old: [String: Set<UUID>],
        new: [String: Set<UUID>],
        threshold: Double = 0.5
    ) -> [String: String] {
        var usedOld = Set<String>()
        var result: [String: String] = [:]
        for (newId, newSet) in new.sorted(by: { $0.key < $1.key }) {
            var best: (oldId: String, score: Double)?
            for (oldId, oldSet) in old.sorted(by: { $0.key < $1.key }) where !usedOld.contains(oldId) {
                let union = oldSet.union(newSet).count
                guard union > 0 else { continue }
                let score = Double(oldSet.intersection(newSet).count) / Double(union)
                if score >= threshold, best == nil || score > best!.score {
                    best = (oldId, score)
                }
            }
            if let best {
                result[newId] = best.oldId
                usedOld.insert(best.oldId)
            }
        }
        return result
    }
}
