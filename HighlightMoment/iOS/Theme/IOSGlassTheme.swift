#if os(iOS)
//
//  IOSGlassTheme.swift
//  HighlightMoment
//
//  iOS V3 主题橙烟熏玻璃商业化视觉系统（Obsidian #080707 + 主题橙 #FF6B1A 右上环境光 +
//  烟熏暗玻璃卡片 + 纯白胶囊主 CTA + 一级页三栏悬浮烟熏玻璃底栏）
//

import SwiftUI
import UIKit

// MARK: - Appearance Mode

enum IOSAppearanceMode: String, CaseIterable, Identifiable {
    case dark
    case system
    case light

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .system: return nil
        case .light: return .light
        }
    }

    var titleKey: String {
        switch self {
        case .dark: return "ios_appearance_dark"
        case .system: return "ios_appearance_system"
        case .light: return "ios_appearance_light"
        }
    }

    var systemImage: String {
        switch self {
        case .dark: return "moon.fill"
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        }
    }
}

// MARK: - Level-1 Tabs

enum IOSPrimaryTab: String, CaseIterable, Identifiable {
    case home
    case games
    case me

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .home: return "ios_v3_tab_home"
        case .games: return "ios_v3_tab_highlights"
        case .me: return "ios_v3_tab_me"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house"
        case .games: return "film.stack"
        case .me: return "person"
        }
    }
}

// MARK: - Theme-Orange Smoked Glass Design Tokens

enum IOSDesign {
    // 核心曜石黑与主题橙色值（Owner 定稿）
    static let obsidianBg = Color(red: 8.0 / 255.0, green: 7.0 / 255.0, blue: 7.0 / 255.0) // #080707
    static let themeOrange = Color(red: 1.0, green: 107.0 / 255.0, blue: 26.0 / 255.0) // #FF6B1A
    static let themeOrangeWarm = Color(red: 1.0, green: 140.0 / 255.0, blue: 66.0 / 255.0) // #FF8C42
    static let themeOrangeSoftText = Color(red: 1.0, green: 184.0 / 255.0, blue: 120.0 / 255.0) // #FFB878
    static let themeOrangeDeep = Color(red: 214.0 / 255.0, green: 78.0 / 255.0, blue: 12.0 / 255.0) // #D64E0C
    static let themeOrangeUmber = Color(red: 86.0 / 255.0, green: 30.0 / 255.0, blue: 6.0 / 255.0) // #561E06

    // 文字阶梯（暗色烟熏玻璃体系）
    static let textPrimary = Color(red: 248.0 / 255.0, green: 246.0 / 255.0, blue: 244.0 / 255.0) // #F8F6F4
    static let textSecondary = Color(red: 248.0 / 255.0, green: 240.0 / 255.0, blue: 234.0 / 255.0).opacity(0.64)
    static let textTertiary = Color(red: 248.0 / 255.0, green: 240.0 / 255.0, blue: 234.0 / 255.0).opacity(0.40)

    // 烟熏玻璃表面与描边
    static let glassFill = Color.white.opacity(0.06)
    static let glassHighlightFill = Color(red: 1.0, green: 138.0 / 255.0, blue: 66.0 / 255.0).opacity(0.14)
    static let glassBorder = Color.white.opacity(0.14)
    static let glassBorderHighlight = Color(red: 1.0, green: 148.0 / 255.0, blue: 82.0 / 255.0).opacity(0.38)
    static let hairline = Color.white.opacity(0.09)

    // 保留旧语义访问器，兼容子表单与辅助组件
    static func accent(for theme: AppTheme, colorScheme: ColorScheme) -> Color {
        if colorScheme == .dark {
            switch theme {
            case .courtOrange: return themeOrangeWarm
            case .obsidianCyan: return Color(red: 0.22, green: 0.82, blue: 0.98)
            case .royalGold: return Color(red: 0.98, green: 0.78, blue: 0.20)
            case .proMono: return Color(red: 0.92, green: 0.72, blue: 0.44)
            }
        } else {
            switch theme {
            case .courtOrange: return Color(red: 0.80, green: 0.34, blue: 0.00)
            case .obsidianCyan: return Color(red: 0.00, green: 0.45, blue: 0.62)
            case .royalGold: return Color(red: 0.62, green: 0.43, blue: 0.00)
            case .proMono: return Color(red: 0.56, green: 0.38, blue: 0.14)
            }
        }
    }

    static func primaryFill(for theme: AppTheme, colorScheme: ColorScheme) -> Color {
        themeOrange
    }

    static func swatchColor(for theme: AppTheme) -> Color {
        switch theme {
        case .courtOrange: return themeOrange
        case .obsidianCyan: return Color(red: 0.06, green: 0.64, blue: 0.84)
        case .royalGold: return Color(red: 0.86, green: 0.62, blue: 0.06)
        case .proMono: return Color(red: 0.76, green: 0.55, blue: 0.28)
        }
    }

    static var groupedBackground: Color { obsidianBg }
    static var surface: Color { Color(red: 22.0 / 255.0, green: 19.0 / 255.0, blue: 18.0 / 255.0) }
    static var subtleFill: Color { Color.white.opacity(0.08) }
}

// MARK: - Fluid Motion Tokens

enum IOSMotion {
    static let snappy: Animation = .snappy(duration: 0.28, extraBounce: 0.0)
    static let fluid: Animation = .smooth(duration: 0.34, extraBounce: 0.0)
    static let bouncy: Animation = .bouncy(duration: 0.34, extraBounce: 0.08)
    static let microPress: Animation = .snappy(duration: 0.16, extraBounce: 0.0)

    static func adaptive(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.16) : animation
    }
}

// MARK: - Haptics

@MainActor
enum IOSHaptics {
    static func light() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.prepare()
        generator.impactOccurred()
    }

    static func medium() {
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.prepare()
        generator.impactOccurred()
    }

    static func success() {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.success)
    }

    static func warning() {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.warning)
    }
}

// MARK: - Obsidian + Top-Right Sculptural Theme-Orange Ambient Canvas

struct IOSObsidianAmbientCanvas: View {
    let glowIntensity: Double

    init(glowIntensity: Double = 1.0) {
        self.glowIntensity = glowIntensity
    }

    var body: some View {
        ZStack {
            IOSDesign.obsidianBg

            Canvas { ctx, size in
                let w = size.width
                let h = size.height
                guard w > 1, h > 1 else { return }

                let cx = w * 0.90
                let cy = h * 0.07
                let rx = w * 0.92
                let ry = h * 0.48
                let gradient = Gradient(stops: [
                    .init(color: IOSDesign.themeOrange.opacity(0.78 * glowIntensity), location: 0.0),
                    .init(color: IOSDesign.themeOrangeDeep.opacity(0.46 * glowIntensity), location: 0.36),
                    .init(color: IOSDesign.themeOrangeUmber.opacity(0.19 * glowIntensity), location: 0.64),
                    .init(color: Color.clear, location: 0.88)
                ])

                ctx.drawLayer { layer in
                    layer.translateBy(x: cx, y: cy)
                    layer.scaleBy(x: 1.0, y: ry / max(rx, 1.0))
                    let drawExtent = rx * 1.5
                    layer.fill(
                        Path(CGRect(x: -drawExtent, y: -drawExtent, width: drawExtent * 2, height: drawExtent * 2)),
                        with: .radialGradient(
                            gradient,
                            center: .zero,
                            startRadius: 0,
                            endRadius: rx
                        )
                    )
                }
            }
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Smoked Dark Glass Card Container

struct IOSSmokedGlassCard<Content: View>: View {
    let cornerRadius: CGFloat
    let padding: CGFloat
    let highlighted: Bool
    private let content: Content

    init(
        cornerRadius: CGFloat = 18,
        padding: CGFloat = 14,
        highlighted: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.highlighted = highlighted
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        content
            .padding(padding)
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                        .environment(\.colorScheme, .dark)
                    shape.fill(highlighted ? IOSDesign.glassHighlightFill : IOSDesign.glassFill)
                    shape.fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.08), Color.clear],
                            startPoint: .top,
                            endPoint: UnitPoint(x: 0.5, y: 0.28)
                        )
                    )
                }
            }
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(
                    highlighted ? IOSDesign.glassBorderHighlight : IOSDesign.glassBorder,
                    lineWidth: 1
                )
            )
    }
}

/// 兼容别名：让现有局部引用直接升级至烟熏玻璃表面
struct IOSSurfaceCard<Content: View>: View {
    let cornerRadius: CGFloat
    let padding: CGFloat
    private let content: Content

    init(
        cornerRadius: CGFloat = 18,
        padding: CGFloat = 14,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        IOSSmokedGlassCard(cornerRadius: cornerRadius, padding: padding) {
            content
        }
    }
}

// MARK: - Brand Wordmark

struct IOSBrandWordmark: View {
    let text: String

    init(_ text: String = "HIGHLIGHT") {
        self.text = text
    }

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(IOSDesign.themeOrange)
                .frame(width: 7, height: 7)
                .shadow(color: IOSDesign.themeOrange.opacity(0.85), radius: 5, x: 0, y: 0)

            Text(text)
                .font(.system(size: 12, weight: .bold))
                .tracking(2.8)
                .foregroundStyle(Color.white.opacity(0.94))
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Circular Smoked-Glass Icon Button (>= 44x44pt Hit Target)

struct IOSGlassCircleButton: View {
    let systemImage: String
    let accessibilityLabelText: String
    let visualDiameter: CGFloat
    let action: () -> Void

    init(
        systemImage: String,
        accessibilityLabel: String,
        visualDiameter: CGFloat = 36,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.accessibilityLabelText = accessibilityLabel
        self.visualDiameter = visualDiameter
        self.action = action
    }

    var body: some View {
        Button {
            IOSHaptics.light()
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: visualDiameter, height: visualDiameter)
                .background {
                    Circle()
                        .fill(.ultraThinMaterial)
                        .environment(\.colorScheme, .dark)
                    Circle()
                        .fill(Color.white.opacity(0.10))
                }
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                )
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(accessibilityLabelText))
    }
}

// MARK: - Restrained Status Pill

struct IOSStatusPill: View {
    let text: String
    let systemImage: String?
    let tint: Color

    init(_ text: String, systemImage: String? = nil, tint: Color = IOSDesign.themeOrangeWarm) {
        self.text = text
        self.systemImage = systemImage
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(tint.opacity(0.18), in: Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(tint.opacity(0.35), lineWidth: 0.75)
        )
    }
}

// MARK: - Pure White Pill Primary CTA & Smoked-Glass Secondary Buttons

enum IOSActionButtonVariant: Equatable {
    case primary
    case secondary
    case tinted(Color)
    case destructive
}

struct IOSActionButtonStyle: ButtonStyle {
    let variant: IOSActionButtonVariant
    let compact: Bool
    let expandsHorizontally: Bool
    let haptic: Bool

    init(
        variant: IOSActionButtonVariant,
        compact: Bool = false,
        expandsHorizontally: Bool = false,
        haptic: Bool = true
    ) {
        self.variant = variant
        self.compact = compact
        self.expandsHorizontally = expandsHorizontally
        self.haptic = haptic
    }

    func makeBody(configuration: Configuration) -> some View {
        IOSActionButtonBody(
            configuration: configuration,
            variant: variant,
            compact: compact,
            expandsHorizontally: expandsHorizontally,
            haptic: haptic
        )
    }
}

extension ButtonStyle where Self == IOSActionButtonStyle {
    static func iosAction(
        _ variant: IOSActionButtonVariant,
        compact: Bool = false,
        expandsHorizontally: Bool = false,
        haptic: Bool = true
    ) -> IOSActionButtonStyle {
        IOSActionButtonStyle(
            variant: variant,
            compact: compact,
            expandsHorizontally: expandsHorizontally,
            haptic: haptic
        )
    }
}

private struct IOSActionButtonBody: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let configuration: ButtonStyle.Configuration
    let variant: IOSActionButtonVariant
    let compact: Bool
    let expandsHorizontally: Bool
    let haptic: Bool

    private var minHeight: CGFloat {
        compact ? 42 : 49
    }

    var body: some View {
        let isPressed = configuration.isPressed && isEnabled

        configuration.label
            .font((compact ? Font.subheadline : Font.system(size: 15.5)).weight(.bold))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, compact ? 16 : 20)
            .frame(minWidth: 44, minHeight: minHeight)
            .frame(maxWidth: expandsHorizontally ? .infinity : nil)
            .background(backgroundView(isPressed: isPressed))
            .clipShape(Capsule(style: .continuous))
            .overlay(borderOverlay)
            .shadow(
                color: variant == .primary ? Color.black.opacity(0.38) : .clear,
                radius: variant == .primary ? 14 : 0,
                x: 0,
                y: variant == .primary ? 6 : 0
            )
            .contentShape(Capsule(style: .continuous))
            .scaleEffect(reduceMotion ? 1.0 : (isPressed ? 0.97 : 1.0))
            .opacity(isEnabled ? (isPressed ? 0.90 : 1.0) : 0.42)
            .animation(
                IOSMotion.adaptive(IOSMotion.microPress, reduceMotion: reduceMotion),
                value: isPressed
            )
            .onChange(of: configuration.isPressed) { _, pressed in
                guard pressed, haptic, isEnabled else { return }
                switch variant {
                case .primary, .destructive:
                    IOSHaptics.medium()
                case .secondary, .tinted:
                    IOSHaptics.light()
                }
            }
    }

    private var foregroundColor: Color {
        switch variant {
        case .primary:
            return Color(red: 11.0 / 255.0, green: 10.0 / 255.0, blue: 10.0 / 255.0) // #0B0A0A
        case .secondary:
            return IOSDesign.textPrimary
        case .tinted(let tint):
            return tint == IOSDesign.themeOrange ? IOSDesign.themeOrangeSoftText : tint
        case .destructive:
            return Color(red: 1.0, green: 0.42, blue: 0.39)
        }
    }

    @ViewBuilder
    private func backgroundView(isPressed: Bool) -> some View {
        switch variant {
        case .primary:
            Color.white
        case .secondary:
            ZStack {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(isPressed ? 0.13 : 0.07))
            }
        case .tinted(let tint):
            ZStack {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
                Capsule(style: .continuous)
                    .fill(tint.opacity(isPressed ? 0.28 : 0.20))
            }
        case .destructive:
            ZStack {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
                Capsule(style: .continuous)
                    .fill(Color(uiColor: .systemRed).opacity(isPressed ? 0.24 : 0.16))
            }
        }
    }

    @ViewBuilder
    private var borderOverlay: some View {
        switch variant {
        case .primary:
            EmptyView()
        case .secondary:
            Capsule(style: .continuous)
                .strokeBorder(IOSDesign.glassBorder, lineWidth: 1)
        case .tinted(let tint):
            Capsule(style: .continuous)
                .strokeBorder(tint.opacity(0.45), lineWidth: 1)
        case .destructive:
            Capsule(style: .continuous)
                .strokeBorder(Color(uiColor: .systemRed).opacity(0.38), lineWidth: 1)
        }
    }
}

// MARK: - Floating Smoked-Glass 3-Tab Dock (Level-1 Pages ONLY)

struct IOSFloatingTabDock: View {
    @Binding var selection: IOSPrimaryTab
    @ObservedObject private var localization = LocalizationManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = localization.currentLanguage

        HStack(spacing: 4) {
            ForEach(IOSPrimaryTab.allCases) { tab in
                let isSelected = selection == tab
                Button {
                    guard selection != tab else { return }
                    IOSHaptics.light()
                    withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                        selection = tab
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 19, weight: isSelected ? .medium : .regular))
                        Text(IOSLocalization.t(tab.titleKey))
                            .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? IOSDesign.themeOrangeWarm : IOSDesign.textTertiary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(IOSLocalization.t(tab.titleKey)))
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 60)
        .background {
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .environment(\.colorScheme, .dark)
            Capsule(style: .continuous)
                .fill(Color.white.opacity(0.065))
            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.10), Color.clear],
                        startPoint: .top,
                        endPoint: .center
                    )
                )
        }
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(IOSDesign.glassBorder, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.48), radius: 18, x: 0, y: 10)
        .padding(.horizontal, 18)
        .padding(.bottom, 6)
    }
}

// MARK: - Custom HighlightMoment Hoop Emblem Vector

struct IOSHoopBrandMark: View {
    let size: CGFloat

    init(size: CGFloat = 54) {
        self.size = size
    }

    var body: some View {
        Canvas { ctx, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 64.0
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
                CGRect(x: x * s, y: y * s, width: w * s, height: h * s)
            }

            // 篮板
            let boardPath = Path(roundedRect: rect(10, 10, 44, 28), cornerRadius: 4 * s)
            ctx.fill(boardPath, with: .color(.white.opacity(0.06)))
            ctx.stroke(boardPath, with: .color(.white.opacity(0.90)), lineWidth: 2.3 * s)

            // 篮筐内框
            let innerPath = Path(roundedRect: rect(23, 21, 18, 12), cornerRadius: 1.5 * s)
            ctx.stroke(innerPath, with: .color(IOSDesign.themeOrangeSoftText), lineWidth: 1.9 * s)

            // 橙色篮圈
            var rimPath = Path()
            rimPath.move(to: pt(22, 35))
            rimPath.addLine(to: pt(42, 35))
            ctx.stroke(
                rimPath,
                with: .color(IOSDesign.themeOrange),
                style: StrokeStyle(lineWidth: 3.4 * s, lineCap: .round)
            )

            // 球网
            var netPath = Path()
            netPath.move(to: pt(25, 36)); netPath.addLine(to: pt(27, 52))
            netPath.move(to: pt(32, 36)); netPath.addLine(to: pt(32, 53))
            netPath.move(to: pt(39, 36)); netPath.addLine(to: pt(37, 52))
            netPath.move(to: pt(26, 44)); netPath.addLine(to: pt(38, 44))
            ctx.stroke(
                netPath,
                with: .color(.white.opacity(0.65)),
                style: StrokeStyle(lineWidth: 1.4 * s, lineCap: .round)
            )

            // 飞入篮筐的篮球
            let ballRect = rect(30.5, 16.5, 15, 15)
            let ballPath = Path(ellipseIn: ballRect)
            ctx.fill(ballPath, with: .color(IOSDesign.themeOrange))
            ctx.stroke(ballPath, with: .color(.white), lineWidth: 1.2 * s)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
#endif
