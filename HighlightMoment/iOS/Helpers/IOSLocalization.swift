#if os(iOS)
//
//  IOSLocalization.swift
//  HighlightMoment
//
//  iOS 端独立本地化辅助（优先读取 IOSLocalizable.strings，缺失键回退至共享 Localizable.strings）
//

import Foundation

enum IOSLocalization {
    private static let tableName = "IOSLocalizable"
    private static let missingSentinel = "__IOS_LOCALIZATION_MISSING__"

    /// 当前规范化语言代码（`"zh-Hans"` 或 `"en"`）
    static var currentLanguageCode: String {
        let code = LocalizationManager.shared.currentLanguage
        return code.hasPrefix("zh") ? "zh-Hans" : "en"
    }

    /// 解析单条本地化文案（优先 iOS 专属表，其次回退共享表）
    static func t(_ key: String) -> String {
        let code = currentLanguageCode
        if let bundle = resolveBundle(for: code) {
            let value = bundle.localizedString(forKey: key, value: missingSentinel, table: tableName)
            if value != missingSentinel && value != key {
                return value
            }
        }

        // 若主 Bundle 直接包含未分目录的 IOSLocalizable.strings，做一次兜底查找
        let directValue = Bundle.main.localizedString(forKey: key, value: missingSentinel, table: tableName)
        if directValue != missingSentinel && directValue != key {
            return directValue
        }

        return LocalizationManager.shared.t(key)
    }

    /// 解析带格式化参数的本地化文案
    static func t(_ key: String, _ args: CVarArg...) -> String {
        t(key, arguments: args)
    }

    static func t(_ key: String, arguments: [CVarArg]) -> String {
        let format = t(key)
        guard !arguments.isEmpty else { return format }
        return String(format: format, arguments: arguments)
    }

    private static func resolveBundle(for languageCode: String) -> Bundle? {
        if let path = Bundle.main.path(forResource: languageCode, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle
        }
        if let path = Bundle.main.path(forResource: languageCode, ofType: "lproj", inDirectory: "Resources"),
           let bundle = Bundle(path: path) {
            return bundle
        }
        return nil
    }
}
#endif
