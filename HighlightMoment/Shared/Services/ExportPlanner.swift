//
//  ExportPlanner.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/12/9.
//

import Foundation

/// 导出方式：每段单独成片、整场合并、按球员合并。
enum ExportMode: String, CaseIterable, Identifiable {
    case single
    case merged
    case perPlayer
    var id: String { rawValue }
}

/// 计划导出的单个文件。
struct ExportFile: Equatable {
    let name: String
    let clips: [HighlightClip]
}

/// 一场的完整导出计划。
struct ExportPlan: Equatable {
    let sessionName: String
    let files: [ExportFile]
}

/// 只把 keep 片段纳入导出，并负责文件名清洗与全局去重。
enum ExportPlanner {
    static func plan(clips: [HighlightClip], mode: ExportMode, sessionName: String) -> ExportPlan {
        let scoped = sessionName.isEmpty
            ? clips
            : clips.filter { $0.sessionName == sessionName }
        let keep = scoped
            .filter { $0.selectionStatus == .keep }
            .sorted(by: stableClipOrder)
        let safeSession = sanitize(sessionName)

        // 所有模式共用一套大小写不敏感的名字集合，避免生成同名文件互相覆盖。
        var usedNames: Set<String> = []

        switch mode {
        case .single:
            let files = keep.map { clip in
                let base = "\(safeSession)_\(String(format: "%02d", clip.clipNumber ?? 0))"
                return ExportFile(name: "\(uniqueBase(base, used: &usedNames)).mp4", clips: [clip])
            }
            return ExportPlan(sessionName: safeSession, files: files)
        case .merged:
            guard !keep.isEmpty else {
                return ExportPlan(sessionName: safeSession, files: [])
            }
            let base = "\(safeSession)_全场"
            return ExportPlan(
                sessionName: safeSession,
                files: [ExportFile(name: "\(uniqueBase(base, used: &usedNames)).mp4", clips: keep)]
            )
        case .perPlayer:
            let grouped = Dictionary(grouping: keep) { $0.playerGroupId }
            var files: [ExportFile] = []
            for groupId in grouped.keys.sorted(by: { ($0 ?? "") < ($1 ?? "") }) {
                guard let groupClips = grouped[groupId] else { continue }
                let rawName = groupClips.first?.displayPlayerName ?? "未分配"
                let base = "\(safeSession)_\(sanitize(rawName))"
                files.append(
                    ExportFile(name: "\(uniqueBase(base, used: &usedNames)).mp4", clips: groupClips)
                )
            }
            return ExportPlan(
                sessionName: safeSession,
                files: files.sorted { $0.name < $1.name }
            )
        }
    }

    /// 片段编号升序（无编号排最后），再按标题、ID 保证顺序稳定。
    private static func stableClipOrder(_ lhs: HighlightClip, _ rhs: HighlightClip) -> Bool {
        switch (lhs.clipNumber, rhs.clipNumber) {
        case let (l?, r?) where l != r:
            return l < r
        case (.some, nil):
            return true
        case (nil, .some):
            return false
        default:
            break
        }
        if lhs.title != rhs.title {
            return lhs.title < rhs.title
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    /// 大小写不敏感去重，冲突时依次尝试 `_2`、`_3`。
    private static func uniqueBase(_ base: String, used: inout Set<String>) -> String {
        guard used.contains(base.lowercased()) else {
            used.insert(base.lowercased())
            return base
        }
        var index = 2
        while true {
            let candidate = "\(base)_\(index)"
            if !used.contains(candidate.lowercased()) {
                used.insert(candidate.lowercased())
                return candidate
            }
            index += 1
        }
    }

    private static func sanitize(_ value: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:*?\"<>|\\")
        let cleaned = value.components(separatedBy: invalid).joined(separator: "-")
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        // "."、".." 或空串都不能作为文件名。
        guard !trimmed.isEmpty, !trimmed.allSatisfy({ $0 == "." }) else {
            return "未命名"
        }
        return String(trimmed.prefix(40))
    }
}
