//
//  LocalizationHelper.swift
//  HighlightMoment
//
//  Created on 2025/12/03.
//

import Foundation
import SwiftUI

/// 本地化辅助工具
extension String {
    /// 获取本地化字符串（跟随当前应用语言）
    var localized: String {
        LocalizationManager.shared.t(self)
    }
    
    /// 获取带参数的本地化字符串
    func localized(_ arguments: CVarArg...) -> String {
        LocalizationManager.shared.t(self, arguments: arguments)
    }
}

/// 本地化管理器
class LocalizationManager: ObservableObject {
    static let shared = LocalizationManager()
    
    @Published var currentLanguage: String {
        didSet {
            UserDefaults.standard.set(currentLanguage, forKey: "app_language")
            NotificationCenter.default.post(name: .languageDidChange, object: nil)
        }
    }
    
    init() {
        if let savedLanguage = UserDefaults.standard.string(forKey: "app_language") {
            self.currentLanguage = savedLanguage
        } else if let preferredLanguage = Locale.preferredLanguages.first,
                  preferredLanguage.hasPrefix("zh") {
            self.currentLanguage = "zh-Hans"
        } else {
            self.currentLanguage = "en"
        }
    }
    
    var isChinese: Bool {
        currentLanguage.hasPrefix("zh")
    }
    
    /// 获取本地化字符串（支持 SwiftUI 响应式刷新）
    func t(_ key: String) -> String {
        guard let path = Bundle.main.path(forResource: currentLanguage, ofType: "lproj"),
              let langBundle = Bundle(path: path) else {
            return NSLocalizedString(key, comment: "")
        }
        return NSLocalizedString(key, bundle: langBundle, comment: "")
    }
    
    /// 获取带参数的本地化字符串
    func t(_ key: String, _ args: CVarArg...) -> String {
        t(key, arguments: args)
    }
    
    func t(_ key: String, arguments: [CVarArg]) -> String {
        let format = t(key)
        guard !arguments.isEmpty else { return format }
        return String(format: format, arguments: arguments)
    }
    
    /// 兼容旧调用
    func localized(_ key: String, arguments: CVarArg...) -> String {
        t(key, arguments: arguments)
    }
    
    /// 切换语言
    func switchLanguage(to language: String) {
        guard currentLanguage != language else { return }
        currentLanguage = language
    }
    
    /// 一键在中英文之间切换
    func toggleLanguage() {
        switchLanguage(to: isChinese ? "en" : "zh-Hans")
    }
    
    /// 获取可用语言列表
    var availableLanguages: [(code: String, name: String)] {
        [
            ("zh-Hans", "简体中文"),
            ("en", "English")
        ]
    }
}

// 语言变更通知
extension Notification.Name {
    static let languageDidChange = Notification.Name("languageDidChange")
}
