//
//  DashboardContent.swift
//  HighlightMoment
//
//  升级版：真拖拽多视频队列、AI 锁筐预览、实时进球卡片流、完成结算页与错误诊断

import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
import AVFoundation
#endif

struct DashboardContent: View {
    @EnvironmentObject var localization: LocalizationManager
    @Binding var isProcessing: Bool
    @Binding var progress: Double
    @Binding var logs: [LogEntry]
    @ObservedObject var viewModel: ProcessingViewModel
    @ObservedObject private var settings = SettingsService.shared
    @ObservedObject private var resultsViewModel = ResultsViewModel.shared
    @ObservedObject private var theme = ThemeManager.shared
    @Binding var startTime: Date
    let onStartProcessing: () -> Void
    let onOpenLibrary: () -> Void
    let onShowCameraGuide: () -> Void
    
    @AppStorage("ui.dashboardMaxLogs") var maxLogs: Int = 50
    @AppStorage("ui.logLineLimit") var logLineLimit: Int = 2
    // 与 SettingsService 共用同一 UserDefaults key，保证 HUD 顶栏与设置页双向实时同步
    @AppStorage(LiveVisionSettings.liveVisionPreviewKey) private var liveVisionPreviewEnabled: Bool = LiveVisionSettings.liveVisionPreviewDefault
    @AppStorage(LiveVisionSettings.goalFlyCaptureKey) private var goalFlyEnabled: Bool = LiveVisionSettings.goalFlyCaptureDefault
    @AppStorage("ui.liveVisionPace") private var liveVisionPace: Double = 0.0
    
    @State private var isHovering = false
    @State private var isDropTargeted = false
    @State private var isPauseHovering = false
    @State private var isStopHovering = false
    @State private var showDebugLogs = false
    @State private var matrixRipples: [MatrixRipple] = []

    // 实时视觉 / 进球飞入动画（坐标均基于 "hudSpace"）
    @State private var previewFrameRect: CGRect = .zero
    @State private var trayPadRect: CGRect = .zero
    @State private var goalFlashToken: Int = 0

    // 导入预处理弹窗状态
    @State private var showImportDialog = false
    @State private var selectedVideoURLs: [URL] = []
    @State private var primaryVideoDuration: Double = 0
    
    var body: some View {
        ZStack {
            if showImportDialog, !selectedVideoURLs.isEmpty {
                // 选完视频进入二级页面：导入向导
                ImportWizardView(
                    videoURLs: selectedVideoURLs,
                    videoDuration: primaryVideoDuration,
                    onConfirm: { items in
                        showImportDialog = false
                        selectedVideoURLs = []
                        if viewModel.startBatchAnalysis(items: items) {
                            onStartProcessing()
                        }
                    },
                    onCancel: {
                        showImportDialog = false
                        selectedVideoURLs = []
                    }
                )
                .transition(.opacity)
            } else if isProcessing {
                processingHUD
            } else if let summary = viewModel.lastSummary {
                completionSummaryView(summary: summary)
            } else {
                idleImportView
            }
        }
        .animation(.easeInOut(duration: 0.25), value: showImportDialog)
        .onReceive(NotificationCenter.default.publisher(for: .openImportVideoPanel)) { _ in
            if !isProcessing {
                openFilePanel()
            }
        }
    }
    
    // MARK: - 1. 空闲导入态（暗暖字符矩阵 + 点击波纹 + 哑光炭黑主卡片）

    private var idleImportView: some View {
        ZStack {
            if theme.enableMatrixBackground {
                AmbientMatrixRippleBackground(
                    ripples: matrixRipples,
                    isDropTargeted: isDropTargeted,
                    showLegendSilhouettes: true
                )
                .allowsHitTesting(false)
            } else {
                theme.palette.darkBg
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            VStack(spacing: 18) {
                if let err = viewModel.errorMessage {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.brandRed)
                        Text(err)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white)
                        Spacer()
                        Button(action: { viewModel.errorMessage = nil }) {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.desktopHover)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color.brandRed.opacity(0.18))
                    .cornerRadius(12)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.brandRed.opacity(0.45), lineWidth: 1)
                    )
                    .frame(maxWidth: 660)
                }

                let accentColor: Color = isDropTargeted ? .neonBlue : .brandOrange
                let isHighlighted = isHovering || isDropTargeted

                VStack(alignment: .leading, spacing: 14) {
                    // 顶部问候标题行
                    HStack(spacing: 9) {
                        Image(systemName: "basketball.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [Color(red: 1.0, green: 0.62, blue: 0.34), .brandOrange],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                        Text(localization.isChinese ? "准备剪辑哪场球？" : "Ready to clip your game?")
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundColor(.white.opacity(0.95))
                    }
                    .padding(.leading, 4)

                    // 中央哑光炭黑圆角主面板
                    VStack(alignment: .leading, spacing: 14) {
                        // 面板顶栏：机位指南入口
                        HStack(spacing: 10) {
                            Spacer()

                            Button(action: onShowCameraGuide) {
                                HStack(spacing: 6) {
                                    Image(systemName: "camera.viewfinder")
                                        .foregroundColor(.brandOrange)
                                        .font(.system(size: 11.5, weight: .semibold))
                                    Text(localization.t("guide_open_btn"))
                                }
                            }
                            .buttonStyle(.app(.tinted, size: .compact))
                            .focusEffectDisabled()
                            .coachMarkTarget(.dashboardCameraGuide, cornerRadius: 8, padding: 6)
                        }

                        // 核心拖拽导入内卡片（含半场球场暗纹 + 实心橙主胶囊）
                        Button(action: openFilePanel) {
                            ZStack {
                                // 极细腻的篮球半场几何线框水印
                                CourtBlueprintWatermark(
                                    tint: isHighlighted ? accentColor : .white,
                                    opacity: isHighlighted ? 0.11 : 0.045
                                )
                                .allowsHitTesting(false)

                                // 顶部聚光微光
                                RadialGradient(
                                    colors: [
                                        accentColor.opacity(isHighlighted ? 0.16 : 0.07),
                                        Color.clear
                                    ],
                                    center: .top,
                                    startRadius: 10,
                                    endRadius: 240
                                )
                                .allowsHitTesting(false)

                                VStack(spacing: 14) {
                                    ZStack {
                                        Circle()
                                            .fill(accentColor.opacity(isHighlighted ? 0.22 : 0.12))
                                            .frame(width: 54, height: 54)
                                        Circle()
                                            .strokeBorder(accentColor.opacity(isHighlighted ? 0.65 : 0.30), lineWidth: 1)
                                            .frame(width: 54, height: 54)
                                        Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "plus")
                                            .font(.system(size: 22, weight: .semibold))
                                            .foregroundColor(isDropTargeted ? .neonBlue : .brandOrange)
                                    }

                                    VStack(spacing: 5) {
                                        Text(isDropTargeted ? localization.t("dashboard_drop_release") : localization.t("dashboard_import_title"))
                                            .font(.system(size: 18, weight: .semibold))
                                            .foregroundColor(.white)
                                        Text(localization.t("dashboard_import_subtitle"))
                                            .font(.system(size: 12.5))
                                            .foregroundColor(.white.opacity(0.60))
                                    }

                                    HStack(spacing: 8) {
                                        Image(systemName: "folder.badge.plus")
                                            .font(.system(size: 12, weight: .semibold))
                                        Text(localization.isChinese ? "选择比赛视频" : "Browse Videos")
                                            .font(.system(size: 12.5, weight: .semibold))
                                        Text("⌘O")
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(Color.black.opacity(0.22))
                                            .cornerRadius(4)
                                    }
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(
                                        LinearGradient(
                                            colors: [Color.brandOrangeLight.opacity(0.95), Color.brandOrangeDeep],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                                    )
                                    .shadow(color: Color.brandOrange.opacity(0.26), radius: 8, y: 3)

                                    Text("\(localization.t("dashboard_import_batch_hint")) · \(localization.t("dashboard_format_hint"))")
                                        .font(.system(size: 11))
                                        .foregroundColor(.white.opacity(0.36))
                                        .lineLimit(1)
                                        .padding(.horizontal, 16)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 236)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(
                                        Color(red: 0.105, green: 0.102, blue: 0.106)
                                            .opacity(isDropTargeted ? 0.98 : (isHovering ? 0.94 : 0.88))
                                    )
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: isHighlighted
                                                ? [accentColor.opacity(0.75), accentColor.opacity(0.28)]
                                                : [Color.white.opacity(0.14), Color.white.opacity(0.05)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        ),
                                        lineWidth: isDropTargeted ? 1.5 : 1
                                    )
                            )
                            .scaleEffect(isDropTargeted ? 1.012 : (isHovering ? 1.004 : 1.0))
                            .animation(.easeOut(duration: 0.18), value: isHovering)
                            .animation(.easeOut(duration: 0.15), value: isDropTargeted)
                        }
                        .buttonStyle(.desktopHover)
                        .focusEffectDisabled()
                        .coachMarkTarget(.dashboardImportZone, cornerRadius: 14, padding: 6)
                        .onHover { hovering in isHovering = hovering }
                        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                            handleDrop(providers: providers)
                        }

                        // 底部精简参数条
                        HStack(spacing: 8) {
                            Spacer(minLength: 4)

                            HStack(spacing: 12) {
                                HStack(spacing: 5) {
                                    Text(detectionModeLabel)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(.white.opacity(0.65))
                                    Text(trackerBadgeText)
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundColor(.brandOrange.opacity(0.9))
                                }

                                Rectangle()
                                    .fill(Color.white.opacity(0.12))
                                    .frame(width: 1, height: 11)

                                Text(localization.isChinese
                                     ? String(format: "单球 %.1fs", settings.clipLeadSeconds + settings.clipTrailSeconds)
                                     : String(format: "Clip %.1fs", settings.clipLeadSeconds + settings.clipTrailSeconds))
                                    .font(.system(size: 11, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundColor(.white.opacity(0.55))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.035))
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
                            )
                        }
                    }
                    .padding(18)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(theme.palette.panelBg.opacity(0.92))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.14), Color.white.opacity(0.05)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    )
                    .shadow(color: .black.opacity(0.55), radius: 32, y: 14)
                    .overlay(alignment: .topTrailing) {
                        PixelCourtPets(mode: .idle)
                            .offset(x: -22, y: -39)
                    }
                }
                .frame(maxWidth: 660)
                .padding(.horizontal, 40)
            }
            .padding(.vertical, 24)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(
            SpatialTapGesture()
                .onEnded { value in
                    triggerMatrixRipple(at: value.location)
                }
        )
    }

    private var detectionModeLabel: String {
        switch settings.detectionSensitivity {
        case "strict": return localization.t("settings_mode_strict")
        case "highRecall": return localization.t("settings_mode_loose")
        default: return localization.t("settings_mode_balanced")
        }
    }

    private var trackerBadgeText: String {
        switch settings.ballTracker {
        case "ocSort": return "OC-SORT"
        case "byteTrack": return "ByteTrack"
        default: return "Legacy"
        }
    }

    private func triggerMatrixRipple(at location: CGPoint) {
        let now = Date().timeIntervalSinceReferenceDate
        matrixRipples.removeAll { now - $0.createdAt > AmbientMatrixRippleBackground.rippleDuration }
        matrixRipples.append(MatrixRipple(origin: location, createdAt: now))
    }
    
    // MARK: - 2. 分析进行中 HUD（与首页同源的字符矩阵 + 点击波纹 + 哑光主卡片 + 像素投篮双萌宠）
    
    private var processingHUD: some View {
        ZStack {
            if theme.enableMatrixBackground {
                AmbientMatrixRippleBackground(
                    ripples: matrixRipples,
                    isDropTargeted: false
                )
                .allowsHitTesting(false)
            } else {
                theme.palette.darkBg
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            ScrollView {
                VStack(spacing: 0) {
                    // 顶部迷你像素球场：剧场模式下收窄，让出大画幅视频
                    PixelCourtPets(
                        mode: viewModel.isPaused ? .paused : .analyzing,
                        goalsCount: viewModel.generatedClips.count,
                        trackWidth: liveVisionPreviewEnabled ? 300 : 380
                    )
                    .padding(.bottom, liveVisionPreviewEnabled ? -6 : -2)
                    .zIndex(2)

                    // 主哑光炭黑圆角玻璃工作台面板（与首页主面板同源质感）
                    VStack(spacing: liveVisionPreviewEnabled ? 10 : 18) {
                        processingTopBar

                        if liveVisionPreviewEnabled {
                            theaterProcessingLayout
                        } else {
                            classicProcessingLayout
                        }
                    }
                    .padding(liveVisionPreviewEnabled ? 12 : 20)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(theme.palette.panelBg.opacity(0.90))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.brandOrange.opacity(0.28),
                                        Color.white.opacity(0.10),
                                        Color.white.opacity(0.04)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    )
                    .shadow(color: .black.opacity(0.55), radius: 30, y: 14)
                }
                .padding(.horizontal, liveVisionPreviewEnabled ? 14 : 28)
                .padding(.vertical, liveVisionPreviewEnabled ? 10 : 20)
                .frame(maxWidth: liveVisionPreviewEnabled ? .infinity : 1280)
                .frame(maxWidth: .infinity)
                .animation(.easeInOut(duration: 0.22), value: liveVisionPreviewEnabled)
            }
        }
        .coordinateSpace(name: "hudSpace")
        .overlay {
            GoalFlyOverlay(
                items: viewModel.capturedGoals,
                startRect: previewFrameRect,
                endRect: trayPadRect,
                enabled: goalFlyEnabled && liveVisionPreviewEnabled,
                onLanded: { id in
                    viewModel.markGoalLanded(id)
                }
            )
        }
        .contentShape(Rectangle())
        .simultaneousGesture(
            SpatialTapGesture()
                .onEnded { value in
                    triggerMatrixRipple(at: value.location)
                }
        )
        .onChange(of: viewModel.capturedGoals.count) { _, _ in
            goalFlashToken += 1
        }
        .onChange(of: liveVisionPreviewEnabled) { _, _ in
            // 布局切换后重新采样画面/托盘锚点
            previewFrameRect = .zero
            trayPadRect = .zero
        }
        .onAppear {
            // 设置页改动后回到分析页时，把最新视觉开关/节奏同步给正在运行的任务
            viewModel.applyVisualEffectsEnabled()
            viewModel.applyLiveVisionPaceRate()
        }
    }

    // MARK: - 分析中 HUD 布局
    // 剧场模式（识别可视化开启）：超大视频监看 + 220pt 右侧审核台托盘 + 紧凑控制条；
    // 经典模式（关闭识别可视化）：原紧凑静态预览 + 进度圆环，无需重启任务即可来回切换。

    private var landedGoals: [CapturedGoalItem] {
        viewModel.capturedGoals.filter(\.isLanded)
    }

    private var liveVisionMonitor: some View {
        LiveVisionMonitor(
            livePreview: viewModel.livePreview,
            fallbackPreview: viewModel.currentVideoPreview,
            fallbackRimBox: viewModel.calibratedRimBox,
            isPaused: viewModel.isPaused,
            liveVisionEnabled: liveVisionPreviewEnabled,
            goalFlashToken: goalFlashToken,
            onFrameRectChange: { rect in
                previewFrameRect = rect
            }
        )
    }

    private var theaterProcessingLayout: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 10) {
                liveVisionMonitor
                theaterControlStrip
                processingLiveLogsDrawer
            }
            .frame(maxWidth: .infinity)

            ReviewTrayRail(
                items: landedGoals,
                onOpenReview: { item in
                    openReview(for: item)
                },
                onViewAll: {
                    openFullReviewStation()
                },
                onPadRectChange: { rect in
                    trayPadRect = rect
                }
            )
            .frame(width: 220)
        }
    }

    private var classicProcessingLayout: some View {
        VStack(spacing: 18) {
            HStack(spacing: 20) {
                processingProgressCard
                staticVisionMonitor
            }
            .fixedSize(horizontal: false, vertical: true)

            processingStatsAndControls
            processingLiveLogsDrawer
        }
    }

    private var staticPreviewVideoSize: CGSize {
        if let preview = viewModel.currentVideoPreview,
           preview.size.width > 0, preview.size.height > 0 {
            return preview.size
        }
        return CGSize(width: 16, height: 9)
    }

    private var staticVisionMonitor: some View {
        let rimLocked = viewModel.calibratedRimBox != nil
        let borderColors: [Color] = rimLocked
            ? [Color.neonGreen.opacity(0.55), Color.brandOrange.opacity(0.25)]
            : [Color.brandOrange.opacity(0.45), Color.white.opacity(0.08)]
        return ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.black.opacity(0.55))

            GeometryReader { geo in
                let size = geo.size
                let fit = AspectFit.rect(videoSize: staticPreviewVideoSize, in: size)
                ZStack(alignment: .topLeading) {
                    if let preview = viewModel.currentVideoPreview {
                        Image(platformImage: preview)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: fit.width, height: fit.height)
                            .clipped()
                            .position(x: fit.midX, y: fit.midY)

                        if let rim = viewModel.calibratedRimBox {
                            let rect = AspectFit.pixelRect(normalized: rim, in: fit)
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(Color.neonGreen, lineWidth: 2.5)
                                .background(Color.neonGreen.opacity(0.16))
                                .shadow(color: Color.neonGreen.opacity(0.65), radius: 8)
                                .frame(width: max(18, rect.width), height: max(14, rect.height))
                                .position(x: rect.midX, y: rect.midY)
                        }
                    } else {
                        VStack(spacing: 10) {
                            ProgressView()
                                .tint(.brandOrange)
                            Text(localization.t("live_vision_loading"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .frame(width: size.width, height: size.height)
                    }
                }
                .frame(width: size.width, height: size.height)
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .frame(maxWidth: 780)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: borderColors, startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1.2
                )
        )
        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
    }

    // MARK: - 剧场模式紧凑控制条（进度 + 细渐变条 + 统计 + 控制按钮）

    private var theaterControlStrip: some View {
        ViewThatFits(in: .horizontal) {
            theaterControlStripRow
            theaterControlStripStacked
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.black.opacity(0.34))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.brandOrange.opacity(0.24), Color.white.opacity(0.07)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
    }

    private var theaterControlStripRow: some View {
        HStack(spacing: 12) {
            theaterProgressCluster(barMinWidth: 120, barIdealWidth: 200, barMaxWidth: 280)

            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 1, height: 28)

            theaterGoalStat
            theaterFPSStat
            theaterStageStat

            Spacer(minLength: 4)

            theaterControlButtons
        }
    }

    private var theaterControlStripStacked: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                theaterProgressCluster(barMinWidth: 80, barIdealWidth: 140, barMaxWidth: 220)
                Spacer(minLength: 4)
                theaterControlButtons
            }
            HStack(spacing: 14) {
                theaterGoalStat
                Spacer(minLength: 4)
                theaterFPSStat
                Spacer(minLength: 4)
                theaterStageStat
            }
        }
    }

    private func theaterProgressCluster(
        barMinWidth: CGFloat,
        barIdealWidth: CGFloat,
        barMaxWidth: CGFloat
    ) -> some View {
        let percent = Int((max(0, min(1, progress)) * 100).rounded())
        let fraction = CGFloat(max(0.005, min(1, progress)))
        return HStack(alignment: .center, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("\(percent)")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.white)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.18), value: percent)
                Text("%")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundColor(.brandOrange.opacity(0.95))
            }
            VStack(alignment: .leading, spacing: 4) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.09))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [.brandOrangeLight, .brandOrange, .brandRed],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(4, geo.size.width * fraction))
                            .shadow(color: .brandOrange.opacity(0.55), radius: 5)
                    }
                }
                .frame(height: 6)
                .frame(minWidth: barMinWidth, idealWidth: barIdealWidth, maxWidth: barMaxWidth)
                .animation(.easeOut(duration: 0.2), value: progress)

                HStack(spacing: 4) {
                    Image(systemName: "scope")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundColor(.white.opacity(0.32))
                    Text(localization.t("dashboard_percent"))
                        .font(.system(size: 8, weight: .semibold))
                        .tracking(1.0)
                        .foregroundColor(.white.opacity(0.38))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if viewModel.isPaused {
                        Text(localization.t("live_vision_paused"))
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
    }

    private func theaterStat(icon: String, color: Color, label: String, value: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(color)
            VStack(alignment: .leading, spacing: 0) {
                Text(value)
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(label)
                    .font(.system(size: 8, weight: .semibold))
                    .tracking(0.6)
                    .foregroundColor(.white.opacity(0.42))
                    .lineLimit(1)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var theaterGoalStat: some View {
        theaterStat(
            icon: "basketball.fill",
            color: .brandOrange,
            label: localization.t("dashboard_stat_goals"),
            value: "\(viewModel.generatedClips.count)"
        )
    }

    private var theaterFPSStat: some View {
        theaterStat(
            icon: "bolt.horizontal.fill",
            color: .neonBlue,
            label: localization.t("dashboard_stat_fps"),
            value: "\(Int(viewModel.currentFPS.rounded()))"
        )
    }

    private var theaterStageStat: some View {
        theaterStat(
            icon: "info.circle",
            color: stageColor,
            label: localization.t("dashboard_stat_status"),
            value: localization.t(viewModel.currentStageKey)
        )
    }

    private var theaterControlButtons: some View {
        HStack(spacing: 8) {
            Button(action: togglePause) {
                HStack(spacing: 5) {
                    Image(systemName: viewModel.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 10.5, weight: .bold))
                    Text(viewModel.isPaused ? localization.t("dashboard_resume") : localization.t("dashboard_pause"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Color.brandOrange.opacity(0.16))
                .foregroundColor(.brandOrange)
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(Color.brandOrange.opacity(0.42), lineWidth: 1))
            }
            .buttonStyle(.desktopHover)
            .focusEffectDisabled()

            Button(action: terminateAnalysis) {
                HStack(spacing: 5) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 9.5, weight: .bold))
                    Text(localization.t("dashboard_terminate"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Color.brandRed.opacity(0.15))
                .foregroundColor(.brandRed)
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(Color.brandRed.opacity(0.4), lineWidth: 1))
            }
            .buttonStyle(.desktopHover)
            .focusEffectDisabled()
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func togglePause() {
        if viewModel.isPaused {
            viewModel.resume()
        } else {
            viewModel.pause()
        }
    }

    private func terminateAnalysis() {
        viewModel.stop()
        withAnimation { isProcessing = false }
    }

    private func toggleLiveVision() {
        let next = !liveVisionPreviewEnabled
        withAnimation(.easeInOut(duration: 0.22)) {
            liveVisionPreviewEnabled = next
            settings.liveVisionPreview = next
        }
        // 关闭识别可视化时立即恢复全速；开启时按已选节奏生效
        viewModel.applyLiveVisionPaceRate()
        viewModel.applyVisualEffectsEnabled()
    }

    private func selectLiveVisionPace(_ value: Double) {
        withAnimation(.easeOut(duration: 0.16)) {
            liveVisionPace = value
        }
        viewModel.setLiveVisionPace(value)
    }

    private func toggleGoalFly() {
        let next = !goalFlyEnabled
        withAnimation(.easeOut(duration: 0.16)) {
            goalFlyEnabled = next
            settings.goalFlyCapture = next
        }
        viewModel.applyVisualEffectsEnabled()
    }

    private func openReview(for item: CapturedGoalItem) {
        openFullReviewStation()
    }

    private func openFullReviewStation() {
        if let session = viewModel.activeSessionName, !session.isEmpty {
            NotificationCenter.default.post(name: .openReviewSession, object: session)
        }
        NotificationCenter.default.post(name: .switchAppTab, object: "results")
    }

    private var processingTopBar: some View {
        let rimLocked = viewModel.calibratedRimBox != nil
        let statusColor: Color = rimLocked ? .neonGreen : .brandOrange
        return HStack(spacing: 10) {
            HStack(spacing: 7) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 7, height: 7)
                    .shadow(color: statusColor.opacity(0.8), radius: 5)
                Text(rimLocked
                     ? localization.t("dashboard_rim_locked")
                     : localization.t("dashboard_rim_calibrating"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.92))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.06))
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(statusColor.opacity(0.28), lineWidth: 1))

            if viewModel.taskQueue.count > 1 {
                HStack(spacing: 6) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 10.5))
                        .foregroundColor(.brandOrange)
                    Text(localization.t("dashboard_batch_progress", viewModel.currentTaskIndex + 1, viewModel.taskQueue.count))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.88))
                    if viewModel.currentTaskIndex < viewModel.taskQueue.count {
                        Text("· \(viewModel.taskQueue[viewModel.currentTaskIndex].fileName)")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.05))
                .clipShape(Capsule())
            }

            Spacer()

            HStack(spacing: 6) {
                hudTogglePill(
                    icon: liveVisionPreviewEnabled ? "eye.fill" : "eye.slash.fill",
                    title: localization.t("hud_live_toggle_title"),
                    isOn: liveVisionPreviewEnabled,
                    activeColor: .neonGreen,
                    help: localization.t("hud_live_toggle_help"),
                    action: toggleLiveVision
                )
                hudTogglePill(
                    icon: "sparkles",
                    title: localization.t("hud_fly_toggle_title"),
                    isOn: goalFlyEnabled,
                    activeColor: .brandOrange,
                    help: localization.t("hud_fly_toggle_help"),
                    action: toggleGoalFly
                )
                paceControl
            }

            HStack(spacing: 5) {
                Text(trackerBadgeText)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.brandOrange)
                Text("·")
                    .foregroundColor(.white.opacity(0.3))
                Text(viewModel.isPaused ? (localization.isChinese ? "已暂停" : "PAUSED") : "LIVE")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(viewModel.isPaused ? .secondary : .neonGreen)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Color.black.opacity(0.28))
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        }
    }

    private func hudTogglePill(
        icon: String,
        title: String,
        isOn: Bool,
        activeColor: Color,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                Circle()
                    .fill(isOn ? activeColor : Color.white.opacity(0.25))
                    .frame(width: 5, height: 5)
                    .shadow(color: isOn ? activeColor.opacity(0.85) : .clear, radius: 3)
            }
            .foregroundColor(isOn ? .white : .white.opacity(0.55))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(isOn ? activeColor.opacity(0.20) : Color.white.opacity(0.05))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(
                        isOn ? activeColor.opacity(0.56) : Color.white.opacity(0.12),
                        lineWidth: 1
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(isOn ? localization.t("hud_toggle_on") : localization.t("hud_toggle_off")))
        .animation(.easeOut(duration: 0.16), value: isOn)
    }

    private var paceControl: some View {
        HStack(spacing: 1) {
            Image(systemName: "speedometer")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundColor(liveVisionPace > 0.001 ? .brandOrange : .white.opacity(0.55))
                .padding(.leading, 5)
                .padding(.trailing, 2)
            ForEach([0.0, 2.0, 1.0], id: \.self) { value in
                let selected = abs(liveVisionPace - value) < 0.001
                Button {
                    selectLiveVisionPace(value)
                } label: {
                    Text(paceLabel(for: value))
                        .font(.system(size: 10, weight: selected ? .bold : .semibold, design: .rounded))
                        .foregroundColor(selected ? .white : .white.opacity(0.55))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(selected ? Color.brandOrange.opacity(0.28) : Color.clear)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(paceLabel(for: value)))
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(.vertical, 1)
        .padding(.trailing, 2)
        .background(Color.black.opacity(0.28))
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        .opacity(liveVisionPreviewEnabled ? 1 : 0.45)
        .disabled(!liveVisionPreviewEnabled)
        .help(localization.t("hud_pace_help"))
        .animation(.easeOut(duration: 0.16), value: liveVisionPace)
    }

    private func paceLabel(for value: Double) -> String {
        if abs(value - 1.0) < 0.001 {
            return localization.t("hud_pace_1x")
        }
        if abs(value - 2.0) < 0.001 {
            return localization.t("hud_pace_2x")
        }
        return localization.t("hud_pace_full")
    }

    private var processingProgressCard: some View {
        ZStack {
            RadialGradient(
                colors: [
                    Color.brandOrange.opacity(viewModel.isPaused ? 0.05 : 0.14),
                    Color.clear
                ],
                center: .center,
                startRadius: 12,
                endRadius: 120
            )

            Circle()
                .stroke(
                    Color.white.opacity(0.08),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 6])
                )
                .frame(width: 212, height: 212)

            Circle()
                .stroke(Color.white.opacity(0.07), lineWidth: 9)
                .frame(width: 184, height: 184)

            Circle()
                .trim(from: 0, to: max(0.01, progress))
                .stroke(
                    AngularGradient(
                        colors: [.brandOrangeLight, .brandOrange, .brandRed, .brandOrangeLight],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: 9, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .frame(width: 184, height: 184)
                .shadow(color: .brandOrange.opacity(0.45), radius: 14)

            VStack(spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(Int(progress * 100))")
                        .font(.system(size: 50, weight: .light, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.white)
                        .contentTransition(.numericText())
                    Text("%")
                        .font(.system(size: 16, weight: .medium, design: .rounded))
                        .foregroundColor(.brandOrange.opacity(0.9))
                }
                Text(localization.t("dashboard_percent"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(1.4)
                    .foregroundColor(.white.opacity(0.5))
            }
        }
        .frame(width: 248)
        .frame(maxHeight: .infinity)
        .padding(.vertical, 16)
        .background(Color.black.opacity(0.28))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private var processingStatsAndControls: some View {
        HStack(spacing: 12) {
            HudStatBox(label: localization.t("dashboard_stat_goals"), value: "\(viewModel.generatedClips.count)", icon: "basketball.fill", color: .brandOrange)
                .frame(maxWidth: .infinity)
            HudStatBox(label: localization.t("dashboard_stat_fps"), value: "\(Int(viewModel.currentFPS.rounded()))", icon: "bolt.horizontal.fill", color: .neonBlue)
                .frame(maxWidth: .infinity)
            HudStatBox(label: localization.t("dashboard_stat_status"), value: localization.t(viewModel.currentStageKey), icon: "info.circle", color: stageColor)
                .frame(maxWidth: .infinity)

            HStack(spacing: 10) {
                Button(action: {
                    if viewModel.isPaused { viewModel.resume() } else { viewModel.pause() }
                }) {
                    VStack(spacing: 7) {
                        Image(systemName: viewModel.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 15, weight: .semibold))
                        Text(viewModel.isPaused ? localization.t("dashboard_resume") : localization.t("dashboard_pause"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .frame(width: 104, height: 78)
                    .background(Color.brandOrange.opacity(0.15))
                    .foregroundColor(.brandOrange)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.brandOrange.opacity(0.40), lineWidth: 1)
                    )
                }
                .buttonStyle(.desktopHover)
                .focusEffectDisabled()

                Button(action: {
                    viewModel.stop()
                    withAnimation { isProcessing = false }
                }) {
                    VStack(spacing: 7) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                        Text(localization.t("dashboard_terminate"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .frame(width: 104, height: 78)
                    .background(Color.brandRed.opacity(0.15))
                    .foregroundColor(.brandRed)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.brandRed.opacity(0.38), lineWidth: 1)
                    )
                }
                .buttonStyle(.desktopHover)
                .focusEffectDisabled()
            }
        }
    }

    private var processingLiveLogsDrawer: some View {
        DisclosureGroup(isExpanded: $showDebugLogs) {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(logs.suffix(maxLogs))) { log in
                        Text(log.message)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(log.isHighlight ? .brandOrange : .gray)
                            .lineLimit(logLineLimit)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 120)
            .padding(.top, 8)
        } label: {
            HStack(spacing: 6) {
                Circle().fill(Color.neonGreen).frame(width: 6, height: 6)
                Text(localization.t("dashboard_live_logs"))
                    .font(.caption)
                    .fontWeight(.bold)
                    .foregroundColor(.white.opacity(0.65))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(Color.black.opacity(0.34))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
    
    // MARK: - 3. 分析完成战报结算页
    
    private func completionSummaryView(summary: AnalysisSummary) -> some View {
        VStack(spacing: 24) {
            ZStack {
                Circle()
                    .fill((summary.totalGoals > 0 ? Color.neonGreen : Color.brandOrange).opacity(0.16))
                    .frame(width: 84, height: 84)
                Image(systemName: summary.totalGoals > 0 ? "checkmark.seal.fill" : "exclamationmark.magnifyingglass")
                    .font(.system(size: 40))
                    .foregroundColor(summary.totalGoals > 0 ? .neonGreen : .brandOrange)
            }
            
            VStack(spacing: 6) {
                Text(summary.wasStoppedEarly
                     ? localization.t("summary_stopped_title")
                     : localization.t("summary_done_title"))
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                
                Text(localization.t("summary_subtitle", summary.videoCount, summary.totalGoals))
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            
            HStack(spacing: 18) {
                HudStatBox(label: localization.t("dashboard_stat_goals"), value: "\(summary.totalGoals)", icon: "basketball.fill", color: .brandOrange)
                HudStatBox(label: localization.t("summary_stat_time"), value: String(format: "%.1fs", summary.elapsedSeconds), icon: "clock.fill", color: .neonBlue)
                HudStatBox(label: localization.t("summary_stat_avg_fps"), value: "\(Int(summary.averageFPS.rounded()))", icon: "bolt.fill", color: .neonGreen)
            }
            
            // 若 0 进球给出友好排查提示
            if summary.totalGoals == 0 {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "lightbulb.fill")
                        .foregroundColor(.yellow)
                    Text(localization.t("summary_zero_goals_hint"))
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.85))
                }
                .padding(14)
                .frame(maxWidth: 520, alignment: .leading)
                .background(Color.yellow.opacity(0.1))
                .cornerRadius(12)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.yellow.opacity(0.3), lineWidth: 1))
            }
            
            HStack(spacing: 14) {
                if summary.totalGoals > 0 {
                    Button(action: {
                        viewModel.clearSummary()
                        onOpenLibrary()
                    }) {
                        HStack(spacing: 8) {
                            Image(systemName: "play.rectangle.on.rectangle.fill")
                            Text(localization.t("summary_btn_review"))
                        }
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 24)
                        .frame(height: 44)
                        .background(
                            LinearGradient(colors: [.brandOrange, .brandRed], startPoint: .leading, endPoint: .trailing)
                        )
                        .cornerRadius(12)
                        .shadow(color: .brandOrange.opacity(0.35), radius: 10)
                    }
                    .buttonStyle(.desktopHover)
                }
                
                Button(action: {
                    viewModel.clearSummary()
                }) {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle.fill")
                        Text(localization.t("summary_btn_new"))
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
                    .padding(.horizontal, 20)
                    .frame(height: 44)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(12)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.15), lineWidth: 1))
                }
                .buttonStyle(.desktopHover)
            }
        }
        .padding(36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    // MARK: - 辅助方法
    
    private var stageColor: Color {
        switch viewModel.currentStageKey {
        case "dashboard_status_calib": return .neonBlue
        case "dashboard_status_analyz": return .brandOrange
        case "dashboard_status_clip": return .neonGreen
        default: return .gray
        }
    }
    
    private func openFilePanel() {
        let panel = NSOpenPanel()
        panel.title = localization.t("dashboard_select_panel_title")
        panel.allowedContentTypes = [.movie, .video, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            presentImportDialog(for: panel.urls)
        }
    }
    
    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let validExts: Set<String> = ["mp4", "mov", "m4v", "avi", "mkv"]
        let group = DispatchGroup()
        var droppedURLs: [URL] = []
        let lock = NSLock()
        
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    defer { group.leave() }
                    var url: URL?
                    if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let u = item as? URL {
                        url = u
                    }
                    if let u = url, validExts.contains(u.pathExtension.lowercased()) {
                        lock.lock()
                        droppedURLs.append(u)
                        lock.unlock()
                    }
                }
            }
        }
        
        group.notify(queue: .main) {
            let sorted = droppedURLs.sorted { $0.lastPathComponent < $1.lastPathComponent }
            if !sorted.isEmpty {
                presentImportDialog(for: sorted)
            }
        }
        return true
    }
    
    private func presentImportDialog(for urls: [URL]) {
        guard let first = urls.first else { return }
        // 异步读取视频时长，避免 4K 大文件在主线程同步阻塞 UI
        Task {
            let asset = AVURLAsset(url: first)
            let dur = (try? await asset.load(.duration).seconds) ?? 0
            await MainActor.run {
                primaryVideoDuration = dur.isFinite ? dur : 0
                selectedVideoURLs = urls
                withAnimation {
                    showImportDialog = true
                }
            }
        }
    }
}

extension Notification.Name {
    static let openImportVideoPanel = Notification.Name("HighlightMoment.openImportVideoPanel")
    static let switchAppTab = Notification.Name("HighlightMoment.switchAppTab")
    static let openReviewSession = Notification.Name("HighlightMoment.openReviewSession")
}

// MARK: - 电影感球馆聚光微尘 + 柔光流体背景（30fps 单层 Canvas，窗口失活自动暂停）

private struct TechParticleFieldBackground: View {
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct DustMote {
        let x: Double
        let y: Double
        let speedY: Double
        let swayAmp: Double
        let swayFreq: Double
        let phase: Double
        let depth: Double      // 0.0 (远景微尘) ~ 1.0 (近景浅景深光斑)
        let warmTint: Double   // 0 = 纯白微光, 1 = 暖琥珀光
    }

    private static let motes: [DustMote] = {
        var result: [DustMote] = []
        result.reserveCapacity(56)
        var state: UInt64 = 0xA11C_E026_8891
        func nextUnit() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double((state >> 33) & 0x7FFF_FFFF) / Double(0x7FFF_FFFF)
        }
        for _ in 0..<56 {
            // 大多数为细腻远/中景微尘，少量近景柔焦光斑
            let rawDepth = nextUnit()
            let depth = rawDepth * rawDepth
            result.append(
                DustMote(
                    x: nextUnit(),
                    y: nextUnit(),
                    speedY: 0.004 + depth * 0.011,
                    swayAmp: 0.006 + (1.0 - depth) * 0.012,
                    swayFreq: 0.25 + nextUnit() * 0.45,
                    phase: nextUnit() * .pi * 2,
                    depth: depth,
                    warmTint: nextUnit() > 0.62 ? 1.0 : 0.0
                )
            )
        }
        return result
    }()

    var body: some View {
        let shouldPause = !appearsActive || reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: shouldPause)) { timeline in
            let t = shouldPause ? 0.0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                guard size.width > 1, size.height > 1 else { return }
                let maxDim = max(size.width, size.height)

                // 1. 顶部慢速呼吸的球馆聚光柔光云（Volumetric Ambient Glow）
                let driftX = sin(t * 0.14) * size.width * 0.06
                let driftY = cos(t * 0.11) * size.height * 0.03
                let topCenter = CGPoint(x: size.width * 0.5 + driftX, y: size.height * 0.18 + driftY)
                context.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .radialGradient(
                        Gradient(colors: [
                            Color.brandOrange.opacity(0.11),
                            Color.brandOrange.opacity(0.035),
                            .clear
                        ]),
                        center: topCenter,
                        startRadius: 10,
                        endRadius: maxDim * 0.52
                    )
                )

                // 极克制的深海冷灰背光，拉开暗部纵深
                let deepCenter = CGPoint(x: size.width * 0.72 - driftX * 0.7, y: size.height * 0.78)
                context.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .radialGradient(
                        Gradient(colors: [
                            Color(red: 0.20, green: 0.32, blue: 0.52).opacity(0.08),
                            .clear
                        ]),
                        center: deepCenter,
                        startRadius: 10,
                        endRadius: maxDim * 0.45
                    )
                )

                // 2. 三层景深微尘粒子（缓步上升 + 空气微流摆动 + 边缘自然淡入淡出）
                for mote in Self.motes {
                    var ny = (mote.y - mote.speedY * t).truncatingRemainder(dividingBy: 1.0)
                    if ny < 0 { ny += 1.0 }
                    let nx = mote.x + sin(t * mote.swayFreq + mote.phase) * mote.swayAmp

                    // 上下边缘平滑淡入淡出，避免硬切突变
                    let edgeFade = min(ny * 4.5, (1.0 - ny) * 4.5, 1.0)
                    let twinkle = 0.65 + 0.35 * sin(t * (0.9 + mote.depth) + mote.phase)
                    let px = nx * size.width
                    let py = ny * size.height

                    // 越靠近中心聚光区越明亮，边缘自然沉入暗部
                    let dx = (px - topCenter.x) / (size.width * 0.65)
                    let dy = (py - size.height * 0.42) / (size.height * 0.65)
                    let spotlightBoost = max(0.22, 1.0 - sqrt(dx * dx + dy * dy) * 0.85)

                    let baseColor: Color = mote.warmTint > 0.5
                        ? Color(red: 1.0, green: 0.76, blue: 0.52)
                        : Color.white

                    if mote.depth > 0.72 {
                        // 近景极淡柔焦光斑（Bokeh）
                        let r = CGFloat(6.0 + (mote.depth - 0.72) * 28.0)
                        let alpha = 0.045 * edgeFade * twinkle * spotlightBoost
                        let rect = CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2)
                        context.fill(
                            Path(ellipseIn: rect),
                            with: .radialGradient(
                                Gradient(colors: [baseColor.opacity(alpha), .clear]),
                                center: CGPoint(x: px, y: py),
                                startRadius: 0,
                                endRadius: r
                            )
                        )
                    } else {
                        // 远/中景细腻星尘光点（1~2.4pt）
                        let r = CGFloat(0.8 + mote.depth * 1.9)
                        let alpha = (0.18 + mote.depth * 0.38) * edgeFade * twinkle * spotlightBoost
                        let glowR = r * 2.8
                        let glowRect = CGRect(x: px - glowR, y: py - glowR, width: glowR * 2, height: glowR * 2)
                        context.fill(
                            Path(ellipseIn: glowRect),
                            with: .radialGradient(
                                Gradient(colors: [baseColor.opacity(alpha * 0.45), .clear]),
                                center: CGPoint(x: px, y: py),
                                startRadius: 0,
                                endRadius: glowR
                            )
                        )
                        let coreRect = CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2)
                        context.fill(Path(ellipseIn: coreRect), with: .color(baseColor.opacity(alpha)))
                    }
                }
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - 取景器四角微准星（纯矢量绘制）

private struct ViewfinderCornersShape: Shape {
    var cornerLength: CGFloat = 20
    var inset: CGFloat = 14

    var animatableData: CGFloat {
        get { inset }
        set { inset = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        let l = min(cornerLength, r.width / 4, r.height / 4)
        var path = Path()

        // 左上
        path.move(to: CGPoint(x: r.minX, y: r.minY + l))
        path.addLine(to: CGPoint(x: r.minX, y: r.minY))
        path.addLine(to: CGPoint(x: r.minX + l, y: r.minY))

        // 右上
        path.move(to: CGPoint(x: r.maxX - l, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY + l))

        // 右下
        path.move(to: CGPoint(x: r.maxX, y: r.maxY - l))
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        path.addLine(to: CGPoint(x: r.maxX - l, y: r.maxY))

        // 左下
        path.move(to: CGPoint(x: r.minX + l, y: r.maxY))
        path.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        path.addLine(to: CGPoint(x: r.minX, y: r.maxY - l))

        return path
    }
}
