//
//  ModernSidebar.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/1/19.
//

import SwiftUI
#if os(macOS)
import AppKit
#endif
struct ModernSidebar: View {
    @Binding var selectedTab: String
    @EnvironmentObject var localization: LocalizationManager
    @ObservedObject private var theme = ThemeManager.shared
    @Namespace private var activeTabNamespace
    
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Logo Area
            HStack(spacing: 8) {
                Image(systemName: "basketball.fill")
                    .font(.title2)
                    .foregroundStyle(Color.brandOrange)
                    .shadow(color: .brandOrange.opacity(0.45), radius: 6)
                
                Text("Moment")
                    .font(.title3)
                    .fontWeight(.heavy)
                    .italic()
            }
            .padding(.horizontal, 20)
            .padding(.top, 30)
            
            // Menu
            VStack(spacing: 6) {
                SidebarBtn(title: localization.t("nav_studio"), icon: "bolt.fill", tag: "dashboard", selection: $selectedTab, namespace: activeTabNamespace)
                SidebarBtn(title: localization.t("nav_library"), icon: "play.rectangle.on.rectangle.fill", tag: "results", selection: $selectedTab, namespace: activeTabNamespace)
                    .coachMarkTarget(.sidebarLibrary, cornerRadius: 10, padding: 4)
                SidebarBtn(title: localization.t("nav_settings"), icon: "slider.horizontal.3", tag: "settings", selection: $selectedTab, namespace: activeTabNamespace)
                    .coachMarkTarget(.sidebarSettings, cornerRadius: 10, padding: 4)
            }
            .padding(.horizontal, 12)
            
            Spacer(minLength: 12)

            // 左下角：版本号 / 更新入口
            SidebarUpdateBadge()
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
        }
    }
}



