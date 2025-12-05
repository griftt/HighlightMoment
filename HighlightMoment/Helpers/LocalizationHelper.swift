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
    /// 获取本地化字符串
    var localized: String {
        NSLocalizedString(self, comment: "")
    }
    
    /// 获取带参数的本地化字符串
    func localized(_ arguments: CVarArg...) -> String {
        String(format: NSLocalizedString(self, comment: ""), arguments: arguments)
    }
}

/// 本地化管理器
class LocalizationManager: ObservableObject {
    static let shared = LocalizationManager()
    
    @Published var currentLanguage: String {
        didSet {
            UserDefaults.standard.set(currentLanguage, forKey: "app_language")
            // 通知系统语言已更改
            NotificationCenter.default.post(name: .languageDidChange, object: nil)
        }
    }
    
    init() {
        // 从 UserDefaults 读取保存的语言，如果没有则使用系统语言
        if let savedLanguage = UserDefaults.standard.string(forKey: "app_language") {
            self.currentLanguage = savedLanguage
        } else {
            // 获取系统首选语言
            if let preferredLanguage = Locale.preferredLanguages.first {
                if preferredLanguage.hasPrefix("zh") {
                    self.currentLanguage = "zh-Hans"
                } else {
                    self.currentLanguage = "en"
                }
            } else {
                self.currentLanguage = "en"
            }
        }
    }
    
    /// 获取本地化字符串
    func localized(_ key: String, arguments: CVarArg...) -> String {
        guard let bundle = Bundle.main.path(forResource: currentLanguage, ofType: "lproj"),
              let langBundle = Bundle(path: bundle) else {
            return NSLocalizedString(key, comment: "")
        }
        
        let localizedString = NSLocalizedString(key, bundle: langBundle, comment: "")
        
        if arguments.isEmpty {
            return localizedString
        } else {
            return String(format: localizedString, arguments: arguments)
        }
    }
    
    /// 切换语言
    func switchLanguage(to language: String) {
        currentLanguage = language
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
