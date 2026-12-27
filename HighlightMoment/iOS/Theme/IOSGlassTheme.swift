#if os(iOS)
//
//  IOSGlassTheme.swift
//  HighlightMoment
//
//  iOS V1 玻璃态视觉令牌、流体弹簧动效、触觉反馈与浮层 Tab 栏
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
        case .dark: return "moon.stars.fill"
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        }
    }
}

// MARK: - Fluid Motion Tokens

enum IOSMotion {
    static let snappy: Animation = .spring(response: 0.30, dampingFraction: 0.88)
    static let fluid: Animation = .spring(response: 0.40, dampingFraction: 1.0)
    static let bouncy: Animation = .spring(response: 0.38, dampingFraction: 0.78)
    static let microPress: Animation = .spring(response: 0.20, dampingFraction: 0.76)

    static func adaptive(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.18) : animation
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

// MARK: - Adaptive Glass Background

struct IOSGlassBackground: View {
    @ObservedObject private var theme = ThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let palette = theme.palette
        let isDark = colorScheme == .dark

        ZStack {
            if isDark {
                LinearGradient(
                    colors: [palette.darkBg, palette.panelBg],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            } else {
                LinearGradient(
                    colors: [
                        Color(.systemGroupedBackground),
                        Color(.secondarySystemGroupedBackground)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }

            if !reduceTransparency {
                GeometryReader { proxy in
                    let span = max(proxy.size.width, proxy.size.height)
                    ZStack {
                        RadialGradient(
                            colors: [
                                palette.ambientGlow.opacity(isDark ? 0.16 : 0.08),
                                palette.ambientGlow.opacity(isDark ? 0.05 : 0.02),
                                Color.clear
                            ],
                            center: UnitPoint(x: 0.84, y: 0.10),
                            startRadius: 16,
                            endRadius: span * 0.65
                        )

                        RadialGradient(
                            colors: [
                                palette.accentLight.opacity(isDark ? 0.08 : 0.04),
                                Color.clear
                            ],
                            center: UnitPoint(x: 0.18, y: 0.86),
                            startRadius: 12,
                            endRadius: span * 0.55
                        )
                    }
                    .animation(
                        IOSMotion.adaptive(.easeInOut(duration: 0.35), reduceMotion: reduceMotion),
                        value: theme.currentTheme
                    )
                }
            }

            CourtBlueprintWatermark(
                tint: isDark ? palette.accentLight : palette.accentDeep,
                opacity: watermarkOpacity(isDark: isDark)
            )
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
    }

    private func watermarkOpacity(isDark: Bool) -> Double {
        if reduceTransparency {
            return isDark ? 0.032 : 0.028
        }
        return isDark ? 0.055 : 0.042
    }
}

// MARK: - Glass Card Container

struct IOSGlassCard<Content: View>: View {
    @ObservedObject private var theme = ThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let cornerRadius: CGFloat
    let padding: CGFloat
    let isHighlighted: Bool
    private let content: Content

    init(
        cornerRadius: CGFloat = 20,
        padding: CGFloat = 16,
        isHighlighted: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.isHighlighted = isHighlighted
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isDark = colorScheme == .dark
        let palette = theme.palette

        content
            .padding(padding)
            .background(cardBackground(shape: shape, isDark: isDark, palette: palette))
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: borderColors(isDark: isDark, palette: palette),
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
            )
            .shadow(
                color: Color.black.opacity(shadowOpacity(isDark: isDark)),
                radius: isHighlighted ? 18 : 12,
                x: 0,
                y: isHighlighted ? 8 : 5
            )
    }

    @ViewBuilder
    private func cardBackground(
        shape: RoundedRectangle,
        isDark: Bool,
        palette: ThemePalette
    ) -> some View {
        if reduceTransparency {
            shape.fill(
                isDark
                    ? (isHighlighted ? palette.elevatedBg : palette.panelBg)
                    : Color(.secondarySystemGroupedBackground)
            )
        } else if isDark {
            ZStack {
                shape.fill(isHighlighted ? .thinMaterial : .ultraThinMaterial)
                shape.fill(
                    LinearGradient(
                        colors: [
                            palette.elevatedBg.opacity(isHighlighted ? 0.64 : 0.60),
                            palette.panelBg.opacity(isHighlighted ? 0.72 : 0.68)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                if isHighlighted {
                    shape.fill(
                        LinearGradient(
                            colors: [palette.accent.opacity(0.14), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            }
        } else {
            ZStack {
                shape.fill(isHighlighted ? .thinMaterial : .regularMaterial)
                shape.fill(Color.white.opacity(isHighlighted ? 0.36 : 0.44))
                if isHighlighted {
                    shape.fill(
                        LinearGradient(
                            colors: [palette.accent.opacity(0.10), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            }
        }
    }

    private func borderColors(isDark: Bool, palette: ThemePalette) -> [Color] {
        if isDark {
            let top = isHighlighted
                ? palette.accentLight.opacity(0.45)
                : Color.white.opacity(0.22)
            let bottom = isHighlighted
                ? palette.accent.opacity(0.14)
                : Color.white.opacity(0.05)
            return [top, bottom]
        } else {
            let top = Color.white.opacity(0.76)
            let bottom = isHighlighted
                ? palette.accent.opacity(0.28)
                : Color.black.opacity(0.08)
            return [top, bottom]
        }
    }

    private func shadowOpacity(isDark: Bool) -> Double {
        if isDark {
            return isHighlighted ? 0.42 : 0.34
        }
        return isHighlighted ? 0.11 : 0.06
    }
}

// MARK: - Translucent Pill Badge

struct IOSGlassBadge: View {
    @ObservedObject private var theme = ThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let text: String
    let systemImage: String?
    let tint: Color?

    init(_ text: String, systemImage: String? = nil, tint: Color? = nil) {
        self.text = text
        self.systemImage = systemImage
        self.tint = tint
    }

    var body: some View {
        let resolvedTint = tint ?? theme.palette.accent
        let isDark = colorScheme == .dark

        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(isDark ? resolvedTint.opacity(0.96) : resolvedTint)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Group {
                if reduceTransparency {
                    Capsule(style: .continuous)
                        .fill(
                            isDark
                                ? resolvedTint.opacity(0.22)
                                : resolvedTint.opacity(0.14)
                        )
                } else {
                    ZStack {
                        Capsule(style: .continuous)
                            .fill(.ultraThinMaterial)
                        Capsule(style: .continuous)
                            .fill(resolvedTint.opacity(isDark ? 0.16 : 0.11))
                    }
                }
            }
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            resolvedTint.opacity(isDark ? 0.46 : 0.36),
                            resolvedTint.opacity(isDark ? 0.14 : 0.16)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
    }
}

// MARK: - Glass Button Style

enum IOSGlassButtonVariant: Equatable {
    case primary
    case secondary
    case tinted(Color)
    case ghost
    case destructive
}

struct IOSGlassButtonStyle: ButtonStyle {
    let variant: IOSGlassButtonVariant
    let compact: Bool
    let expandsHorizontally: Bool
    let haptic: Bool

    init(
        variant: IOSGlassButtonVariant,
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
        IOSGlassButtonBody(
            configuration: configuration,
            variant: variant,
            compact: compact,
            expandsHorizontally: expandsHorizontally,
            haptic: haptic
        )
    }
}

extension ButtonStyle where Self == IOSGlassButtonStyle {
    static func iosGlass(
        _ variant: IOSGlassButtonVariant,
        compact: Bool = false,
        expandsHorizontally: Bool = false,
        haptic: Bool = true
    ) -> IOSGlassButtonStyle {
        IOSGlassButtonStyle(
            variant: variant,
            compact: compact,
            expandsHorizontally: expandsHorizontally,
            haptic: haptic
        )
    }
}

private struct IOSGlassButtonBody: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ObservedObject private var theme = ThemeManager.shared

    let configuration: ButtonStyle.Configuration
    let variant: IOSGlassButtonVariant
    let compact: Bool
    let expandsHorizontally: Bool
    let haptic: Bool

    private var cornerRadius: CGFloat {
        compact ? 12 : 14
    }

    private var minHeight: CGFloat {
        compact ? 44 : 48
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    var body: some View {
        let isDark = colorScheme == .dark
        let palette = theme.palette
        let isPressed = configuration.isPressed && isEnabled

        configuration.label
            .font((compact ? Font.subheadline : Font.callout).weight(variant == .primary ? .semibold : .medium))
            .foregroundStyle(foregroundColor(isDark: isDark, palette: palette))
            .padding(.horizontal, compact ? 14 : 18)
            .padding(.vertical, compact ? 10 : 12)
            .frame(minWidth: 44, minHeight: minHeight)
            .frame(maxWidth: expandsHorizontally ? .infinity : nil)
            .background(backgroundView(isDark: isDark, palette: palette, isPressed: isPressed))
            .clipShape(shape)
            .overlay(borderOverlay(isDark: isDark, palette: palette))
            .shadow(
                color: shadowColor(isDark: isDark, palette: palette),
                radius: variant == .primary ? 10 : 5,
                x: 0,
                y: variant == .primary ? 4 : 2
            )
            .contentShape(shape)
            .scaleEffect(reduceMotion ? 1.0 : (isPressed ? 0.97 : 1.0))
            .opacity(isEnabled ? (isPressed ? 0.88 : 1.0) : 0.45)
            .animation(
                IOSMotion.adaptive(IOSMotion.microPress, reduceMotion: reduceMotion),
                value: isPressed
            )
            .onChange(of: configuration.isPressed) { _, pressed in
                guard pressed, haptic, isEnabled else { return }
                switch variant {
                case .primary, .destructive:
                    IOSHaptics.medium()
                case .secondary, .tinted, .ghost:
                    IOSHaptics.light()
                }
            }
    }

    private func foregroundColor(isDark: Bool, palette: ThemePalette) -> Color {
        switch variant {
        case .primary:
            return .white
        case .secondary:
            return isDark ? .white.opacity(0.92) : .primary
        case .tinted(let tint):
            return isDark ? .white.opacity(0.96) : tint
        case .ghost:
            return isDark ? .white.opacity(0.80) : .primary.opacity(0.82)
        case .destructive:
            return isDark ? Color(red: 1.0, green: 0.45, blue: 0.42) : Color.brandRed
        }
    }

    @ViewBuilder
    private func backgroundView(
        isDark: Bool,
        palette: ThemePalette,
        isPressed: Bool
    ) -> some View {
        switch variant {
        case .primary:
            LinearGradient(
                colors: isPressed
                    ? [palette.accent, palette.accentDeep]
                    : [palette.accentLight, palette.accentDeep],
                startPoint: .top,
                endPoint: .bottom
            )
        case .secondary:
            if reduceTransparency {
                shape.fill(isDark ? palette.elevatedBg : Color(.secondarySystemFill))
            } else {
                ZStack {
                    shape.fill(isDark ? .ultraThinMaterial : .regularMaterial)
                    shape.fill(
                        isDark
                            ? Color.white.opacity(isPressed ? 0.14 : 0.08)
                            : Color.white.opacity(isPressed ? 0.68 : 0.52)
                    )
                }
            }
        case .tinted(let tint):
            if reduceTransparency {
                shape.fill(tint.opacity(isDark ? 0.24 : 0.15))
            } else {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(tint.opacity(isDark ? (isPressed ? 0.28 : 0.18) : (isPressed ? 0.18 : 0.12)))
                }
            }
        case .ghost:
            if isPressed {
                shape.fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
            } else {
                Color.clear
            }
        case .destructive:
            if reduceTransparency {
                shape.fill(Color.brandRed.opacity(isDark ? 0.22 : 0.12))
            } else {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(Color.brandRed.opacity(isDark ? (isPressed ? 0.26 : 0.16) : (isPressed ? 0.18 : 0.11)))
                }
            }
        }
    }

    private func borderOverlay(isDark: Bool, palette: ThemePalette) -> some View {
        let top: Color
        let bottom: Color

        switch variant {
        case .primary:
            top = Color.white.opacity(0.38)
            bottom = Color.black.opacity(0.22)
        case .secondary:
            top = isDark ? Color.white.opacity(0.22) : Color.white.opacity(0.75)
            bottom = isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.08)
        case .tinted(let tint):
            top = tint.opacity(isDark ? 0.52 : 0.38)
            bottom = tint.opacity(0.14)
        case .ghost:
            top = .clear
            bottom = .clear
        case .destructive:
            top = Color.brandRed.opacity(0.45)
            bottom = Color.brandRed.opacity(0.15)
        }

        return shape.strokeBorder(
            LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom),
            lineWidth: 1
        )
    }

    private func shadowColor(isDark: Bool, palette: ThemePalette) -> Color {
        switch variant {
        case .primary:
            return palette.accent.opacity(isDark ? 0.28 : 0.22)
        case .secondary, .tinted, .destructive:
            return Color.black.opacity(isDark ? 0.24 : 0.08)
        case .ghost:
            return .clear
        }
    }
}

// MARK: - Tab Navigation & Floating Dock

enum IOSTab: String, CaseIterable, Identifiable {
    case studio
    case library
    case settings

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .studio: return "ios_tab_studio"
        case .library: return "ios_tab_library"
        case .settings: return "ios_tab_settings"
        }
    }

    var systemImage: String {
        switch self {
        case .studio: return "basketball.fill"
        case .library: return "film.stack.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

struct IOSFloatingTabBar: View {
    @Binding var selection: IOSTab

    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var localization = LocalizationManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Namespace private var tabNamespace

    var body: some View {
        let isDark = colorScheme == .dark
        let palette = theme.palette
        // 引用 currentLanguage 以确保语言切换时即时刷新标签文案
        let _ = localization.currentLanguage

        HStack(spacing: 6) {
            ForEach(IOSTab.allCases) { tab in
                tabButton(for: tab, isDark: isDark, palette: palette)
            }
        }
        .padding(6)
        .background(dockBackground(isDark: isDark, palette: palette))
        .clipShape(Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: isDark
                            ? [Color.white.opacity(0.24), Color.white.opacity(0.06)]
                            : [Color.white.opacity(0.82), Color.black.opacity(0.09)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
        .shadow(
            color: Color.black.opacity(isDark ? 0.45 : 0.14),
            radius: 18,
            x: 0,
            y: 8
        )
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
    }

    private func tabButton(
        for tab: IOSTab,
        isDark: Bool,
        palette: ThemePalette
    ) -> some View {
        let isSelected = selection == tab
        let title = IOSLocalization.t(tab.titleKey)

        return Button {
            guard selection != tab else { return }
            IOSHaptics.light()
            withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                selection = tab
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 17, weight: isSelected ? .semibold : .medium))
                    .symbolEffect(.bounce, value: isSelected && !reduceMotion)
                Text(title)
                    .font(.caption2.weight(isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(tabForeground(isSelected: isSelected, isDark: isDark, palette: palette))
            .frame(maxWidth: .infinity)
            .frame(minHeight: 48)
            .padding(.horizontal, 8)
            .background {
                if isSelected {
                    selectedPill(isDark: isDark, palette: palette)
                        .matchedGeometryEffect(id: "activeTabPill", in: tabNamespace)
                }
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func tabForeground(
        isSelected: Bool,
        isDark: Bool,
        palette: ThemePalette
    ) -> Color {
        if isSelected {
            return isDark ? .white : palette.accentDeep
        }
        return isDark ? .white.opacity(0.62) : .secondary
    }

    @ViewBuilder
    private func selectedPill(isDark: Bool, palette: ThemePalette) -> some View {
        Capsule(style: .continuous)
            .fill(
                LinearGradient(
                    colors: isDark
                        ? [palette.accent.opacity(0.32), palette.accentDeep.opacity(0.20)]
                        : [palette.accent.opacity(0.18), palette.accent.opacity(0.10)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        palette.accentLight.opacity(isDark ? 0.42 : 0.30),
                        lineWidth: 1
                    )
            )
    }

    @ViewBuilder
    private func dockBackground(isDark: Bool, palette: ThemePalette) -> some View {
        if reduceTransparency {
            Capsule(style: .continuous)
                .fill(isDark ? palette.elevatedBg : Color(.secondarySystemGroupedBackground))
        } else {
            ZStack {
                Capsule(style: .continuous)
                    .fill(isDark ? .ultraThinMaterial : .regularMaterial)
                Capsule(style: .continuous)
                    .fill(
                        isDark
                            ? palette.panelBg.opacity(0.68)
                            : Color.white.opacity(0.55)
                    )
            }
        }
    }
}
#endif
