//
//  DistributionChannel.swift
//  HighlightMoment
//
//  双渠道构建开关：
//  - 默认（未定义 APP_STORE）：官网 / GitHub 公证 DMG 分发，启用应用内更新检查
//  - 定义 Active Compilation Condition `APP_STORE`：Mac App Store 构建，屏蔽自更新逻辑
//

import Foundation

enum DistributionChannel {
    /// 是否为 Mac App Store 构建（在对应 Build Configuration 的 Swift Compiler Active Compilation Conditions 中加入 APP_STORE）
    static var isAppStore: Bool {
        #if APP_STORE
        return true
        #else
        return false
        #endif
    }

    /// 是否允许应用内自更新（Mac App Store 审核禁止应用内下载 DMG 自更新）
    static var supportsSelfUpdate: Bool {
        !isAppStore
    }

    /// 当前应用版本号（不依赖 UpdateChecker，双渠道通用）
    static var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0"
    }
}
