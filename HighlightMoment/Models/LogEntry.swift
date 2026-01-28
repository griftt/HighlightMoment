//
//  LogEntry.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/1/19.
//
import Foundation

struct LogEntry: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let isHighlight: Bool
}
