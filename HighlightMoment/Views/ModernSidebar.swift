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
    
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Logo Area
            HStack(spacing: 8) {
                Image(systemName: "basketball.fill")
                    .font(.title2)
                    .foregroundStyle(Color.brandOrange)
                    .shadow(color: .brandOrange.opacity(0.5), radius: 8)
                
                Text("Moment")
                    .font(.title3)
                    .fontWeight(.heavy)
                    .italic()
            }
            .padding(.horizontal, 20)
            .padding(.top, 30)
            
            // Menu
            VStack(spacing: 8) {
                SidebarBtn(title: "AI Studio", icon: "bolt.fill", tag: "dashboard", selection: $selectedTab)
                SidebarBtn(title: "Library", icon: "play.rectangle.on.rectangle.fill", tag: "results", selection: $selectedTab)
                SidebarBtn(title: "Settings", icon: "slider.horizontal.3", tag: "settings", selection: $selectedTab)
            }
            .padding(.horizontal, 12)
            
            Spacer()
        }
    }
}



