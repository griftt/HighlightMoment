#if os(iOS)
//
//  IOSRootView.swift
//  HighlightMoment
//
//  iOS V1 根容器：三栏浮层导航（工作台 / 精彩库 / 设置）、外观模式切换与全局服务接线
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

    @State private var selectedTab: IOSTab = .studio
    @State private var librarySessionToOpen: String?
    @State private var isImmersiveReviewPresented: Bool = false
    @State private var didPerformInitialSetup: Bool = false

    private var appearanceMode: IOSAppearanceMode {
        IOSAppearanceMode(rawValue: appearanceModeRaw) ?? .dark
    }

    var body: some View {
        // 引用 currentLanguage 以确保语言切换时即时刷新根视图层级
        let _ = localization.currentLanguage

        ZStack(alignment: .bottom) {
            IOSGlassBackground()

            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !isImmersiveReviewPresented {
                IOSFloatingTabBar(selection: $selectedTab)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .bottom).combined(with: .opacity)
                    )
                    .zIndex(10)
            }
        }
        .tint(themeManager.palette.accent)
        .preferredColorScheme(appearanceMode.colorScheme)
        .animation(
            IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion),
            value: isImmersiveReviewPresented
        )
        .onAppear {
            configureServicesIfNeeded()
        }
        .task {
            configureServicesIfNeeded()
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .studio:
            StudioView(
                onOpenLibrary: { sessionName in
                    librarySessionToOpen = sessionName
                    withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                        selectedTab = .library
                    }
                }
            )
        case .library:
            LibraryView(
                selectedSessionName: $librarySessionToOpen,
                isImmersiveReviewPresented: $isImmersiveReviewPresented,
                onSwitchToStudio: {
                    withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                        selectedTab = .studio
                    }
                }
            )
        case .settings:
            IOSSettingsView()
        }
    }

    private func configureServicesIfNeeded() {
        guard !didPerformInitialSetup else { return }
        didPerformInitialSetup = true

        // 显式激活内存告警监听与导出缓存过期清理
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
        analysisEngine.refreshPendingCheckpoint()
    }
}
#endif
