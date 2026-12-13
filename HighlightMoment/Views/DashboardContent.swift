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
    @Binding var startTime: Date
    let onStartProcessing: () -> Void
    let onOpenLibrary: () -> Void
    let onShowCameraGuide: () -> Void
    
    @AppStorage("ui.dashboardMaxLogs") var maxLogs: Int = 50
    @AppStorage("ui.logLineLimit") var logLineLimit: Int = 2
    
    @State private var isHovering = false
    @State private var isDropTargeted = false
    @State private var isPauseHovering = false
    @State private var isStopHovering = false
    @State private var showDebugLogs = false
    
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
    
    // MARK: - 1. 空闲导入态（真拖拽 + 多文件支持）

    private var idleImportView: some View {
        ZStack {
            TechParticleFieldBackground()
                .allowsHitTesting(false)

            VStack(spacing: 20) {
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
                .padding(.horizontal, 60)
            }

            let accentColor: Color = isDropTargeted ? .neonBlue : .brandOrange
            let isHighlighted = isHovering || isDropTargeted

            Button(action: openFilePanel) {
                ZStack {
                    // 精致暗色玻璃底面 + 细虚线光边 + 四角微准星
                    RoundedRectangle(cornerRadius: 22)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(isDropTargeted ? 0.075 : (isHovering ? 0.048 : 0.026)),
                                    Color.white.opacity(0.012)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 22)
                                .strokeBorder(
                                    LinearGradient(
                                        colors: isHighlighted
                                            ? [accentColor.opacity(0.85), accentColor.opacity(0.35)]
                                            : [Color.brandOrange.opacity(0.42), Color.white.opacity(0.12)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    style: StrokeStyle(lineWidth: isDropTargeted ? 1.8 : 1.2, dash: [6, 6])
                                )
                        )
                        .overlay(
                            ViewfinderCornersShape(cornerLength: 16, inset: isHighlighted ? 10 : 13)
                                .stroke(
                                    accentColor.opacity(isHighlighted ? 0.9 : 0.45),
                                    style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                                )
                        )
                        .shadow(
                            color: accentColor.opacity(isHighlighted ? 0.14 : 0.04),
                            radius: isHighlighted ? 22 : 12
                        )
                        .scaleEffect(isDropTargeted ? 1.015 : (isHovering ? 1.006 : 1.0))
                        .animation(.easeOut(duration: 0.2), value: isHovering)
                        .animation(.easeOut(duration: 0.15), value: isDropTargeted)

                    VStack(spacing: 20) {
                        ZStack {
                            Circle()
                                .fill(
                                    RadialGradient(
                                        colors: [
                                            accentColor.opacity(isHighlighted ? 0.24 : 0.12),
                                            accentColor.opacity(0)
                                        ],
                                        center: .center,
                                        startRadius: 8,
                                        endRadius: 62
                                    )
                                )
                                .frame(width: 124, height: 124)

                            Image(systemName: "basketball.fill")
                                .font(.system(size: 46, weight: .light))
                                .foregroundColor(.brandOrange.opacity(0.18))

                            Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "plus")
                                .font(.system(size: 36, weight: .medium))
                                .foregroundColor(isDropTargeted ? .neonBlue : .brandOrange)
                        }

                        VStack(spacing: 8) {
                            Text(isDropTargeted ? localization.t("dashboard_drop_release") : localization.t("dashboard_import_title"))
                                .font(.title2)
                                .fontWeight(.semibold)
                                .foregroundColor(.white)
                            Text(localization.t("dashboard_import_subtitle"))
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                            Text(localization.t("dashboard_import_batch_hint"))
                                .font(.caption)
                                .foregroundColor(.secondary.opacity(0.75))
                            Text(localization.t("dashboard_format_hint"))
                                .font(.caption)
                                .foregroundColor(.secondary.opacity(0.6))
                        }
                    }
                }
            }
            .buttonStyle(.desktopHover)
            .frame(maxWidth: .infinity)
            .frame(height: 360)
            .padding(.horizontal, 60)
            .onHover { hovering in isHovering = hovering }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers)
            }

            // 底部快捷条：隐私说明 + 机位示范指南入口
            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield.fill")
                        .foregroundColor(.neonGreen)
                        .font(.system(size: 12))
                    Text(localization.t("dashboard_local_privacy"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.04))
                .cornerRadius(8)

                Button(action: onShowCameraGuide) {
                    HStack(spacing: 6) {
                        Image(systemName: "camera.viewfinder")
                            .foregroundColor(.brandOrange)
                            .font(.system(size: 12, weight: .semibold))
                        Text(localization.t("guide_open_btn"))
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundColor(.white.opacity(0.9))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.brandOrange.opacity(0.14))
                    .cornerRadius(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.brandOrange.opacity(0.35), lineWidth: 1)
                    )
                }
                .buttonStyle(.desktopHover)
            }
        }
        .padding(.vertical, 24)
        }
    }
    
    // MARK: - 2. 分析进行中 HUD（进度环 + 篮筐锁定预览 + 实时进球流 + 可折叠日志）
    
    private var processingHUD: some View {
        ScrollView {
            VStack(spacing: 18) {
                // 批量队列提示
                if viewModel.taskQueue.count > 1 {
                    HStack(spacing: 8) {
                        Image(systemName: "square.stack.3d.up.fill")
                            .foregroundColor(.neonBlue)
                        Text(localization.t("dashboard_batch_progress", viewModel.currentTaskIndex + 1, viewModel.taskQueue.count))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                        if viewModel.currentTaskIndex < viewModel.taskQueue.count {
                            Text("· \(viewModel.taskQueue[viewModel.currentTaskIndex].fileName)")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.06))
                    .clipShape(Capsule())
                }
                
                // 上半区：左进度环 + 右 AI 视野（锁定篮筐预览）
                HStack(spacing: 28) {
                    ZStack {
                        Circle()
                            .stroke(Color.white.opacity(0.06), lineWidth: 8)
                            .frame(width: 196, height: 196)
                        
                        Circle()
                            .trim(from: 0, to: progress)
                            .stroke(
                                AngularGradient(colors: [.brandOrange, .brandRed], center: .center),
                                style: StrokeStyle(lineWidth: 8, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .frame(width: 196, height: 196)
                            .shadow(color: .brandOrange.opacity(0.3), radius: 16)
                        
                        VStack(spacing: 4) {
                            Text("\(Int(progress * 100))")
                                .font(.system(size: 54, weight: .thin, design: .rounded))
                                .contentTransition(.numericText())
                            Text(localization.t("dashboard_percent"))
                                .font(.system(size: 10, weight: .bold))
                                .tracking(1.5)
                                .foregroundColor(.secondary)
                        }
                    }
                    
                    // AI 视野与篮筐锁定预览框
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(viewModel.calibratedRimBox != nil ? Color.neonGreen : Color.brandOrange)
                                .frame(width: 8, height: 8)
                            Text(viewModel.calibratedRimBox != nil
                                 ? localization.t("dashboard_rim_locked")
                                 : localization.t("dashboard_rim_calibrating"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white.opacity(0.9))
                        }
                        
                        ZStack {
                            RoundedRectangle(cornerRadius: 14)
                                .fill(Color.black.opacity(0.5))

                            if let preview = viewModel.currentVideoPreview {
                                GeometryReader { geo in
                                    ZStack(alignment: .topLeading) {
                                        Image(nsImage: preview)
                                            .resizable()
                                            .aspectRatio(contentMode: .fill)
                                            .frame(width: geo.size.width, height: geo.size.height)
                                            .clipped()

                                        if let rim = viewModel.calibratedRimBox {
                                            RoundedRectangle(cornerRadius: 4)
                                                .stroke(Color.neonGreen, lineWidth: 2.5)
                                                .background(Color.neonGreen.opacity(0.15))
                                                .frame(
                                                    width: max(18, rim.width * geo.size.width),
                                                    height: max(14, rim.height * geo.size.height)
                                                )
                                                .offset(
                                                    x: rim.origin.x * geo.size.width,
                                                    y: rim.origin.y * geo.size.height
                                                )
                                        }
                                    }
                                }
                            } else {
                                VStack(spacing: 10) {
                                    ProgressView()
                                    Text(localization.isChinese ? "正在加载预览帧…" : "Loading preview…")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                        .aspectRatio(16/9, contentMode: .fit)
                        .frame(maxWidth: 780)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .stroke(viewModel.calibratedRimBox != nil ? Color.neonGreen.opacity(0.5) : Color.white.opacity(0.1), lineWidth: 1)
                        )

                        HStack(spacing: 6) {
                            Image(systemName: "viewfinder")
                                .font(.system(size: 10, weight: .semibold))
                            Text(localization.isChinese
                                 ? "绿框为 AI 锁定的篮筐区域，后续仅追踪篮球穿框轨迹"
                                 : "Green box is the locked rim; only ball-through-hoop motion is tracked")
                                .font(.caption)
                        }
                        .foregroundColor(.secondary)
                    }
                    // 预览和说明文字同宽，整组（进度环 + 视频）在内容区居中
                    .frame(maxWidth: 780)
                }
                .frame(maxWidth: .infinity)
                
                // 控制按钮 + 真实统计指标
                HStack(spacing: 14) {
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
                            VStack(spacing: 8) {
                                Image(systemName: viewModel.isPaused ? "play.fill" : "pause.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                Text(viewModel.isPaused ? localization.t("dashboard_resume") : localization.t("dashboard_pause"))
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .frame(width: 112, height: 80)
                            .background(Color.orange.opacity(0.16))
                            .foregroundColor(.orange)
                            .cornerRadius(12)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.orange.opacity(0.38), lineWidth: 1))
                        }
                        .buttonStyle(.desktopHover)

                        Button(action: {
                            viewModel.stop()
                            withAnimation { isProcessing = false }
                        }) {
                            VStack(spacing: 8) {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                Text(localization.t("dashboard_terminate"))
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .frame(width: 112, height: 80)
                            .background(Color.red.opacity(0.16))
                            .foregroundColor(.red)
                            .cornerRadius(12)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.red.opacity(0.38), lineWidth: 1))
                        }
                        .buttonStyle(.desktopHover)
                    }
                }
                
                // 可折叠调试日志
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
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                        Text(localization.t("dashboard_live_logs"))
                            .font(.caption)
                            .fontWeight(.bold)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(14)
                .background(Color.black.opacity(0.22))
                .cornerRadius(16)
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.07), lineWidth: 1))
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .frame(maxWidth: 1180)
            .frame(maxWidth: .infinity)
        }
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
