//
//  Theme+Extensions.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/1/19.
//

import SwiftUI

// MARK: - 颜色扩展（动态跟随 ThemeManager 当前主题色板）
extension Color {
    /// 品牌主色：跟随当前主题动态切换
    static var brandOrange: Color { ThemeManager.activePalette.accent }
    static var brandOrangeLight: Color { ThemeManager.activePalette.accentLight }
    static var brandOrangeDeep: Color { ThemeManager.activePalette.accentDeep }

    /// 语义状态色（Apple 系统级柔和度）
    static let brandRed = Color(red: 1.00, green: 0.27, blue: 0.23)
    static let neonGreen = Color(red: 0.19, green: 0.82, blue: 0.35)
    static let neonBlue = Color(red: 0.22, green: 0.61, blue: 1.00)
    static let neonPurple = Color(red: 0.55, green: 0.42, blue: 0.98)

    /// 三级深色表面（跟随当前主题动态切换）
    static var darkBg: Color { ThemeManager.activePalette.darkBg }
    static var panelBg: Color { ThemeManager.activePalette.panelBg }
    static var elevatedBg: Color { ThemeManager.activePalette.elevatedBg }
    static let panelGlow = Color.white.opacity(0.04)
    static let uiFog = Color(red: 0.72, green: 0.75, blue: 0.80).opacity(0.18)
    static let uiStroke = Color.white.opacity(0.09)
}

// MARK: - UI 修饰符
struct GlassCardModifier: ViewModifier {
    @ObservedObject private var theme = ThemeManager.shared

    func body(content: Content) -> some View {
        let p = theme.palette
        content
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [p.elevatedBg.opacity(0.92), p.panelBg.opacity(0.88)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            )
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.42), radius: 22, x: 0, y: 10)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.18), Color.white.opacity(0.05)],
                            startPoint: .top,
                            endPoint: .bottom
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
