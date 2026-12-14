//
//  AppButtonStyle.swift
//  HighlightMoment
//
//  统一 macOS Pro 级按钮体系：Primary / Secondary / Tinted / Ghost / Destructive
//  统一 8pt 连续圆角 + 顶部 1px 微光边缘 + 悬停微提亮 + 按压弹性回弹
//

import SwiftUI
#if os(macOS)
import AppKit
#endif

enum AppButtonVariant: Equatable {
    /// 主动作：细腻微立体橙色渐变 + 顶部 1px 高光边
    case primary
    /// 常规动作：中性炭灰底 + 顶部 1px 细高光边
    case secondary
    /// 轻强调：柔和轻橙底 + 细腻橙色微光边（如机位指南、功能引导）
    case tinted
    /// 辅助/取消：默认透明，悬停浮现轻炭灰底与细边
    case ghost
    /// 危险操作：柔和红底 + 细腻红边
    case destructive
}

enum AppButtonSize: Equatable {
    case compact
    case regular
    case large

    var horizontalPadding: CGFloat {
        switch self {
        case .compact: return 11
        case .regular: return 14
        case .large: return 18
        }
    }

    var minHeight: CGFloat {
        switch self {
        case .compact: return 28
        case .regular: return 34
        case .large: return 40
        }
    }

    var fontSize: CGFloat {
        switch self {
        case .compact: return 12
        case .regular: return 13
        case .large: return 13.5
        }
    }
}

struct AppButtonStyle: ButtonStyle {
    static let cornerRadius: CGFloat = 8

    let variant: AppButtonVariant
    let size: AppButtonSize
    let expandsHorizontally: Bool

    init(
        variant: AppButtonVariant,
        size: AppButtonSize = .regular,
        expandsHorizontally: Bool = false
    ) {
        self.variant = variant
        self.size = size
        self.expandsHorizontally = expandsHorizontally
    }

    func makeBody(configuration: Configuration) -> some View {
        AppButtonBody(
            configuration: configuration,
            variant: variant,
            size: size,
            expandsHorizontally: expandsHorizontally
        )
    }
}

private struct AppButtonBody: View {
    @Environment(\.isEnabled) private var isEnabled
    @ObservedObject private var theme = ThemeManager.shared
    @State private var isHovering = false

    let configuration: ButtonStyle.Configuration
    let variant: AppButtonVariant
    let size: AppButtonSize
    let expandsHorizontally: Bool

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: AppButtonStyle.cornerRadius, style: .continuous)
    }

    var body: some View {
        configuration.label
            .font(.system(size: size.fontSize, weight: variant == .primary ? .semibold : .medium))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, size.horizontalPadding)
            .frame(minHeight: size.minHeight)
            .frame(maxWidth: expandsHorizontally ? .infinity : nil)
            .background(backgroundView)
            .clipShape(shape)
            .overlay(borderOverlay)
            .shadow(color: shadowColor, radius: shadowRadius, x: 0, y: shadowY)
            .contentShape(shape)
            .focusEffectDisabled()
            .scaleEffect(configuration.isPressed && isEnabled ? 0.97 : 1.0)
            .opacity(isEnabled ? (configuration.isPressed ? 0.90 : 1.0) : 0.45)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.14), value: isHovering)
            .onHover { hovering in
                isHovering = hovering
                #if os(macOS)
                if hovering && isEnabled {
                    NSCursor.pointingHand.push()
                } else {
                    NSCursor.pop()
                }
                #endif
            }
            .onDisappear {
                #if os(macOS)
                if isHovering {
                    isHovering = false
                    NSCursor.pop()
                }
                #endif
            }
    }

    private var foregroundColor: Color {
        switch variant {
        case .primary:
            return .white
        case .secondary:
            return isHovering ? .white : .white.opacity(0.90)
        case .tinted:
            return isHovering ? .white : .white.opacity(0.94)
        case .ghost:
            return isHovering ? .white : .white.opacity(0.72)
        case .destructive:
            return isHovering ? .white : Color.brandRed
        }
    }

    @ViewBuilder
    private var backgroundView: some View {
        switch variant {
        case .primary:
            LinearGradient(
                colors: isHovering
                    ? [Color.brandOrangeLight.opacity(1.0), Color.brandOrange]
                    : [Color.brandOrangeLight.opacity(0.92), Color.brandOrangeDeep],
                startPoint: .top,
                endPoint: .bottom
            )
        case .secondary:
            LinearGradient(
                colors: isHovering
                    ? [Color.white.opacity(0.14), Color.white.opacity(0.08)]
                    : [Color.white.opacity(0.10), Color.white.opacity(0.05)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .tinted:
            LinearGradient(
                colors: isHovering
                    ? [Color.brandOrange.opacity(0.24), Color.brandOrange.opacity(0.15)]
                    : [Color.brandOrange.opacity(0.17), Color.brandOrange.opacity(0.10)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .ghost:
            if isHovering {
                Color.white.opacity(0.07)
            } else {
                Color.clear
            }
        case .destructive:
            LinearGradient(
                colors: isHovering
                    ? [Color.brandRed.opacity(0.88), Color.brandRed.opacity(0.72)]
                    : [Color.brandRed.opacity(0.18), Color.brandRed.opacity(0.10)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private var borderOverlay: some View {
        let topColor: Color
        let bottomColor: Color

        switch variant {
        case .primary:
            topColor = Color.white.opacity(isHovering ? 0.42 : 0.32)
            bottomColor = Color.black.opacity(0.24)
        case .secondary:
            topColor = Color.white.opacity(isHovering ? 0.24 : 0.17)
            bottomColor = Color.white.opacity(0.05)
        case .tinted:
            topColor = Color.brandOrange.opacity(isHovering ? 0.58 : 0.44)
            bottomColor = Color.brandOrange.opacity(0.16)
        case .ghost:
            topColor = isHovering ? Color.white.opacity(0.12) : Color.clear
            bottomColor = isHovering ? Color.white.opacity(0.04) : Color.clear
        case .destructive:
            topColor = Color.brandRed.opacity(isHovering ? 0.65 : 0.42)
            bottomColor = Color.brandRed.opacity(0.16)
        }

        return shape.strokeBorder(
            LinearGradient(colors: [topColor, bottomColor], startPoint: .top, endPoint: .bottom),
            lineWidth: 1
        )
    }

    private var shadowColor: Color {
        switch variant {
        case .primary:
            return Color.brandOrange.opacity(isHovering ? 0.30 : 0.20)
        case .secondary, .tinted, .destructive:
            return Color.black.opacity(0.22)
        case .ghost:
            return .clear
        }
    }

    private var shadowRadius: CGFloat {
        variant == .primary ? 8 : 4
    }

    private var shadowY: CGFloat {
        variant == .primary ? 3 : 1.5
    }
}

extension ButtonStyle where Self == AppButtonStyle {
    static func app(
        _ variant: AppButtonVariant,
        size: AppButtonSize = .regular,
        expandsHorizontally: Bool = false
    ) -> AppButtonStyle {
        AppButtonStyle(variant: variant, size: size, expandsHorizontally: expandsHorizontally)
    }
}
