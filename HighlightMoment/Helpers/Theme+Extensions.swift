//
//  Theme+Extensions.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/1/19.
//

import SwiftUI

// MARK: - 颜色扩展
extension Color {
    static let brandOrange = Color(red: 1.0, green: 0.62, blue: 0.04) // #FF9F0A
    static let brandRed = Color(red: 1.0, green: 0.23, blue: 0.19)    // #FF3B30
    static let neonBlue = Color(red: 0.04, green: 0.52, blue: 1.0)    // #0A84FF
    static let darkBg = Color(red: 0.05, green: 0.05, blue: 0.07)     // Deep Black
    static let panelBg = Color.black.opacity(0.4)
}

// MARK: - UI 修饰符
struct GlassCardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(.ultraThinMaterial)
            .cornerRadius(16)
            .shadow(color: .black.opacity(0.2), radius: 10, x: 0, y: 5)
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(.white.opacity(0.1), lineWidth: 1)
            )
    }
}

extension View {
    func glassCard() -> some View {
        self.modifier(GlassCardModifier())
    }
}
