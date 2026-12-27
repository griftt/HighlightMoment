//
//  GlobalTagStore.swift
//  HighlightMoment
//
//  全系统通用、跨视频/跨场次复用的精彩瞬间标签库（持久化到 UserDefaults）
//

import Foundation
import SwiftUI

@MainActor
final class GlobalTagStore: ObservableObject {
    static let shared = GlobalTagStore()

    static let defaultTags: [String] = [
        "三分",
        "突破上篮",
        "扣篮",
        "中投",
        "压哨绝杀",
        "精妙助攻"
    ]

    @Published private(set) var tags: [String]

    private let defaults: UserDefaults
    private let storageKey: String

    init(
        defaults: UserDefaults = .standard,
        storageKey: String = "library.globalClipTags.v1"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        if let saved = defaults.stringArray(forKey: storageKey), !saved.isEmpty {
            self.tags = Self.deduplicated(saved)
        } else {
            self.tags = Self.defaultTags
        }
    }

    @discardableResult
    func addTag(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let clamped = String(trimmed.prefix(16))
        if let existing = tags.first(where: { $0.caseInsensitiveCompare(clamped) == .orderedSame }) {
            return existing
        }
        tags.append(clamped)
        persist()
        return clamped
    }

    func removeTag(_ tag: String) {
        tags.removeAll { $0 == tag }
        persist()
    }

    /// 根据标签文本稳定映射柔和胶囊色，跨视频保持同标签同色
    static func color(for tag: String) -> Color {
        let palette: [Color] = [
            Color(red: 0.98, green: 0.55, blue: 0.09), // 橙
            Color(red: 0.22, green: 0.61, blue: 1.00), // 蓝
            Color(red: 0.19, green: 0.82, blue: 0.35), // 绿
            Color(red: 0.62, green: 0.46, blue: 0.98), // 紫
            Color(red: 1.00, green: 0.37, blue: 0.45), // 玫红
            Color(red: 0.96, green: 0.77, blue: 0.14)  // 琥珀黄
        ]
        var hash: UInt64 = 5381
        for byte in tag.utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(byte)
        }
        return palette[Int(hash % UInt64(palette.count))]
    }

    private func persist() {
        defaults.set(tags, forKey: storageKey)
    }

    private static func deduplicated(_ list: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for item in list {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                result.append(trimmed)
            }
        }
        return result
    }
}
