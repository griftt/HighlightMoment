#if os(iOS)
//
//  MeTabView.swift
//  HighlightMoment
//
//  一级页 Tab 3 · 我的（战绩统计、3 行核心价值卡、V1 创始免费版卡位、默认参数与拍摄指南设置）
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

    private var compactPresetSummary: String {
        let cam = settings.cameraMode == CameraMode.dynamic.rawValue
            ? IOSLocalization.t("ios_import_camera_dynamic")
            : IOSLocalization.t("ios_import_camera_fixed")
        let sens = settings.detectionSensitivity == DetectionSensitivity.balanced.rawValue
            ? IOSLocalization.t("settings_mode_balanced")
            : IOSLocalization.t("settings_mode_loose")
        let lead = String(format: "%.0fs", settings.clipLeadSeconds)
        let trail = String(format: "%.0fs", settings.clipTrailSeconds)
        return "\(cam) · \(sens) · -\(lead)/+\(trail)"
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
                VStack(alignment: .leading, spacing: 15) {
                    topBar
                    editorialHeader
                    valueCard
                    planAndPreferencesSection
                    quietFooterLinks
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
        .onAppear { refreshCacheSize() }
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

    // MARK: - Top Bar & Editorial Header

    private var topBar: some View {
        HStack {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [IOSDesign.themeOrange.opacity(0.32), Color.white.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(Circle().strokeBorder(IOSDesign.glassBorderHighlight, lineWidth: 1))
                IOSHoopBrandMark(size: 22)
            }
            .frame(width: 38, height: 38)
            .accessibilityHidden(true)

            Spacer()

            IOSGlassCircleButton(
                systemImage: "viewfinder",
                accessibilityLabel: IOSLocalization.t("ios_v3_guide_title")
            ) {
                onOpenCameraGuide()
            }
        }
    }

    private var editorialHeader: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(IOSLocalization.t("ios_v3_me_headline"))
                .font(.system(size: 26, weight: .bold))
                .tracking(-0.4)
                .foregroundStyle(IOSDesign.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Text(
                IOSLocalization.t(
                    "ios_v3_me_stats_line",
                    totalGamesCount,
                    totalGoalsCount,
                    readyReelsCount
                )
            )
            .font(.system(size: 13))
            .monospacedDigit()
            .foregroundStyle(IOSDesign.textSecondary)
        }
    }

    // MARK: - 3-Row Smoked-Glass Value Card

    private var valueCard: some View {
        IOSSmokedGlassCard(cornerRadius: 18, padding: 0) {
            VStack(spacing: 0) {
                valueRow(icon: "cpu", text: IOSLocalization.t("ios_v3_me_value_offline"))
                Divider().background(IOSDesign.hairline).padding(.leading, 46)
                valueRow(icon: "person.2", text: IOSLocalization.t("ios_v3_me_value_players"))
                Divider().background(IOSDesign.hairline).padding(.leading, 46)
                valueRow(icon: "square.and.arrow.up", text: IOSLocalization.t("ios_v3_me_value_share"))
            }
        }
    }

    private func valueRow(icon: String, text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(IOSDesign.themeOrangeWarm)
                .frame(width: 22)
                .accessibilityHidden(true)

            Text(text)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.90))
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
    }

    // MARK: - Founding V1 Plan Slot + Settings Rows

    private var planAndPreferencesSection: some View {
        VStack(spacing: 10) {
            // V1 创始免费版（为未来商业化 Pro 买断留位）
            IOSSmokedGlassCard(cornerRadius: 16, padding: 14, highlighted: true) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(IOSLocalization.t("ios_v3_me_plan_title"))
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(IOSDesign.textPrimary)

                            Text(IOSLocalization.t("ios_v3_me_plan_badge"))
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(IOSDesign.themeOrangeSoftText)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(IOSDesign.themeOrange.opacity(0.24), in: Capsule(style: .continuous))
                        }

                        Text(IOSLocalization.t("ios_v3_me_plan_sub"))
                            .font(.system(size: 12))
                            .foregroundStyle(IOSDesign.textSecondary)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(IOSDesign.themeOrange, in: Circle())
                }
            }

            // 默认识别与剪辑参数
            Button {
                IOSHaptics.light()
                onOpenSettings()
            } label: {
                IOSSmokedGlassCard(cornerRadius: 16, padding: 14) {
                    HStack(spacing: 12) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.84))
                            .frame(width: 22)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(IOSLocalization.t("ios_v3_me_preset_title"))
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(IOSDesign.textPrimary)
                            Text(compactPresetSummary)
                                .font(.system(size: 12))
                                .monospacedDigit()
                                .foregroundStyle(IOSDesign.textSecondary)
                        }

                        Spacer(minLength: 4)

                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(IOSDesign.textTertiary)
                    }
                }
            }
            .buttonStyle(.plain)

            // 拍摄机位与画质指南
            Button {
                IOSHaptics.light()
                onOpenCameraGuide()
            } label: {
                IOSSmokedGlassCard(cornerRadius: 16, padding: 14) {
                    HStack(spacing: 12) {
                        Image(systemName: "viewfinder")
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(IOSDesign.themeOrangeWarm)
                            .frame(width: 22)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(IOSLocalization.t("ios_v3_me_guide_row"))
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(IOSDesign.textPrimary)
                            Text(IOSLocalization.t("ios_v3_guide_sub"))
                                .font(.system(size: 12))
                                .foregroundStyle(IOSDesign.textSecondary)
                        }

                        Spacer(minLength: 4)

                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(IOSDesign.textTertiary)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Quiet Footer Action Links (STRICTLY NO Import CTA)

    private var quietFooterLinks: some View {
        HStack(spacing: 10) {
            Button {
                if analysisEngine.isAnalyzing || importService.isImporting {
                    showToast(IOSLocalization.t("ios_settings_clear_cache_busy"))
                } else if importCacheBytes == 0 {
                    showToast(IOSLocalization.t("ios_settings_cache_cleared", formattedCacheSize))
                } else {
                    showClearCacheConfirm = true
                }
            } label: {
                Text(IOSLocalization.t("ios_v3_me_clear_cache_inline", formattedCacheSize))
                    .monospacedDigit()
            }
            .buttonStyle(.plain)

            Text("/")
                .foregroundStyle(IOSDesign.textTertiary.opacity(0.6))

            Button {
                IOSHaptics.light()
                let next = localization.isChinese ? "en" : "zh-Hans"
                withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                    localization.switchLanguage(to: next)
                }
            } label: {
                Text(localization.isChinese ? "简体中文" : "English")
            }
            .buttonStyle(.plain)

            Text("/")
                .foregroundStyle(IOSDesign.textTertiary.opacity(0.6))

            Text("v\(appVersionText)")
                .monospacedDigit()
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(IOSDesign.textSecondary)
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    // MARK: - Helpers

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
#endif
