#if os(iOS)
//
//  IOSRootView.swift
//  HighlightMoment
//
//  iOS V3 根容器：冷启动品牌页 + 一级三栏悬浮烟熏玻璃底栏（首页 / 高光 / 我的）+
//  非一级页全隐藏底栏且自带左上角圆形玻璃返回键（导入轻确认 / 实时分析 / 场次工作区 / 沉浸审片 / 导出分享）
//

import SwiftUI

struct IOSRootView: View {
    @AppStorage("ios.appearanceMode") private var appearanceModeRaw: String = IOSAppearanceMode.dark.rawValue

    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var localization = LocalizationManager.shared
    @ObservedObject private var analysisEngine = IOSAnalysisEngine.shared
    @ObservedObject private var libraryStore = IOSLibraryStore.shared
    @ObservedObject private var memoryGuard = IOSMemoryGuard.shared

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedTab: IOSPrimaryTab = .home
    @State private var showSplash: Bool = true
    @State private var navigationPath: [String] = []

    @State private var showCameraGuide: Bool = false
    @State private var showSettingsSheet: Bool = false
    @State private var showImportCover: Bool = false
    @State private var activeDraft = IOSStudioImportDraft(segments: [])

    @State private var didPerformInitialSetup: Bool = false

    #if DEBUG
    @State private var demoImportPresented: Bool = false
    @State private var demoAnalysisPresented: Bool = false
    @State private var demoReviewPresented: Bool = false
    @State private var demoExportPresented: Bool = false
    #endif

    private var isLiveAnalysisPresented: Binding<Bool> {
        Binding(
            get: {
                #if DEBUG
                if demoAnalysisPresented { return true }
                #endif
                return analysisEngine.isAnalyzing
            },
            set: { newValue in
                if !newValue {
                    #if DEBUG
                    demoAnalysisPresented = false
                    #endif
                }
            }
        )
    }

    private var isImportFlowPresented: Binding<Bool> {
        Binding(
            get: {
                #if DEBUG
                if demoImportPresented { return true }
                #endif
                return showImportCover
            },
            set: { newValue in
                if !newValue {
                    showImportCover = false
                    #if DEBUG
                    demoImportPresented = false
                    #endif
                }
            }
        )
    }

    var body: some View {
        let _ = localization.currentLanguage

        ZStack {
            NavigationStack(path: $navigationPath) {
                ZStack(alignment: .bottom) {
                    IOSObsidianAmbientCanvas()

                    activeTabView
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if navigationPath.isEmpty {
                        IOSFloatingTabDock(selection: $selectedTab)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                            .zIndex(20)
                    }
                }
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: String.self) { sessionName in
                    GameWorkspaceView(sessionName: sessionName)
                }
            }

            if showSplash {
                IOSLaunchSplashView()
                    .transition(.opacity)
                    .zIndex(100)
            }
        }
        .tint(IOSDesign.themeOrangeWarm)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showCameraGuide) {
            IOSCameraGuideSheet()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationBackground(IOSDesign.obsidianBg)
        }
        .sheet(isPresented: $showSettingsSheet) {
            IOSSettingsView(showsDoneButton: true)
                .preferredColorScheme(.dark)
        }
        .fullScreenCover(isPresented: isImportFlowPresented) {
            importPreFlightView
                .preferredColorScheme(.dark)
        }
        .fullScreenCover(isPresented: isLiveAnalysisPresented) {
            liveAnalysisStage
                .preferredColorScheme(.dark)
        }
        #if DEBUG
        .fullScreenCover(isPresented: $demoReviewPresented) {
            ClipReviewView(
                sessionName: IOSDemoPreviewData.primarySessionName,
                clipsOverride: IOSDemoPreviewData.demoClips,
                initialClipId: IOSDemoPreviewData.demoClips.first?.id,
                playersOverride: IOSDemoPreviewData.demoPlayers
            )
            .preferredColorScheme(.dark)
        }
        .fullScreenCover(isPresented: $demoExportPresented) {
            ExportHighlightSheet(
                sessionName: IOSDemoPreviewData.primarySessionName,
                selectedClip: nil,
                initialScope: .fullGame,
                initialPlayerGroupId: nil,
                demoClipsOverride: IOSDemoPreviewData.demoClips,
                demoPlayersOverride: IOSDemoPreviewData.demoPlayers,
                onNavigateToHighlights: {
                    demoExportPresented = false
                    navigationPath = []
                    selectedTab = .games
                }
            )
            .preferredColorScheme(.dark)
        }
        #endif
        .onAppear {
            configureServicesIfNeeded()
            applyDebugScreenOrSplashTimer()
        }
        .task {
            configureServicesIfNeeded()
        }
    }

    @ViewBuilder
    private var activeTabView: some View {
        switch selectedTab {
        case .home:
            HomeTabView(
                onOpenGame: { sessionName in
                    openWorkspace(sessionName)
                },
                onSwitchToGames: {
                    withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                        selectedTab = .games
                    }
                },
                onOpenCameraGuide: {
                    showCameraGuide = true
                },
                onPresentImport: { draft in
                    activeDraft = draft
                    analysisEngine.setDraft(draft)
                    showImportCover = true
                },
                onResumeCheckpoint: {
                    analysisEngine.resumeFromCheckpoint()
                }
            )
        case .games:
            HighlightsGamesTabView(
                onOpenGame: { sessionName in
                    openWorkspace(sessionName)
                },
                onSwitchToHome: {
                    withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                        selectedTab = .home
                    }
                }
            )
        case .me:
            MeTabView(
                onOpenCameraGuide: {
                    showCameraGuide = true
                },
                onOpenSettings: {
                    showSettingsSheet = true
                }
            )
        }
    }

    @ViewBuilder
    private var importPreFlightView: some View {
        #if DEBUG
        if demoImportPresented {
            StudioImportSheetView(
                draft: $activeDraft,
                initialPreviewFrame: IOSDemoPreviewData.demoHeroPreviewImage,
                onStart: { finalizedDraft in
                    demoImportPresented = false
                    showImportCover = false
                    analysisEngine.startAnalysis(draft: finalizedDraft)
                },
                onCancel: {
                    demoImportPresented = false
                    showImportCover = false
                }
            )
        } else {
            StudioImportSheetView(
                draft: $activeDraft,
                initialPreviewFrame: analysisEngine.previewFrame,
                onStart: { finalizedDraft in
                    showImportCover = false
                    analysisEngine.startAnalysis(draft: finalizedDraft)
                },
                onCancel: {
                    showImportCover = false
                }
            )
        }
        #else
        StudioImportSheetView(
            draft: $activeDraft,
            initialPreviewFrame: analysisEngine.previewFrame,
            onStart: { finalizedDraft in
                showImportCover = false
                analysisEngine.startAnalysis(draft: finalizedDraft)
            },
            onCancel: {
                showImportCover = false
            }
        )
        #endif
    }

    @ViewBuilder
    private var liveAnalysisStage: some View {
        #if DEBUG
        if demoAnalysisPresented {
            StudioAnalysisProgressView(
                progressState: IOSDemoPreviewData.demoProgressState,
                liveGoalFeed: IOSDemoPreviewData.demoLiveGoalFeed,
                elapsedSecondsOverride: 74,
                onPause: {},
                onResume: {},
                onBackToHome: { demoAnalysisPresented = false },
                onStop: { demoAnalysisPresented = false }
            )
        } else {
            StudioAnalysisProgressView(
                progressState: analysisEngine.progressState,
                liveGoalFeed: analysisEngine.liveGoalFeed,
                onPause: { analysisEngine.pause() },
                onResume: { analysisEngine.resume() },
                onBackToHome: { analysisEngine.stop() },
                onStop: { analysisEngine.stop() }
            )
        }
        #else
        StudioAnalysisProgressView(
            progressState: analysisEngine.progressState,
            liveGoalFeed: analysisEngine.liveGoalFeed,
            onPause: { analysisEngine.pause() },
            onResume: { analysisEngine.resume() },
            onBackToHome: { analysisEngine.stop() },
            onStop: { analysisEngine.stop() }
        )
        #endif
    }

    private func openWorkspace(_ sessionName: String) {
        if navigationPath.last == sessionName { return }
        withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
            navigationPath = [sessionName]
        }
    }

    private func configureServicesIfNeeded() {
        guard !didPerformInitialSetup else { return }
        didPerformInitialSetup = true

        memoryGuard.start()
        IOSPhotoLibraryExportService.shared.pruneExpiredExports()

        analysisEngine.onSingleClipCreated = { payload in
            IOSLibraryStore.shared.ingestAnalyzedClips(
                sessionName: payload.sessionName,
                payloads: [payload]
            )
        }
        analysisEngine.onClipsReady = { sessionName, payloads in
            IOSLibraryStore.shared.ingestAnalyzedClips(
                sessionName: sessionName,
                payloads: payloads
            )
        }
        analysisEngine.onAnalysisCompleted = { summary in
            IOSHaptics.success()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                openWorkspace(summary.sessionName)
            }
        }
        analysisEngine.refreshPendingCheckpoint()
    }

    private func applyDebugScreenOrSplashTimer() {
        #if DEBUG
        if let screen = IOSDemoScreen.active {
            IOSDemoPreviewData.seedInMemoryImagesIfNeeded()
            switch screen {
            case .splash:
                showSplash = true
                return
            case .empty, .home:
                showSplash = false
                selectedTab = .home
            case .games:
                showSplash = false
                selectedTab = .games
            case .me:
                showSplash = false
                selectedTab = .me
            case .guide:
                showSplash = false
                selectedTab = .home
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    showCameraGuide = true
                }
            case .importFlow:
                showSplash = false
                selectedTab = .home
                activeDraft = IOSDemoPreviewData.demoImportDraft
                demoImportPresented = true
            case .analysis:
                showSplash = false
                selectedTab = .home
                demoAnalysisPresented = true
            case .workspace:
                showSplash = false
                selectedTab = .games
                navigationPath = [IOSDemoPreviewData.primarySessionName]
            case .review:
                showSplash = false
                selectedTab = .games
                demoReviewPresented = true
            case .export:
                showSplash = false
                selectedTab = .games
                navigationPath = [IOSDemoPreviewData.primarySessionName]
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    demoExportPresented = true
                }
            }
            return
        }
        #endif

        // 正常冷启动：短暂展示品牌启动页后平滑淡入首页
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) {
            withAnimation(IOSMotion.adaptive(.easeOut(duration: 0.35), reduceMotion: reduceMotion)) {
                showSplash = false
            }
        }
    }
}
#endif
