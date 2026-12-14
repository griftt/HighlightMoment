//
//  Theme+Extensions.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/1/19.
//

import SwiftUI

// MARK: - 颜色扩展（中性校色炭黑灰阶 + 单一篮球橙主色 + 系统级语义色）
extension Color {
    /// 品牌主色：温润高辨识度篮球橙
    static let brandOrange = Color(red: 0.98, green: 0.55, blue: 0.09)
    static let brandOrangeLight = Color(red: 1.00, green: 0.65, blue: 0.22)
    static let brandOrangeDeep = Color(red: 0.88, green: 0.45, blue: 0.04)

    /// 语义状态色（Apple 系统级柔和度，避免刺眼荧光）
    static let brandRed = Color(red: 1.00, green: 0.27, blue: 0.23)
    static let neonGreen = Color(red: 0.19, green: 0.82, blue: 0.35)
    static let neonBlue = Color(red: 0.22, green: 0.61, blue: 1.00)
    static let neonPurple = Color(red: 0.55, green: 0.42, blue: 0.98)

    /// 三级中性炭黑表面（去蓝偏中性，凸显视频画面与按钮层次）
    static let darkBg = Color(red: 0.047, green: 0.051, blue: 0.063)       // #0C0D10
    static let panelBg = Color(red: 0.078, green: 0.086, blue: 0.102)      // #14161A
    static let elevatedBg = Color(red: 0.114, green: 0.122, blue: 0.145)   // #1D1F25
    static let panelGlow = Color.white.opacity(0.04)
    static let uiFog = Color(red: 0.72, green: 0.75, blue: 0.80).opacity(0.18)
    static let uiStroke = Color.white.opacity(0.09)
}

// MARK: - UI 修饰符
struct GlassCardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.elevatedBg.opacity(0.92), Color.panelBg.opacity(0.88)],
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
