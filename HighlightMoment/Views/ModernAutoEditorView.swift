//
//  ModernAutoEditorView.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/1/19.
//
import Vision
import SwiftUI
#if os(macOS)
import AppKit
#endif

struct ModernAutoEditorView: View {
    @State private var selectedTab: String = "dashboard"
    @State private var isProcessing = false
    @State private var progress: Double = 0.0
    
    // 记录处理开始时间
    private var startTime = Date()
    
    // 模拟数据
    @State private var logs: [LogEntry] = []
    
    var body: some View {
        ZStack {
            // 1. 全局氛围背景
            Color.darkBg.ignoresSafeArea()
            
            // 动态光晕 (Atmosphere)
            GeometryReader { proxy in
                Circle()
                    .fill(Color.neonBlue)
                    .frame(width: 600, height: 600)
                    .blur(radius: 150)
                    .opacity(0.1)
                    .offset(x: -200, y: -200)
                
                Circle()
                    .fill(Color.brandOrange)
                    .frame(width: 500, height: 500)
                    .blur(radius: 120)
                    .opacity(0.1)
                    .offset(x: proxy.size.width - 300, y: proxy.size.height - 300)
            }
            
            // 2. 主布局
            NavigationSplitView {
                ModernSidebar(selectedTab: $selectedTab)
                    .background(.ultraThinMaterial) // 侧边栏毛玻璃
                    .navigationSplitViewColumnWidth(min: 240, ideal: 260)
            } detail: {
                VStack(spacing: 0) {
                    // 顶部极简标题栏 - 置顶
                    HStack {
                        Text(tabTitle)
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .foregroundStyle(
                                LinearGradient(colors: [.white, .white.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                            )
                        Spacer()
                        // 顶部工具按钮
                        HStack(spacing: 16) {
                            HeaderIconBtn(icon: "bell.badge")
                            HeaderIconBtn(icon: "person.circle")
                        }
                    }
                    .padding(24)
                    .background(Color.black.opacity(0.3))
                    .zIndex(1)
                    
                    // 动态内容区域
                    ZStack {
                        if selectedTab == "dashboard" {
                            DashboardContent(isProcessing: $isProcessing, progress: $progress, logs: $logs)
                        } else if selectedTab == "results" {
                            ModernResultsView()
                        } else {
                            SettingsView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    
                    // 启动时记录开始时间以计算FPS
                    // 注意：这里不需要额外的onAppear，因为startTime是实例变量
                    // FPS计算将在DashboardContent中处理
                }
            }
            .navigationSplitViewStyle(.balanced)
        }
        .preferredColorScheme(.dark) // 强制深色模式
    }
    
    var tabTitle: String {
        switch selectedTab {
        case "dashboard": return "AI Studio"
        case "results": return "Library"
        case "settings": return "Preferences"
        default: return ""
        }
    }
}

