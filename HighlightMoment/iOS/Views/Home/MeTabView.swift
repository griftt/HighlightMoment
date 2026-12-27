#if os(iOS)
//
//  MeTabView.swift
//  HighlightMoment
//
//  一级页 Tab 3 · 我的（顶部 MY COURT + 快捷设置键、动效篮球数据统计主卡、
//  单行 V1 创始版徽章条、极简 4 行烟熏玻璃分组卡、静默版本号页脚）
//  严格不放「导入新比赛」按钮（导入统一收口在首页）。
//

import SwiftUI
import VideoAnalysisSDK

struct MeTabView: View {
    let onOpenCameraGuide: () -> Void
    let onOpenSettings: () -> Void

    @ObservedObject private var store = IOSLibraryStore.shared
    @ObservedObject private var settings = SettingsService.shared
    @ObservedObject private var localization = LocalizationManager.shared
    @ObservedObject private var importService = IOSPhotoLibraryImportService.shared
    @ObservedObject private var analysisEngine = IOSAnalysisEngine.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var importCacheBytes: Int64 = 0
    @State private var showClearCacheConfirm = false
    @State private var toastMessage: String?
    @State private var toastTask: Task<Void, Never>?

    // Animated hero stats states
    @State private var displayedGoals: Int = 0
    @State private var displayedGames: Int = 0
    @State private var displayedReels: Int = 0
    @State private var displayedAvgGoals: Double = 0
    @State private var barsRevealed: Bool = false
    @State private var rimGlowBreathing: Bool = false
    @State private var sweepPhase: CGFloat = -0.35

    private var statsSessions: [IOSSessionAggregate] {
        #if DEBUG
        if IOSDemoScreen.active == .me {
            return IOSDemoPreviewData.demoSessions
        }
        #endif
        return store.sessions
    }

    private var totalGamesCount: Int { statsSessions.count }

    private var totalGoalsCount: Int {
        statsSessions.reduce(0) { $0 + $1.keepCount }
    }

    private var readyReelsCount: Int {
        statsSessions.filter { $0.keepCount > 0 }.count
    }

    private var avgGoalsPerGame: Double {
        guard totalGamesCount > 0 else { return 0 }
        return Double(totalGoalsCount) / Double(totalGamesCount)
    }

    /// Up to 6 recent sessions in chronological order (oldest -> newest) for the glowing mini bar chart.
    private var recentGameGoalCounts: [Int] {
        Array(statsSessions.prefix(6).reversed().map(\.keepCount))
    }

    private var compactPresetSummary: String {
        let cam = settings.cameraMode == CameraMode.dynamic.rawValue
            ? IOSLocalization.t("ios_v3_me_cam_dynamic")
            : IOSLocalization.t("ios_v3_me_cam_fixed")
        let sens = settings.detectionSensitivity == DetectionSensitivity.balanced.rawValue
            ? IOSLocalization.t("ios_v3_me_sens_balanced")
            : IOSLocalization.t("ios_v3_me_sens_loose")
        return "\(cam) · \(sens)"
    }

    private var formattedCacheSize: String {
        ByteCountFormatter.string(fromByteCount: max(0, importCacheBytes), countStyle: .file)
    }

    private var appVersionText: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    var body: some View {
        let _ = localization.currentLanguage

        ZStack(alignment: .top) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    topBar
                    heroStatsCard
                    foundingBadgeStrip
                    groupedActionsCard
                    versionFooter
                }
                .padding(.horizontal, 18)
                .padding(.top, 6)
                .padding(.bottom, 98)
            }

            if let toastMessage {
                Text(toastMessage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background {
                        Capsule(style: .continuous).fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                        Capsule(style: .continuous).fill(IOSDesign.obsidianBg.opacity(0.75))
                    }
                    .overlay(Capsule(style: .continuous).strokeBorder(IOSDesign.glassBorderHighlight, lineWidth: 1))
                    .padding(.top, 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onAppear {
            refreshCacheSize()
            animateHeroMetrics(initial: true)
            startAmbientCardMotionIfNeeded()
        }
        .onChange(of: totalGoalsCount) { _, _ in animateHeroMetrics(initial: false) }
        .onChange(of: totalGamesCount) { _, _ in animateHeroMetrics(initial: false) }
        .onChange(of: readyReelsCount) { _, _ in animateHeroMetrics(initial: false) }
        .onChange(of: analysisEngine.isAnalyzing) { _, _ in refreshCacheSize() }
        .alert(
            IOSLocalization.t("ios_settings_clear_cache_title"),
            isPresented: $showClearCacheConfirm
        ) {
            Button(IOSLocalization.t("ios_common_cancel"), role: .cancel) {}
            Button(IOSLocalization.t("ios_settings_clear_cache"), role: .destructive) {
                performClearCache()
            }
        } message: {
            Text(IOSLocalization.t("ios_settings_clear_cache_message"))
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack {
            IOSBrandWordmark("MY COURT")

            Spacer()

            IOSGlassCircleButton(
                systemImage: "gearshape",
                accessibilityLabel: IOSLocalization.t("ios_settings_title")
            ) {
                onOpenSettings()
            }
        }
    }

    // MARK: - Flagship Animated Basketball Stats Hero Card

    private var heroStatsCard: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

        return ZStack {
            // Smoked-glass obsidian base + breathing theme-orange court glow
            shape
                .fill(.ultraThinMaterial)
                .environment(\.colorScheme, .dark)
            shape
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: IOSDesign.themeOrange.opacity(rimGlowBreathing ? 0.22 : 0.14), location: 0.0),
                            .init(color: Color.white.opacity(0.05), location: 0.45),
                            .init(color: IOSDesign.obsidianBg.opacity(0.45), location: 1.0)
                        ],
                        startPoint: .topTrailing,
                        endPoint: .bottomLeading
                    )
                )

            // Architectural half-court & rim arc watermark
            MeCourtWatermarkLayer(glowBoost: rimGlowBreathing ? 1.0 : 0.65)
                .clipShape(shape)
                .allowsHitTesting(false)

            // Restrained animated light sweep across top smoked-glass rim
            if !reduceMotion {
                GeometryReader { geo in
                    LinearGradient(
                        colors: [
                            .clear,
                            IOSDesign.themeOrangeWarm.opacity(0.14),
                            Color.white.opacity(0.10),
                            .clear
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: geo.size.width * 0.48)
                    .rotationEffect(.degrees(16))
                    .offset(x: geo.size.width * sweepPhase)
                }
                .clipShape(shape)
                .allowsHitTesting(false)
            }

            // Content
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .bottom, spacing: 14) {
                    // Primary focal stat: Total Makes
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(IOSDesign.themeOrange)
                                .frame(width: 6, height: 6)
                                .shadow(color: IOSDesign.themeOrange.opacity(0.9), radius: 5, x: 0, y: 0)

                            Text(IOSLocalization.t("ios_v3_me_stats_total_goals"))
                                .font(.system(size: 11.5, weight: .bold))
                                .tracking(0.6)
                                .foregroundStyle(IOSDesign.themeOrangeSoftText)
                        }

                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(displayedGoals)")
                                .font(.system(size: 52, weight: .bold, design: .rounded))
                                .tracking(-1.4)
                                .monospacedDigit()
                                .foregroundStyle(IOSDesign.textPrimary)
                                .contentTransition(.numericText(countsDown: false))
                                .shadow(color: IOSDesign.themeOrange.opacity(0.28), radius: 14, x: 0, y: 4)

                            Text(IOSLocalization.t("ios_v3_me_stats_goal_unit"))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(IOSDesign.textSecondary)
                        }
                    }

                    Spacer(minLength: 6)

                    // Animated glowing mini bar chart reflecting recent games' goal counts
                    recentGamesMiniChart
                }

                // Hairline divider + 3 crisp companion stats
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.04),
                                Color.white.opacity(0.14),
                                Color.white.opacity(0.04)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 1)

                HStack(spacing: 0) {
                    companionStatColumn(
                        label: IOSLocalization.t("ios_v3_me_stats_games_label"),
                        value: IOSLocalization.t("ios_v3_me_stats_games_value", displayedGames)
                    )

                    verticalHairline

                    companionStatColumn(
                        label: IOSLocalization.t("ios_v3_me_stats_avg_label"),
                        value: IOSLocalization.t("ios_v3_me_stats_avg_value", displayedAvgGoals),
                        accent: true
                    )

                    verticalHairline

                    companionStatColumn(
                        label: IOSLocalization.t("ios_v3_me_stats_reels_label"),
                        value: IOSLocalization.t("ios_v3_me_stats_reels_value", displayedReels)
                    )
                }
            }
            .padding(18)
        }
        .overlay(
            shape.strokeBorder(
                LinearGradient(
                    colors: [
                        IOSDesign.themeOrangeWarm.opacity(rimGlowBreathing ? 0.56 : 0.36),
                        Color.white.opacity(0.14),
                        IOSDesign.themeOrange.opacity(0.18)
                    ],
                    startPoint: .topTrailing,
                    endPoint: .bottomLeading
                ),
                lineWidth: 1
            )
        )
        .shadow(color: IOSDesign.themeOrange.opacity(rimGlowBreathing ? 0.16 : 0.08), radius: 20, x: 0, y: 10)
    }

    private var recentGamesMiniChart: some View {
        let counts = recentGameGoalCounts
        let maxCount = max(1, counts.max() ?? 1)
        let slotCount = 6
        let paddedCounts: [Int?] = Array(repeating: nil, count: max(0, slotCount - counts.count)) + counts.map { Optional($0) }
        let chartMaxHeight: CGFloat = 54

        return VStack(alignment: .trailing, spacing: 7) {
            Text(IOSLocalization.t("ios_v3_me_stats_recent_trend"))
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(IOSDesign.textTertiary)

            HStack(alignment: .bottom, spacing: 6) {
                ForEach(Array(paddedCounts.enumerated()), id: \.offset) { index, maybeCount in
                    if let count = maybeCount {
                        let ratio = max(0.18, CGFloat(count) / CGFloat(maxCount))
                        let isPeak = count == maxCount && count > 0
                        let targetHeight = max(10, chartMaxHeight * ratio)

                        VStack(spacing: 3) {
                            if isPeak {
                                Circle()
                                    .fill(IOSDesign.themeOrangeSoftText)
                                    .frame(width: 4, height: 4)
                                    .shadow(color: IOSDesign.themeOrange, radius: 4, x: 0, y: 0)
                                    .opacity(barsRevealed ? 1 : 0)
                            }

                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: isPeak
                                            ? [IOSDesign.themeOrangeSoftText, IOSDesign.themeOrange, IOSDesign.themeOrangeDeep]
                                            : [IOSDesign.themeOrangeWarm.opacity(0.88), IOSDesign.themeOrangeDeep.opacity(0.52)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .frame(width: 11, height: barsRevealed ? targetHeight : 4)
                                .shadow(
                                    color: isPeak ? IOSDesign.themeOrange.opacity(0.55) : .clear,
                                    radius: 6,
                                    x: 0,
                                    y: 2
                                )
                                .animation(
                                    reduceMotion
                                        ? nil
                                        : .spring(response: 0.56, dampingFraction: 0.78).delay(Double(index) * 0.05),
                                    value: barsRevealed
                                )
                        }
                    } else {
                        // Subtle ghost slot for visual balance when < 6 games recorded
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                            .frame(width: 11, height: 10)
                    }
                }
            }
            .frame(height: chartMaxHeight + 8, alignment: .bottom)
        }
    }

    private func companionStatColumn(label: String, value: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(IOSDesign.textTertiary)
                .lineLimit(1)

            Text(value)
                .font(.system(size: 15, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(accent ? IOSDesign.themeOrangeSoftText : IOSDesign.textPrimary)
                .contentTransition(.numericText(countsDown: false))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
    }

    private var verticalHairline: some View {
        Rectangle()
            .fill(Color.white.opacity(0.10))
            .frame(width: 1, height: 28)
            .padding(.horizontal, 4)
    }

    // MARK: - Compact 1-Line V1 Founding Badge Strip

    private var foundingBadgeStrip: some View {
        IOSSmokedGlassCard(cornerRadius: 16, padding: 14, highlighted: true) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(IOSDesign.themeOrangeWarm)
                    .frame(width: 22)
                    .accessibilityHidden(true)

                Text(IOSLocalization.t("ios_v3_me_plan_short_title"))
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(IOSDesign.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Text(IOSLocalization.t("ios_v3_me_plan_short_badge"))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(IOSDesign.themeOrangeSoftText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(IOSDesign.themeOrange.opacity(0.22), in: Capsule(style: .continuous))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(IOSDesign.themeOrangeWarm.opacity(0.36), lineWidth: 0.75)
                    )
                    .lineLimit(1)

                Image(systemName: "checkmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 19, height: 19)
                    .background(IOSDesign.themeOrange, in: Circle())
            }
        }
    }

    // MARK: - Single Airy 4-Row Smoked-Glass Grouped Actions Card

    private var groupedActionsCard: some View {
        IOSSmokedGlassCard(cornerRadius: 18, padding: 0) {
            VStack(spacing: 0) {
                groupedActionRow(
                    icon: "slider.horizontal.3",
                    iconColor: Color.white.opacity(0.84),
                    title: IOSLocalization.t("ios_v3_me_row_detection"),
                    trailingValue: compactPresetSummary
                ) {
                    IOSHaptics.light()
                    onOpenSettings()
                }

                rowHairline

                groupedActionRow(
                    icon: "viewfinder",
                    iconColor: IOSDesign.themeOrangeWarm,
                    title: IOSLocalization.t("ios_v3_me_row_guide"),
                    trailingValue: IOSLocalization.t("ios_v3_me_row_guide_tag")
                ) {
                    IOSHaptics.light()
                    onOpenCameraGuide()
                }

                rowHairline

                groupedActionRow(
                    icon: "globe",
                    iconColor: Color.white.opacity(0.84),
                    title: IOSLocalization.t("ios_v3_me_row_language"),
                    trailingValue: localization.isChinese ? "简体中文" : "English"
                ) {
                    IOSHaptics.light()
                    let next = localization.isChinese ? "en" : "zh-Hans"
                    withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                        localization.switchLanguage(to: next)
                    }
                }

                rowHairline

                groupedActionRow(
                    icon: "trash",
                    iconColor: Color.white.opacity(0.84),
                    title: IOSLocalization.t("ios_v3_me_row_clear_cache"),
                    trailingValue: formattedCacheSize
                ) {
                    if analysisEngine.isAnalyzing || importService.isImporting {
                        showToast(IOSLocalization.t("ios_settings_clear_cache_busy"))
                    } else if importCacheBytes == 0 {
                        showToast(IOSLocalization.t("ios_settings_cache_cleared", formattedCacheSize))
                    } else {
                        showClearCacheConfirm = true
                    }
                }
            }
        }
    }

    private func groupedActionRow(
        icon: String,
        iconColor: Color,
        title: String,
        trailingValue: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(iconColor)
                    .frame(width: 22)
                    .accessibilityHidden(true)

                Text(title)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(IOSDesign.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Text(trailingValue)
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(IOSDesign.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(IOSDesign.textTertiary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var rowHairline: some View {
        Rectangle()
            .fill(IOSDesign.hairline)
            .frame(height: 1)
            .padding(.leading, 50)
    }

    // MARK: - Minimal Centered Version Footer (STRICTLY NO Import CTA)

    private var versionFooter: some View {
        Text("v\(appVersionText)")
            .font(.system(size: 12, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(IOSDesign.textTertiary)
            .frame(maxWidth: .infinity)
            .padding(.top, 6)
    }

    // MARK: - Helpers & Motion

    private func animateHeroMetrics(initial: Bool) {
        if reduceMotion {
            displayedGoals = totalGoalsCount
            displayedGames = totalGamesCount
            displayedReels = readyReelsCount
            displayedAvgGoals = avgGoalsPerGame
            barsRevealed = true
            return
        }

        if initial {
            displayedGoals = 0
            displayedGames = 0
            displayedReels = 0
            displayedAvgGoals = 0
            barsRevealed = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                withAnimation(.spring(response: 0.72, dampingFraction: 0.84)) {
                    displayedGoals = totalGoalsCount
                    displayedGames = totalGamesCount
                    displayedReels = readyReelsCount
                    displayedAvgGoals = avgGoalsPerGame
                    barsRevealed = true
                }
            }
        } else {
            withAnimation(.spring(response: 0.52, dampingFraction: 0.86)) {
                displayedGoals = totalGoalsCount
                displayedGames = totalGamesCount
                displayedReels = readyReelsCount
                displayedAvgGoals = avgGoalsPerGame
                barsRevealed = true
            }
        }
    }

    private func startAmbientCardMotionIfNeeded() {
        guard !reduceMotion else {
            rimGlowBreathing = false
            return
        }
        withAnimation(.easeInOut(duration: 3.8).repeatForever(autoreverses: true)) {
            rimGlowBreathing = true
        }
        sweepPhase = -0.55
        withAnimation(.easeInOut(duration: 5.4).repeatForever(autoreverses: false)) {
            sweepPhase = 1.45
        }
    }

    private func refreshCacheSize() {
        importCacheBytes = importService.importCacheSizeBytes()
    }

    private func performClearCache() {
        do {
            let freed = try importService.clearImportCache()
            importCacheBytes = importService.importCacheSizeBytes()
            let formatted = ByteCountFormatter.string(fromByteCount: max(0, freed), countStyle: .file)
            IOSHaptics.success()
            showToast(IOSLocalization.t("ios_settings_cache_cleared", formatted))
        } catch {
            IOSHaptics.warning()
            showToast(error.localizedDescription)
        }
    }

    private func showToast(_ text: String) {
        toastTask?.cancel()
        withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
            toastMessage = text
        }
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                    toastMessage = nil
                }
            }
        }
    }
}

// MARK: - Subtle Architectural Half-Court & Backboard Arc Watermark

private struct MeCourtWatermarkLayer: View {
    let glowBoost: Double

    var body: some View {
        Canvas { context, size in
            // Outer three-point arc anchored on right edge
            let arcCenter = CGPoint(x: size.width * 0.94, y: size.height * 0.14)
            let outerRadius = min(size.width, size.height) * 0.92
            let outerArc = Path { path in
                path.addArc(
                    center: arcCenter,
                    radius: outerRadius,
                    startAngle: .degrees(95),
                    endAngle: .degrees(205),
                    clockwise: false
                )
            }
            context.stroke(outerArc, with: .color(.white.opacity(0.055)), lineWidth: 1)

            // Restricted area arc with warm orange glow
            let innerRadius = outerRadius * 0.44
            let innerArc = Path { path in
                path.addArc(
                    center: arcCenter,
                    radius: innerRadius,
                    startAngle: .degrees(95),
                    endAngle: .degrees(210),
                    clockwise: false
                )
            }
            context.stroke(
                innerArc,
                with: .color(IOSDesign.themeOrangeWarm.opacity(0.16 * glowBoost)),
                lineWidth: 1.25
            )

            // Crisp architectural rim circle near top-right
            let rimCenter = CGPoint(x: size.width * 0.87, y: size.height * 0.16)
            let rimPath = Path(ellipseIn: CGRect(x: rimCenter.x - 14, y: rimCenter.y - 14, width: 28, height: 28))
            context.stroke(
                rimPath,
                with: .color(IOSDesign.themeOrange.opacity(0.24 * glowBoost)),
                lineWidth: 1.2
            )
        }
    }
}
#endif
