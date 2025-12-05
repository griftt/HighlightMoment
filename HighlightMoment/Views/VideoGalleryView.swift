//
//  VideoGalleryView.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

import SwiftUI
import AVKit
import UIKit

struct VideoGalleryView: View {
    @StateObject private var manager = ClipManager.shared
    @State private var isInteractionEnabled = true // ✅ 添加交互状态监控
    @State private var navigationPath = NavigationPath() // ✅ 添加导航状态
    @StateObject private var localizationManager = LocalizationManager.shared
    
    // 自适应网格布局
    let columns = [
        GridItem(.adaptive(minimum: 160), spacing: 16)
    ]
    
    var body: some View {
        // ✅ 关键修复：必须在 NavigationSplitView 的 detail 区域内使用 NavigationStack
        NavigationStack(path: $navigationPath) {
            contentView
                .navigationDestination(for: URL.self) { url in
                    PlayerView(url: url)
                        .onAppear {
                            print("🎬 [Navigation] 进入播放器页面, 当前堆栈深度: \(navigationPath.count)")
                        }
                        .onDisappear {
                            print("🔙 [Navigation] 离开播放器页面")
                            // ✅ 不需要手动清空，NavigationStack 会自动管理
                        }
                }
        }
        .onChange(of: navigationPath.count) { oldValue, newValue in
            print("🧭 [Navigation] 导航堆栈变化: \(oldValue) -> \(newValue)")
            // ✅ 当返回到列表时，确保交互启用
            if newValue == 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    isInteractionEnabled = true
                    print("✅ [Navigation] 返回列表，交互已重新启用")
                }
            }
        }
    }
    
    // 将原有的 body 内容抽离为单独的 View
    private var contentView: some View {
        ScrollView {
            if manager.clips.isEmpty {
                // 空状态视图
                VStack(spacing: 20) {
                    Spacer()
                    Image(systemName: "video.slash")
                        .font(.system(size: 60))
                        .foregroundColor(.gray)
                    Text(localizationManager.localized("no_clips"))
                        .font(.headline)
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(height: 300)
            } else {
                // 网格列表
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(manager.clips) { clip in
                        // ✅ 关键修复：使用 Button 手动控制导航，而不是 NavigationLink
                        Button {
                            print("👆 [Gallery] 点击事件触发: \(clip.title)")
                            print("🔍 [Gallery] 当前交互状态: \(isInteractionEnabled)")
                            print("🔍 [Gallery] 当前导航堆栈: \(navigationPath.count)")
                            
                            if isInteractionEnabled {
                                navigationPath.append(clip.url)
                                print("✅ [Gallery] 已添加到导航堆栈, 新深度: \(navigationPath.count)")
                            } else {
                                print("⚠️ [Gallery] 交互已禁用，忽略点击")
                            }
                        } label: {
                            GalleryItemView(clip: clip)
                        }
                        .buttonStyle(.plain)
                        .disabled(!isInteractionEnabled)
                        .opacity(isInteractionEnabled ? 1.0 : 0.5) // 视觉反馈
                    }
                }
                .padding()
            }
        }
        .navigationTitle(localizationManager.localized("gallery_title"))
        .onAppear {
            print("👀 [Gallery] 页面出现 - 交互状态: \(isInteractionEnabled)")
            isInteractionEnabled = true
            print("✅ [Gallery] 交互已启用")
            
            // 只有当真的完全没有数据时才加载
            // 防止每次返回都触发文件扫描
            if manager.clips.isEmpty {
                print("📂 列表为空，开始加载...")
                manager.loadClips()
            } else {
                print("✅ 列表已有 \(manager.clips.count) 个视频，跳过加载")
            }
        }
        .onDisappear {
            print("👋 [Gallery] 页面消失")
        }
    }
}

// 单个视频卡片 UI
struct GalleryItemView: View {
    let clip: ClipManager.VideoClip
    @State private var isPressed = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 缩略图
            ZStack {
                Rectangle()
                    .fill(Color.black.opacity(0.1))
                    .aspectRatio(16/9, contentMode: .fit)
                    .cornerRadius(8)
                
                if let image = clip.thumbnail {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .layoutPriority(-1)
                        .cornerRadius(8)
                        .clipped()
                        // ✅ 修复：仅保留 accessibilityHidden，移除了 allowsHitTesting 以确保 NavigationLink 生效
                        .accessibilityHidden(true)
                }
                
                Image(systemName: "play.circle.fill")
                    .foregroundColor(.white)
                    .font(.title)
                    .shadow(radius: 2)
            }
            // ✅ 修复：删除了这里的 contentShape 和 highPriorityGesture
            // 这解决了点击视频无法跳转的问题
            
            // 标题
            Text(clip.title)
                .font(.caption)
                .lineLimit(1)
                .foregroundColor(.primary)
        }
        // 确保整个区域可点击
        .contentShape(Rectangle())
        .scaleEffect(isPressed ? 0.95 : 1.0)
        .animation(.spring(response: 0.3), value: isPressed)
        .onLongPressGesture(minimumDuration: .infinity, pressing: { pressing in
            isPressed = pressing
            if pressing {
                print("🔽 [GalleryItem] 按下: \(clip.title)")
            } else {
                print("⬆️ [GalleryItem] 释放: \(clip.title)")
            }
        }, perform: {})
    }
}

// 自定义播放器视图 - 使用系统默认播放器
struct PlayerView: View {
    let url: URL
    @StateObject private var localizationManager = LocalizationManager.shared
    
    var body: some View {
        // ✅ 直接使用系统 VideoPlayer，简单可靠
        VideoPlayer(player: AVPlayer(url: url))
            .ignoresSafeArea()
            .navigationTitle(localizationManager.localized("video_playback"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .onAppear {
                print("👁️ [PlayerView] 播放器视图出现")
                // ✅ 配置音频会话以支持播放
                #if os(iOS)
                do {
                    try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
                    try AVAudioSession.sharedInstance().setActive(true)
                    print("✅ [PlayerView] 音频会话已激活")
                } catch {
                    print("⚠️ [PlayerView] 音频会话配置失败: \(error)")
                }
                #endif
            }
            .onDisappear {
                print("👋 [PlayerView] 播放器视图消失 - 准备返回列表")
                // ✅ 视图消失时不做任何操作，让系统自动管理
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    print("✅ [PlayerView] 返回列表页面，UI应该可交互了")
                }
            }
    }
}
