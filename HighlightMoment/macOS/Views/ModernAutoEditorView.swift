//
//  ModernAutoEditorView.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/1/19.
//
import Vision
import SwiftUI
import AVFoundation
#if os(macOS)
import AppKit
#endif

/// 分析状态生命周期容器：根视图不直接订阅 ProcessingViewModel / 灵动岛的进度发布，
/// 避免分析期间（约 5Hz）反复重算整个窗口树并波及审核台 / LazyVGrid。
private final class AnalysisObjects: ObservableObject {
    let viewModel = ProcessingViewModel()
    let islandPresenter = ProcessingIslandPresenter()
}

struct ModernAutoEditorView: View {
    @State private var selectedTab: String = "dashboard"
    @State private var isProcessing = false
    @State private var showBusyAlert = false
    @State private var progress: Double = 0.0
    
    // 记录处理开始时间
    @State private var startTime = Date()
    
    // 模拟数据
    @State private var logs: [LogEntry] = []
    
    // 将 ViewModel 提升到父视图，确保切换页面时不会被销毁 类似单例Bean模式
    @StateObject private var analysis = AnalysisObjects()
    private var viewModel: ProcessingViewModel { analysis.viewModel }

    // App 退到后台时的分析灵动岛
    private var islandPresenter: ProcessingIslandPresenter { analysis.islandPresenter }

    // 聚光灯气泡引导调度器
    @StateObject private var coachMarkManager = CoachMarkManager()
    
    // 定时器引用，用于在父视图中管理日志同步
    @State private var syncTimer: Timer?
    @State private var showCameraGuide = false
    @State private var showSplash = true
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var pendingManualRimReanalysis: SessionAnalysisSource?
    @State private var pendingManualRimDuration: TimeInterval = 0
    @State private var pendingReviewSession: String?
    @ObservedObject private var settings = SettingsService.shared
    @ObservedObject private var theme = ThemeManager.shared

    /// 是否已经看过首次启动的拍摄指南（独立 key，避免被旧标记影响）
    private static let onboardingKey = "ui.cameraGuideSeen.v1"

    var body: some View {
        ZStack {
            // 轻量静态背景层（避免每帧重算 3 个全屏 RadialGradient + GeometryReader）
            LinearGradient(
                colors: [theme.palette.darkBg, theme.palette.panelBg.opacity(0.65)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
            
            // 2. 主布局
            NavigationSplitView(columnVisibility: $columnVisibility) {
                ModernSidebar(selectedTab: $selectedTab)
                    .background(
                        LinearGradient(
                            colors: [Color.panelBg.opacity(0.96), Color.panelBg.opacity(0.86)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(alignment: .trailing) {
                        Rectangle()
                            .fill(Color.white.opacity(0.06))
                            .frame(width: 1)
                    }
                    .navigationSplitViewColumnWidth(min: 220, ideal: 240)
            } detail: {
                ZStack(alignment: .topTrailing) {
                    // 与主画布统一延伸至窗口顶部，消除顶部色差
                    LinearGradient(
                        colors: [theme.palette.darkBg, theme.palette.panelBg.opacity(0.65)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .ignoresSafeArea()

                    // 动态内容区域（按当前 Tab 挂载，避免隐藏页在后台持续重绘占用主线程）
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
                                    withAnimation(.easeInOut(duration: 0.18)) {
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
                            LibraryRootView(
                                initialSession: pendingReviewSession,
                                onConsumeInitialSession: {
                                    pendingReviewSession = nil
                                },
                                onImmersiveChange: { immersive in
                                    columnVisibility = immersive ? .detailOnly : .all
                                },
                                onReanalyzeSession: handleReanalyzeSession
                            )
                        } else {
                            SettingsView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                }
                .navigationTitle("")
                #if os(macOS)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                #endif
            }
            .navigationSplitViewStyle(.balanced)
            
            if let reanalysis = pendingManualRimReanalysis,
               reanalysis.sourceVideoURLs.first != nil {
                ImportWizardView(
                    videoURLs: reanalysis.sourceVideoURLs,
                    videoDuration: pendingManualRimDuration,
                    initialManualRim: true,
                    initialStep: .rim,
                    initialRotate180: reanalysis.rotate180,
                    initialSessionName: reanalysis.sessionName,
                    onConfirm: { items in
                        let sessionName = reanalysis.sessionName
                        let boundItems = items.map { item in
                            VideoTaskItem(
                                url: item.url,
                                startTime: item.startTime,
                                endTime: item.endTime,
                                rotate180: item.rotate180,
                                duration: item.duration,
                                sharedSessionName: sessionName,
                                manualRimBox: item.manualRimBox
                            )
                        }
                        pendingManualRimReanalysis = nil
                        guard !viewModel.isProcessing else {
                            showBusyAlert = true
                            return
                        }
                        if viewModel.startBatchAnalysis(items: boundItems) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                selectedTab = "dashboard"
                            }
                            startSyncTimer()
                        }
                    },
                    onCancel: {
                        pendingManualRimReanalysis = nil
                    }
                )
                .zIndex(8)
                .transition(.opacity)
            }

            if showCameraGuide {
                Color.black.opacity(0.55)
                    .ignoresSafeArea()
                    .onTapGesture {
                        dismissCameraGuide()
                    }

                CameraGuideSheet(onDismiss: dismissCameraGuide)
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
            }

            if coachMarkManager.isPresenting && canPresentCoachMark {
                CoachMarkOverlay(manager: coachMarkManager)
                    .zIndex(9)
                    .transition(.opacity)
            }

            // 启动开屏页（短暂停留后淡出）
            if showSplash {
                SplashView()
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .environmentObject(coachMarkManager)
        .preferredColorScheme(.dark) // 强制深色模式
        .frame(minWidth: 960, minHeight: 640)
        .onAppear {
            islandPresenter.attach(to: viewModel)
            if viewModel.isProcessing {
                if !isProcessing {
                    withAnimation { isProcessing = true }
                }
                if syncTimer == nil {
                    syncDashboardState(from: viewModel)
                    scheduleSyncTimer()
                }
            }

            // 首次启动：开屏淡出后自动弹出拍摄机位指南，点「知道了」后不再提示
            let hasSeenGuide = UserDefaults.standard.bool(forKey: Self.onboardingKey)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) {
                withAnimation(.easeOut(duration: 0.35)) {
                    showSplash = false
                }
                guard !hasSeenGuide else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        tryStartDashboardCoachMark()
                    }
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        showCameraGuide = true
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .replayDashboardTour)) { _ in
            replayDashboardCoachMark()
        }
        .onChange(of: selectedTab) { _, newTab in
            if newTab != "results" && columnVisibility != .all {
                columnVisibility = .all
            }
            if newTab != "dashboard", coachMarkManager.isPresenting {
                coachMarkManager.dismissWithoutCompleting()
            }
            if newTab == "dashboard", viewModel.isProcessing {
                if !isProcessing {
                    withAnimation { isProcessing = true }
                }
                syncDashboardState(from: viewModel)
                if syncTimer == nil {
                    scheduleSyncTimer()
                }
            }
        }
        .onChange(of: isProcessing) { _, processing in
            if processing, coachMarkManager.isPresenting {
                coachMarkManager.dismissWithoutCompleting()
            }
        }
        .onChange(of: coachMarkManager.currentStep) { _, step in
            ensureSidebarVisibleIfNeeded(for: step)
        }
        .onReceive(NotificationCenter.default.publisher(for: .switchAppTab)) { note in
            if let tab = note.object as? String {
                withAnimation(.easeInOut(duration: 0.2)) {
                    selectedTab = tab
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openReviewSession)) { note in
            if let session = note.object as? String, !session.isEmpty {
                pendingReviewSession = session
            }
        }
        .alert("editor_busy_alert_title".localized, isPresented: $showBusyAlert) {
            Button("editor_busy_view_progress".localized) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    selectedTab = "dashboard"
                }
            }
            Button("coach_btn_done".localized, role: .cancel) {}
        } message: {
            Text("editor_busy_alert_message".localized)
        }
        .onDisappear {
            // 只停日志同步计时器。
            // 不要在这里 detach 灵动岛：最小化窗口时 SwiftUI 也会走 onDisappear，
            // 一旦拆掉 presenter 就再也收不到状态更新，最小化后灵动岛永远不出现。
            // presenter 随视图释放时由 deinit 统一摘掉通知。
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
        scheduleSyncTimer()
    }

    private func scheduleSyncTimer() {
        let vm = viewModel
        syncTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [self] _ in
            // 审核台 / 设置页激活时不同步展示用 @State，避免根视图无谓重绘
            syncDashboardState(from: vm)

            // 如果处理完成，停止定时器
            if !vm.isProcessing {
                if isProcessing {
                    withAnimation {
                        isProcessing = false
                    }
                }
                stopSyncTimer()
            }
        }
    }

    /// 仅比较变化后再写入 @State，避免每 0.35s 无条件刷新根视图
    private func syncDashboardState(from vm: ProcessingViewModel) {
        guard selectedTab == "dashboard" else { return }

        let nextProgress = vm.progress
        if progress != nextProgress {
            progress = nextProgress
        }

        let maxLogs = UIConfig.dashboardMaxLogs
        let sourceLogs = vm.logs
        let logsToDisplay = Array(sourceLogs.suffix(maxLogs))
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
    }
    
    /// 停止日志同步定时器
    private func stopSyncTimer() {
        syncTimer?.invalidate()
        syncTimer = nil
    }
    
    private var canPresentCoachMark: Bool {
        !showSplash && !showCameraGuide && pendingManualRimReanalysis == nil
    }

    private func ensureSidebarVisibleIfNeeded(for step: CoachMarkStep?) {
        guard let step, step.targetID.requiresSidebarVisible else { return }
        if columnVisibility != .all {
            withAnimation(.easeInOut(duration: 0.25)) {
                columnVisibility = .all
            }
        }
    }

    private func tryStartDashboardCoachMark() {
        guard selectedTab == "dashboard",
              !isProcessing,
              canPresentCoachMark else {
            return
        }
        withAnimation(.easeInOut(duration: 0.25)) {
            if coachMarkManager.startIfNeeded(.dashboardOnboarding) {
                ensureSidebarVisibleIfNeeded(for: coachMarkManager.currentStep)
            }
        }
    }

    private func replayDashboardCoachMark() {
        guard !isProcessing else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            viewModel.lastSummary = nil
            selectedTab = "dashboard"
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard selectedTab == "dashboard", !isProcessing, canPresentCoachMark else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                if coachMarkManager.start(.dashboardOnboarding, force: true) {
                    ensureSidebarVisibleIfNeeded(for: coachMarkManager.currentStep)
                }
            }
        }
    }

    private func dismissCameraGuide() {
        // 只要用户看过（点「知道了」或点背景关闭），以后都不再自动弹出
        UserDefaults.standard.set(true, forKey: Self.onboardingKey)
        settings.hasSeenOnboarding = true
        withAnimation(.easeInOut(duration: 0.2)) {
            showCameraGuide = false
        }
        // 关闭拍摄指南后，紧接启动工作台气泡引导（仅首次未完成时触发）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            tryStartDashboardCoachMark()
        }
    }

    private func handleReanalyzeSession(_ request: SessionReanalysisRequest) {
        guard !viewModel.isProcessing else {
            showBusyAlert = true
            return
        }
        let source = request.source
        switch request.mode {
        case .reselectManualRim:
            pendingManualRimDuration = 0
            if let firstURL = source.sourceVideoURLs.first {
                Task {
                    let asset = AVURLAsset(url: firstURL)
                    let dur = (try? await asset.load(.duration).seconds) ?? 0
                    await MainActor.run {
                        pendingManualRimDuration = dur.isFinite ? dur : 0
                        withAnimation(.easeInOut(duration: 0.2)) {
                            pendingManualRimReanalysis = source
                        }
                    }
                }
            }
        case .reuseSavedRim, .autoRim:
            let rimBox: CGRect? = (request.mode == .reuseSavedRim) ? source.savedRimBox : nil
            Task {
                var items: [VideoTaskItem] = []
                for (idx, url) in source.sourceVideoURLs.enumerated() {
                    let asset = AVURLAsset(url: url)
                    let dur = (try? await asset.load(.duration).seconds) ?? 0
                    items.append(VideoTaskItem(
                        url: url,
                        startTime: nil,
                        endTime: nil,
                        rotate180: source.rotate180,
                        duration: dur.isFinite ? dur : 0,
                        sharedSessionName: source.sessionName,
                        manualRimBox: idx == 0 ? rimBox : nil
                    ))
                }
                await MainActor.run {
                    guard !items.isEmpty else { return }
                    if viewModel.startBatchAnalysis(items: items) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedTab = "dashboard"
                        }
                        startSyncTimer()
                    }
                }
            }
        }
    }
}

