#if os(iOS)
//
//  HighlightMomentIOSApp.swift
//  HighlightMomentIOS
//
//  iOS V1 应用入口
//

import SwiftUI

@main
struct HighlightMomentIOSApp: App {
    @StateObject private var localization = LocalizationManager.shared
    @StateObject private var themeManager = ThemeManager.shared

    init() {
        IOSMemoryGuard.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            IOSRootView()
                .environmentObject(localization)
                .environmentObject(themeManager)
        }
    }
}
#endif
