//
//  Theme+Extensions.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/1/19.
//

import SwiftUI

// MARK: - 颜色扩展
extension Color {
    static let brandOrange = Color(red: 0.99, green: 0.55, blue: 0.12)
    static let brandRed = Color(red: 0.95, green: 0.24, blue: 0.2)
    static let neonBlue = Color(red: 0.2, green: 0.72, blue: 1.0)
    static let neonPurple = Color(red: 0.62, green: 0.42, blue: 1.0)
    static let neonGreen = Color(red: 0.32, green: 0.95, blue: 0.7)
    static let darkBg = Color(red: 0.03, green: 0.04, blue: 0.06)
    static let panelBg = Color(red: 0.08, green: 0.09, blue: 0.12)
    static let panelGlow = Color.white.opacity(0.05)
    static let uiFog = Color(red: 0.72, green: 0.76, blue: 0.82).opacity(0.2)
    static let uiStroke = Color.white.opacity(0.1)
}

// MARK: - UI 修饰符
struct GlassCardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(
                        LinearGradient(
                            colors: [Color.panelBg.opacity(0.95), Color.panelBg.opacity(0.7)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .background(.ultraThinMaterial)
            .cornerRadius(16)
            .shadow(color: .black.opacity(0.35), radius: 24, x: 0, y: 12)
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(
                        LinearGradient(
                            colors: [Color.white.opacity(0.3), Color.white.opacity(0.06)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
    }
}

extension View {
    func glassCard() -> some View {
        self.modifier(GlassCardModifier())
    }
}
