//
//  HomeView.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

import SwiftUI

struct HomeView: View {
    // 1. 核心修复：使用 selection 绑定，这是 NavigationSplitView 路由的关键
    @State private var selectedCategory: String?
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @StateObject private var localizationManager = LocalizationManager.shared
    
    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            ZStack {
                // 背景层
                AppBackground()
                
                // 2. 核心修复：使用 List 替代 ScrollView
                // 只有 List(selection:) 才能正确处理 NavigationLink(value:)
                List(selection: $selectedCategory) {
                    
                    // Header 区域 (作为列表的第一项，不可点击)
                    Section {
                        HeaderView()
                            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    }
                    
                    // 核心功能 Hero Card
                    Section {
                        NavigationLink(value: "processing") {
                            HeroCard(
                                title: localizationManager.localized("home_start_task"),
                                subtitle: localizationManager.localized("home_subtitle"),
                                iconName: "basketball.fill",
                                gradient: LinearGradient(colors: [.orange, .red], startPoint: .topLeading, endPoint: .bottomTrailing)
                            )
                        }
                        .buttonStyle(PlainButtonStyle()) // 移除 List 默认点击样式
                        .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                    
                    // 小标题
                    Section {
                        Text(localizationManager.localized("home_workspace"))
                            .font(.headline)
                            .foregroundStyle(.secondary)
                            .listRowInsets(EdgeInsets(top: 20, leading: 24, bottom: 10, trailing: 20))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    }
                    
                    

                    // 网格卡片区
                    Section {
                        HStack(spacing: 16) {
                            // 卡片 1: 精彩库
                            // ❌ 删除原来的 NavigationLink
                            // ✅ 改用 Button 直接修改 selection
                            Button {
                                selectedCategory = "gallery"
                            }
                            label: {
                                MenuCard(
                                    title: localizationManager.localized("home_gallery"),
                                    icon: "photo.stack",
                                    color: .blue
                                )
                            }
                            .buttonStyle(ScaleButtonStyle()) // 保持缩放手感
                            
                            // 卡片 2: 设置
                            Button {
                                selectedCategory = "settings"
                            } label: {
                                MenuCard(
                                    title: localizationManager.localized("home_settings"),
                                    icon: "gearshape.fill",
                                    color: .gray
                                )
                            }
                            .buttonStyle(ScaleButtonStyle())
                        }
                        // 这些修饰符保持不变，用于去除 List 默认样式
                        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .buttonStyle(PlainButtonStyle()) // 这一行依然建议保留，确保 Button 独立响应
                    }
                    // 底部状态
                    Section {
                        StatsView(localizationManager: localizationManager)
                            .listRowInsets(EdgeInsets(top: 20, leading: 20, bottom: 40, trailing: 20))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain) // 3. 核心修复：移除 List 默认样式，让它看起来像 ScrollView
                .scrollContentBackground(.hidden) // 隐藏 List 默认背景
            }
            .navigationTitle("")
            .toolbar(.hidden, for: .navigationBar)
            
        } detail: {
            // 详情页路由逻辑
            if let selected = selectedCategory {
                switch selected {
                case "processing": 
                    ProcessingView(selectedTab: $selectedCategory)
                        .onAppear { print("🏠 [HomeView] Detail显示: Processing") }
                case "gallery": 
                    VideoGalleryView()
                        .onAppear { print("🏠 [HomeView] Detail显示: Gallery") }
                        .onDisappear { print("🏠 [HomeView] Detail消失: Gallery") }
                case "settings": 
                    SettingsView()
                        .onAppear { print("🏠 [HomeView] Detail显示: Settings") }
                default: EmptyView()
                }
            } else {
                // 默认占位页
                VStack(spacing: 20) {
                    Image(systemName: "basketball.fill")
                        .font(.system(size: 80))
                        .foregroundStyle(.gray.opacity(0.3))
                    Text("Highlight Moment")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
                .onAppear { print("🏠 [HomeView] Detail显示: 默认占位页") }
            }
        }
        .onAppear {
            print("🏠 [HomeView] HomeView出现, selectedCategory: \(selectedCategory ?? "nil")")
        }
    }
}

// MARK: - UI 组件 (保持不变)

struct HeaderView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Date().formatted(date: .abbreviated, time: .omitted))
                .font(.caption)
                .fontWeight(.bold)
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            
            HStack {
                Text("Highlight")
                    .foregroundStyle(.primary)
                Text("Moment")
                    .foregroundStyle(.orange)
            }
            .font(.system(size: 32, weight: .heavy, design: .rounded))
        }
        .padding(.top, 20)
        .padding(.bottom, 10)
    }
}

struct HeroCard: View {
    let title: String
    let subtitle: String
    let iconName: String
    let gradient: LinearGradient
    
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    Circle()
                        .fill(.white.opacity(0.25))
                        .frame(width: 44, height: 44)
                    Image(systemName: iconName)
                        .font(.title3)
                        .foregroundStyle(.white)
                }
                .padding(.bottom, 8)
                
                Text(title)
                    .font(.title2)
                    .fontWeight(.bold)
                    .foregroundStyle(.white)
                
                Text(subtitle)
                    .font(.footnote)
                    .fontWeight(.medium)
                    .foregroundStyle(.white.opacity(0.9))
            }
            Spacer()
            
            Image(systemName: iconName)
                .font(.system(size: 80))
                .foregroundStyle(.white.opacity(0.15))
                .rotationEffect(.degrees(-15))
                .offset(x: 20, y: 15)
        }
        .padding(24)
        .background(gradient)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .orange.opacity(0.3), radius: 10, x: 0, y: 5)
    }
}



struct AppBackground: View {
    @Environment(\.colorScheme) var scheme
    
    var body: some View {
        ZStack {
            Color(nsColor: .systemGroupedBackground)
                .ignoresSafeArea()
            
            if scheme == .dark {
                GeometryReader { proxy in
                    ZStack {
                        Circle()
                            .fill(Color.orange.opacity(0.15))
                            .frame(width: 300, height: 300)
                            .blur(radius: 80)
                            .offset(x: -100, y: -100)
                        
                        Circle()
                            .fill(Color.blue.opacity(0.12))
                            .frame(width: 250, height: 250)
                            .blur(radius: 60)
                            .offset(x: proxy.size.width - 100, y: proxy.size.height / 3)
                    }
                }
            }
        }
    }
}

// MARK: - 修复后的 UI 组件

struct MenuCard: View {
    let title: String
    let icon: String
    let color: Color
    
    @Environment(\.colorScheme) var colorScheme
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(color)
                .frame(width: 40, height: 40)
                .background(color.opacity(0.1))
                .clipShape(Circle())
            
            Text(title)
                .font(.headline)
                .fontWeight(.bold)
                .foregroundStyle(.primary)
            
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .frame(height: 120)
        // ✅ 修复点：确保 if/else 返回的都是 View
        .background {
            if colorScheme == .light {
                Color.white // Color 是 View
            } else {
                // Material 不是 View，必须填充在一个形状里才行
                Rectangle().fill(.ultraThinMaterial)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: Color.black.opacity(colorScheme == .light ? 0.05 : 0), radius: 8, x: 0, y: 4)
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.primary.opacity(0.05), lineWidth: 1)
        )
    }
}

struct StatsView: View {
    @Environment(\.colorScheme) var scheme
    let localizationManager: LocalizationManager
    
    var body: some View {
        HStack(spacing: 0) {
            StatItem(label: localizationManager.localized("home_ai_engine"), value: localizationManager.localized("home_ready"), color: .green)
            Divider().frame(height: 24)
            StatItem(label: localizationManager.localized("home_version"), value: "1.0.0", color: .primary)
        }
        .padding()
        // ✅ 修复点：同样的修复逻辑
        .background {
            if scheme == .light {
                Color.white
            } else {
                Rectangle().fill(.ultraThinMaterial)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: Color.black.opacity(scheme == .light ? 0.03 : 0), radius: 5)
    }
}

struct StatItem: View {
    let label: String
    let value: String
    let color: Color
    
    var body: some View {
        VStack(alignment: .leading) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            Text(value)
                .font(.subheadline)
                .fontWeight(.bold)
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 12)
    }
}

// 按钮缩放效果
struct ScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
            .opacity(configuration.isPressed ? 0.9 : 1)
    }
}











// 颜色兼容 Helper
extension Color {
    static var systemGroupedBackground: os_color {
        #if os(iOS)
        return UIColor.systemGroupedBackground
        #else
        return NSColor.windowBackgroundColor
        #endif
    }
}
