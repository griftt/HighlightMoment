//
//  HighlightMomentApp.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/28.
//

import SwiftUI

@main
struct HighlightMomentApp: App {
    @StateObject private var localization = LocalizationManager.shared
    
    var body: some Scene {
        WindowGroup {
            ModernAutoEditorView()
                .environmentObject(localization)
        }
        #if os(macOS)
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact(showsTitle: false))
        #endif
        .commands {
            CommandGroup(after: .newItem) {
                Button(localization.t("dashboard_import_title")) {
                    NotificationCenter.default.post(name: .switchAppTab, object: "dashboard")
                    NotificationCenter.default.post(name: .openImportVideoPanel, object: nil)
                }
                .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(replacing: .appSettings) {
                Button(localization.t("nav_preferences")) {
                    NotificationCenter.default.post(name: .switchAppTab, object: "settings")
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandMenu(localization.isChinese ? "导航" : "Navigate") {
                Button(localization.t("nav_studio")) {
                    NotificationCenter.default.post(name: .switchAppTab, object: "dashboard")
                }
                .keyboardShortcut("1", modifiers: .command)
                
                Button(localization.t("nav_library")) {
                    NotificationCenter.default.post(name: .switchAppTab, object: "results")
                }
                .keyboardShortcut("2", modifiers: .command)
                
                Button(localization.t("nav_settings")) {
                    NotificationCenter.default.post(name: .switchAppTab, object: "settings")
                }
                .keyboardShortcut("3", modifiers: .command)
            }
        }
    }
}
