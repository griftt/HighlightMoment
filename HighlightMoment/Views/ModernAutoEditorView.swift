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
    @EnvironmentObject var localization: LocalizationManager
    @State private var selectedTab: String = "dashboard"
    @State private var isProcessing = false
    @State private var progress: Double = 0.0
    
    // 记录处理开始时间
    @State private var startTime = Date()
    
    // 模拟数据
    @State private var logs: [LogEntry] = []
    
    // 将 ViewModel 提升到父视图，确保切换页面时不会被销毁 类似单例Bean模式
    @StateObject private var viewModel = ProcessingViewModel()
    
    // 定时器引用，用于在父视图中管理日志同步
    @State private var syncTimer: Timer?
    @State private var showCameraGuide = false
    @State private var showSplash = true
    @ObservedObject private var settings = SettingsService.shared

    /// 是否已经看过首次启动的拍摄指南（独立 key，避免被旧标记影响）
    private static let onboardingKey = "ui.cameraGuideSeen.v1"

    var body: some View {
        ZStack {
            // 轻量静态背景层（避免每帧重算 3 个全屏 RadialGradient + GeometryReader）
            LinearGradient(
                colors: [Color.darkBg, Color(red: 0.05, green: 0.06, blue: 0.09)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
            
            // 2. 主布局
            NavigationSplitView {
                ModernSidebar(selectedTab: $selectedTab)
                    .background(
                        LinearGradient(
                            colors: [Color.panelBg.opacity(0.9), Color.panelBg.opacity(0.6)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .background(.ultraThinMaterial)
                    .navigationSplitViewColumnWidth(min: 220, ideal: 240)
            } detail: {
                ZStack(alignment: .topTrailing) {
                    // 与主画布统一延伸至窗口顶部，消除顶部色差
                    LinearGradient(
                        colors: [Color.darkBg, Color(red: 0.05, green: 0.06, blue: 0.09)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .ignoresSafeArea()

                    // 动态内容区域
                    ZStack {
                        if selectedTab == "dashboard" {
                            DashboardContent(
                                isProcessing: $isProcessing,
                                progress: $progress,
                                logs: $logs,
                                viewModel: viewModel,
                                startTime: $startTime,
                                onStartProcessing: startSyncTimer,
                                onOpenLibrary: {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        selectedTab = "results"
                                    }
                                },
                                onShowCameraGuide: {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        showCameraGuide = true
                                    }
                                }
                            )
                        } else if selectedTab == "results" {
                            ModernResultsView()
                        } else {
                            SettingsView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // 仅在后台分析且切换到非工作台页面时，右上角浮现迷你进度控制胶囊
                    if isProcessing && selectedTab != "dashboard" {
                        GlobalProcessingControls(
                            viewModel: viewModel,
                            isProcessing: $isProcessing,
                            progress: progress,
                            goalsCount: viewModel.generatedClips.count
                        )
                        .padding(.top, 12)
                        .padding(.trailing, 18)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .navigationTitle("")
                #if os(macOS)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                #endif
            }
            .navigationSplitViewStyle(.balanced)
            
            if showCameraGuide {
                Color.black.opacity(0.55)
                    .ignoresSafeArea()
                    .onTapGesture {
                        dismissCameraGuide()
                    }

                CameraGuideSheet(onDismiss: dismissCameraGuide)
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
            }

            // 启动开屏页（短暂停留后淡出）
            if showSplash {
                SplashView()
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .preferredColorScheme(.dark) // 强制深色模式
        .frame(minWidth: 960, minHeight: 640)
        .onAppear {
            // 首次启动：开屏淡出后自动弹出拍摄机位指南，点「知道了」后不再提示
            let hasSeenGuide = UserDefaults.standard.bool(forKey: Self.onboardingKey)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) {
                withAnimation(.easeOut(duration: 0.35)) {
                    showSplash = false
                }
                guard !hasSeenGuide else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        showCameraGuide = true
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .switchAppTab)) { note in
            if let tab = note.object as? String {
                withAnimation(.easeInOut(duration: 0.2)) {
                    selectedTab = tab
                }
            }
        }
        .onChange(of: viewModel.isProcessing) { newValue in
            // 当处理状态变化时，同步到本地状态
            if !newValue {
                withAnimation {
                    isProcessing = false
                }
                stopSyncTimer()
            }
        }
        .onDisappear {
            // 视图销毁时清理定时器
            stopSyncTimer()
        }
    }
    
    // MARK: - 日志同步逻辑
    
    /// 启动日志同步定时器
    private func startSyncTimer() {
        // 清空旧日志
        logs.removeAll()
        
        // 重置开始时间
        startTime = Date()
        
        // 设置处理状态
        withAnimation {
            isProcessing = true
        }
        
        // 停止旧的定时器（如果存在）
        stopSyncTimer()
        
        // 节流为 0.35s 同步一次，避免 10Hz 根视图重绘造成界面掉帧
        syncTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [self] _ in
            // 同步进度
            progress = viewModel.progress
            
            // 全量同步并应用限制
            let maxLogs = UIConfig.dashboardMaxLogs
            let sourceLogs = viewModel.logs
            let logsToDisplay = Array(sourceLogs.suffix(maxLogs))
            
            // 检查内容是否发生变化，避免不必要的刷新
            let currentMessages = logs.map { $0.message }
            if currentMessages != logsToDisplay {
                let startIndex = max(0, sourceLogs.count - logsToDisplay.count)
                logs = logsToDisplay.enumerated().map { offset, logMessage in
                    LogEntry(
                        id: startIndex + offset,
                        message: logMessage
                    )
                }
            }
            
            // 如果处理完成，停止定时器
            if !viewModel.isProcessing {
                withAnimation {
                    isProcessing = false
                }
                stopSyncTimer()
            }
        }
    }
    
    /// 停止日志同步定时器
    private func stopSyncTimer() {
        syncTimer?.invalidate()
        syncTimer = nil
    }
    
    private func dismissCameraGuide() {
        // 只要用户看过（点「知道了」或点背景关闭），以后都不再自动弹出
        UserDefaults.standard.set(true, forKey: Self.onboardingKey)
        settings.hasSeenOnboarding = true
        withAnimation(.easeInOut(duration: 0.2)) {
            showCameraGuide = false
        }
    }
}


// MARK: - 全局处理控制栏
struct GlobalProcessingControls: View {
    @EnvironmentObject var localization: LocalizationManager
    @ObservedObject var viewModel: ProcessingViewModel
    @Binding var isProcessing: Bool
    let progress: Double
    let goalsCount: Int
    
    @State private var isPauseHovering = false
    @State private var isStopHovering = false
    
    var body: some View {
        HStack(spacing: 12) {
            // 进度指示器
            HStack(spacing: 8) {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .frame(width: 80)
                    .tint(.brandOrange)
                
                Text("\(Int(progress * 100))%")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.8))
                    .frame(width: 40, alignment: .trailing)
            }
            
            // 进球数
            HStack(spacing: 4) {
                Image(systemName: "basketball.fill")
                    .font(.system(size: 10))
                    .foregroundColor(.brandOrange)
                Text("\(goalsCount)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                    .fixedSize()
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                LinearGradient(
                    colors: [Color.brandOrange.opacity(0.35), Color.brandRed.opacity(0.2)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .cornerRadius(5)
            
            // 暂停/继续按钮
            Button(action: {
                if viewModel.isPaused {
                    viewModel.resume()
                } else {
                    viewModel.pause()
                }
            }) {
                Image(systemName: viewModel.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(isPauseHovering ? .neonGreen : .neonBlue)
                    .frame(width: 28, height: 28)
                    .background(
                        Circle()
                            .fill(isPauseHovering ? Color.neonGreen.opacity(0.25) : Color.neonBlue.opacity(0.18))
                    )
                    .overlay(
                        Circle()
                            .stroke(isPauseHovering ? Color.neonGreen.opacity(0.7) : Color.neonBlue.opacity(0.4), lineWidth: 1)
                    )
                    .scaleEffect(isPauseHovering ? 1.1 : 1.0)
                    .animation(.easeInOut(duration: 0.2), value: isPauseHovering)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isPauseHovering = hovering
            }
            .help(viewModel.isPaused ? localization.t("dashboard_resume") : localization.t("dashboard_pause"))
            
            // 终止按钮
            Button(action: {
                viewModel.stop()
                withAnimation {
                    isProcessing = false
                }
            }) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(isStopHovering ? .white : .brandRed)
                    .frame(width: 28, height: 28)
                    .background(
                        Circle()
                            .fill(isStopHovering ? Color.brandRed.opacity(0.35) : Color.brandRed.opacity(0.18))
                    )
                    .overlay(
                        Circle()
                            .stroke(isStopHovering ? Color.brandRed.opacity(0.85) : Color.brandRed.opacity(0.4), lineWidth: 1)
                    )
                    .scaleEffect(isStopHovering ? 1.1 : 1.0)
                    .animation(.easeInOut(duration: 0.2), value: isStopHovering)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isStopHovering = hovering
            }
            .help(localization.t("dashboard_terminate"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(
                    LinearGradient(
                        colors: [Color.panelBg.opacity(0.85), Color.panelBg.opacity(0.55)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(Color.uiStroke, lineWidth: 1)
                )
        )
        .shadow(color: Color.neonBlue.opacity(0.15), radius: 16, x: 0, y: 8)
    }
}
