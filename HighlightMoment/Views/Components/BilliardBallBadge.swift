//
//  BilliardBallBadge.swift
//  HighlightMoment
//
//  经典美式桌球全员序号徽章：
//  0 实色青蓝球，1–8 实色球（黄/蓝/红/紫/橙/绿/酒红/黑八），9+ 经典彩条花球（白底 + 居中彩条）
//

import SwiftUI

struct BilliardBallBadge: View {
    let number: Int?
    var isSelected: Bool = false
    var diameter: CGFloat = 21

    var body: some View {
        if let number, number >= 0 {
            let isStriped = number >= 9
            let baseColor = Self.ballColor(for: number)
            let isTwoDigits = number >= 10

            ZStack {
                if isStriped {
                    // 9–15+ 花球：珍珠白球底 + 居中对应彩条带
                    Circle()
                        .fill(Color(red: 0.94, green: 0.94, blue: 0.96))
                    Rectangle()
                        .fill(baseColor)
                        .frame(height: diameter * 0.58)
                        .clipShape(Circle())
                } else {
                    Circle()
                        .fill(baseColor)
                }

                // 球体光泽与立体阴影（左上微高光 → 右下沉稳暗部）
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color.white.opacity(number == 8 ? 0.30 : 0.42),
                                Color.clear,
                                Color.black.opacity(0.36)
                            ],
                            center: UnitPoint(x: 0.30, y: 0.25),
                            startRadius: 0.5,
                            endRadius: diameter * 0.72
                        )
                    )

                // 中央白色数字圆心
                Circle()
                    .fill(Color.white.opacity(0.95))
                    .frame(
                        width: diameter * (isTwoDigits ? 0.62 : 0.54),
                        height: diameter * (isTwoDigits ? 0.62 : 0.54)
                    )
                    .shadow(color: .black.opacity(0.18), radius: 0.5, y: 0.5)

                Text("\(number)")
                    .font(.system(size: diameter * (isTwoDigits ? 0.38 : 0.44), weight: .heavy, design: .rounded))
                    .foregroundColor(Color(red: 0.08, green: 0.09, blue: 0.11))
                    .monospacedDigit()
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
            }
            .frame(width: diameter, height: diameter)
            .clipShape(Circle())
            .overlay(
                Circle()
                    .strokeBorder(
                        isSelected
                            ? Color.white.opacity(0.85)
                            : (number == 8 ? Color.white.opacity(0.32) : Color.black.opacity(0.28)),
                        lineWidth: isSelected ? 1.4 : 0.8
                    )
            )
            .shadow(
                color: isSelected ? baseColor.opacity(0.55) : Color.black.opacity(0.35),
                radius: isSelected ? 4 : 2,
                y: 1
            )
        } else {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.10))
                Text("·")
                    .font(.system(size: diameter * 0.44, weight: .semibold, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            .frame(width: diameter, height: diameter)
        }
    }

    /// 美式台球 0–15 配色（0 实色青蓝，1–8 实色，9–15 及以上按 1–7 色序循环条纹花球）
    static func ballColor(for number: Int) -> Color {
        if number == 0 {
            return Color(red: 0.06, green: 0.72, blue: 0.84) // 0 青蓝
        }
        let index: Int
        if number == 8 {
            index = 8
        } else {
            index = ((number - 1) % 7) + 1
        }
        switch index {
        case 1: return Color(red: 0.96, green: 0.77, blue: 0.05) // 1 / 9 黄
        case 2: return Color(red: 0.12, green: 0.45, blue: 0.92) // 2 / 10 蓝
        case 3: return Color(red: 0.90, green: 0.22, blue: 0.21) // 3 / 11 红
        case 4: return Color(red: 0.49, green: 0.25, blue: 0.89) // 4 / 12 紫
        case 5: return Color(red: 0.98, green: 0.52, blue: 0.08) // 5 / 13 橙
        case 6: return Color(red: 0.13, green: 0.64, blue: 0.40) // 6 / 14 绿
        case 7: return Color(red: 0.64, green: 0.16, blue: 0.19) // 7 / 15 酒红
        case 8: return Color(red: 0.11, green: 0.12, blue: 0.14) // 8 黑八
        default: return Color.secondary
        }
    }
}
