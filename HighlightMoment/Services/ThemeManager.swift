//
//  ThemeManager.swift
//  HighlightMoment
//
//  多套深色主题管理（球馆炽橙 / 夜场电青 / 紫金王朝 / 静谧黑棚）+ 首页字符矩阵开关
//

import SwiftUI

enum AppTheme: String, CaseIterable, Identifiable {
    case courtOrange
    case obsidianCyan
    case royalGold
    case proMono

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .courtOrange: return "theme_court_orange"
        case .obsidianCyan: return "theme_obsidian_cyan"
        case .royalGold: return "theme_royal_gold"
        case .proMono: return "theme_pro_mono"
        }
    }

    var subtitleKey: String {
        switch self {
        case .courtOrange: return "theme_court_orange_desc"
        case .obsidianCyan: return "theme_obsidian_cyan_desc"
        case .royalGold: return "theme_royal_gold_desc"
        case .proMono: return "theme_pro_mono_desc"
        }
    }

    var palette: ThemePalette {
        switch self {
        case .courtOrange:
            return ThemePalette(
                accent: Color(red: 0.98, green: 0.55, blue: 0.09),
                accentLight: Color(red: 1.00, green: 0.65, blue: 0.22),
                accentDeep: Color(red: 0.88, green: 0.45, blue: 0.04),
                accentPeak: Color(red: 1.00, green: 0.90, blue: 0.72),
                darkBg: Color(red: 0.047, green: 0.051, blue: 0.063),
                panelBg: Color(red: 0.078, green: 0.086, blue: 0.102),
                elevatedBg: Color(red: 0.114, green: 0.122, blue: 0.145),
                matrixBg: Color(red: 0.043, green: 0.044, blue: 0.048),
                ambientGlow: Color(red: 0.98, green: 0.55, blue: 0.09)
            )
        case .obsidianCyan:
            return ThemePalette(
                accent: Color(red: 0.06, green: 0.74, blue: 0.92),
                accentLight: Color(red: 0.24, green: 0.86, blue: 1.00),
                accentDeep: Color(red: 0.04, green: 0.58, blue: 0.76),
                accentPeak: Color(red: 0.78, green: 0.97, blue: 1.00),
                darkBg: Color(red: 0.028, green: 0.044, blue: 0.065),
                panelBg: Color(red: 0.055, green: 0.080, blue: 0.114),
                elevatedBg: Color(red: 0.086, green: 0.122, blue: 0.168),
                matrixBg: Color(red: 0.024, green: 0.039, blue: 0.056),
                ambientGlow: Color(red: 0.06, green: 0.74, blue: 0.92)
            )
        case .royalGold:
            return ThemePalette(
                accent: Color(red: 0.96, green: 0.72, blue: 0.08),
                accentLight: Color(red: 1.00, green: 0.83, blue: 0.30),
                accentDeep: Color(red: 0.83, green: 0.58, blue: 0.02),
                accentPeak: Color(red: 1.00, green: 0.95, blue: 0.76),
                darkBg: Color(red: 0.052, green: 0.040, blue: 0.080),
                panelBg: Color(red: 0.088, green: 0.068, blue: 0.130),
                elevatedBg: Color(red: 0.128, green: 0.100, blue: 0.186),
                matrixBg: Color(red: 0.048, green: 0.036, blue: 0.072),
                ambientGlow: Color(red: 0.62, green: 0.28, blue: 0.92)
            )
        case .proMono:
            return ThemePalette(
                accent: Color(red: 0.89, green: 0.66, blue: 0.36),
                accentLight: Color(red: 0.95, green: 0.77, blue: 0.51),
                accentDeep: Color(red: 0.76, green: 0.52, blue: 0.23),
                accentPeak: Color(red: 0.97, green: 0.92, blue: 0.84),
                darkBg: Color(red: 0.055, green: 0.055, blue: 0.060),
                panelBg: Color(red: 0.092, green: 0.092, blue: 0.100),
                elevatedBg: Color(red: 0.132, green: 0.132, blue: 0.144),
                matrixBg: Color(red: 0.050, green: 0.050, blue: 0.055),
                ambientGlow: Color(red: 0.89, green: 0.66, blue: 0.36)
            )
        }
    }
}

struct ThemePalette: Equatable {
    let accent: Color
    let accentLight: Color
    let accentDeep: Color
    let accentPeak: Color
    let darkBg: Color
    let panelBg: Color
    let elevatedBg: Color
    let matrixBg: Color
    let ambientGlow: Color
}

@MainActor
final class ThemeManager: ObservableObject {
    static let shared = ThemeManager()

    /// 供 Color 静态 Token 在任意上下文同步读取的当前色板镜像
    nonisolated(unsafe) static var activePalette: ThemePalette = AppTheme.courtOrange.palette

    @Published var currentTheme: AppTheme {
        didSet {
            Self.activePalette = currentTheme.palette
            defaults.set(currentTheme.rawValue, forKey: themeKey)
        }
    }

    @Published var enableMatrixBackground: Bool {
        didSet {
            defaults.set(enableMatrixBackground, forKey: matrixKey)
        }
    }

    private let defaults: UserDefaults
    private let themeKey: String
    private let matrixKey: String

    init(
        defaults: UserDefaults = .standard,
        themeKey: String = "ui.appTheme.v1",
        matrixKey: String = "ui.enableMatrixBackground.v1"
    ) {
        self.defaults = defaults
        self.themeKey = themeKey
        self.matrixKey = matrixKey

        let savedRaw = defaults.string(forKey: themeKey)
        let resolvedTheme = savedRaw.flatMap(AppTheme.init(rawValue:)) ?? .courtOrange
        self.currentTheme = resolvedTheme

        if defaults.object(forKey: matrixKey) == nil {
            self.enableMatrixBackground = true
        } else {
            self.enableMatrixBackground = defaults.bool(forKey: matrixKey)
        }

        if defaults === UserDefaults.standard {
            Self.activePalette = resolvedTheme.palette
        }
    }

    var palette: ThemePalette {
        currentTheme.palette
    }

    func select(_ theme: AppTheme) {
        guard currentTheme != theme else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            currentTheme = theme
        }
    }
}
