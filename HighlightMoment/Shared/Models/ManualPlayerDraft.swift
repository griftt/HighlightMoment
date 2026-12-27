//
//  ManualPlayerDraft.swift
//  HighlightMoment
//
//  手动新增球员的名称校验规则（跨平台共享）。
//

import Foundation

enum ManualPlayerValidationError: Error, Equatable {
    case emptyName
    case tooLong
}

enum ManualPlayerWarning: Equatable {
    case duplicateName
}

enum ManualPlayerDraft {
    static func validate(name: String, existing: [String]) -> Result<ManualPlayerWarning?, ManualPlayerValidationError> {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .failure(.emptyName) }
        if trimmed.count > 20 { return .failure(.tooLong) }
        if existing.contains(trimmed) { return .success(.duplicateName) }
        return .success(nil)
    }
}
