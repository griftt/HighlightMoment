//
//  LogEntry.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/1/19.
//
import Foundation

struct LogEntry: Identifiable, Equatable {
    let id: Int
    let message: String
    let isHighlight: Bool

    init(id: Int, message: String, isHighlight: Bool? = nil) {
        self.id = id
        self.message = message
        self.isHighlight = isHighlight ?? Self.isHighlightMessage(message)
    }

    static func isHighlightMessage(_ message: String) -> Bool {
        message.contains("GOAL") ||
        message.contains("DETECTED") ||
        message.contains("剪辑完成") ||
        message.contains("生成剪辑") ||
        message.contains("检测到进球") ||
        message.contains("检测到事件") ||
        message.contains("🏀") ||
        message.contains("🎯")
    }
}
