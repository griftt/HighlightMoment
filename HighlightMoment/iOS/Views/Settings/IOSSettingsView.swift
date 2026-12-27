#if os(iOS)
//
//  IOSSettingsView.swift
//  HighlightMoment
//
//  iOS V1 设置页：外观与语言、检测与剪辑参数、导入缓存存储管理、隐私与版本说明
//

import SwiftUI
import VideoAnalysisSDK

struct IOSSettingsView: View {
    @AppStorage("ios.appearanceMode") private var appearanceModeRaw: String = IOSAppearanceMode.dark.rawValue

    @ObservedObject private var localization = LocalizationManager.shared
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var settings = SettingsService.shared
    @ObservedObject private var analysisEngine = IOSAnalysisEngine.shared
    @ObservedObject private var importService = IOSPhotoLibraryImportService.shared

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var importCacheBytes: Int64 = 0
    @State private var showClearCacheConfirm = false
    @State private var cacheFeedbackMessage: String?
    @State private var cacheErrorMessage: String?
    @State private var showCacheErrorAlert = false

    private var appearanceMode: IOSAppearanceMode {
        IOSAppearanceMode(rawValue: appearanceModeRaw) ?? .dark
    }

    private var appVersionText: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        if let build, !build.isEmpty, build != short {
            return "\(short) (\(build))"
        }
        return short
    }

    private var formattedCacheSize: String {
        ByteCountFormatter.string(fromByteCount: max(0, importCacheBytes), countStyle: .file)
    }

    var body: some View {
        // 引用 currentLanguage 以确保语言切换时即时刷新全部设置项文案
        let _ = localization.currentLanguage
        let isDark = colorScheme == .dark

        NavigationStack {
            ZStack {
                IOSGlassBackground()

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        appearanceAndLanguageSection(isDark: isDark)
                        detectionAndClippingSection(isDark: isDark)
                        storageSection(isDark: isDark)
                        aboutSection(isDark: isDark)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    // 为底部浮层 IOSFloatingTabBar 预留充足安全空间
                    .padding(.bottom, 112)
                }
                .scrollIndicators(.hidden)
                .scrollContentBackground(.hidden)
            }
            .navigationTitle(IOSLocalization.t("ios_settings_title"))
            .navigationBarTitleDisplayMode(.large)
        }
        .onAppear {
            refreshCacheSize()
        }
        .onChange(of: analysisEngine.isAnalyzing) { _, _ in
            refreshCacheSize()
        }
        .onChange(of: importService.isImporting) { _, _ in
            refreshCacheSize()
        }
        .alert(
            IOSLocalization.t("ios_settings_clear_cache_title"),
            isPresented: $showClearCacheConfirm
        ) {
            Button(IOSLocalization.t("ios_common_cancel"), role: .cancel) {}
            Button(IOSLocalization.t("ios_settings_clear_cache"), role: .destructive) {
                performClearImportCache()
            }
        } message: {
            Text(IOSLocalization.t("ios_settings_clear_cache_message"))
        }
        .alert(
            IOSLocalization.t("ios_common_error"),
            isPresented: $showCacheErrorAlert
        ) {
            Button(IOSLocalization.t("ios_common_ok"), role: .cancel) {}
        } message: {
            Text(cacheErrorMessage ?? "")
        }
    }

    // MARK: - 1. Appearance & Language

    private func appearanceAndLanguageSection(isDark: Bool) -> some View {
        IOSGlassCard {
            VStack(alignment: .leading, spacing: 16) {
                sectionHeader(
                    titleKey: "ios_settings_section_appearance",
                    systemImage: "paintbrush.pointed.fill",
                    isDark: isDark
                )

                // 深浅外观选择器（Dark / Light / System）
                VStack(alignment: .leading, spacing: 8) {
                    Text(IOSLocalization.t("ios_settings_appearance_mode"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)

                    Picker(
                        IOSLocalization.t("ios_settings_appearance_mode"),
                        selection: Binding(
                            get: { appearanceModeRaw },
                            set: { newValue in
                                guard appearanceModeRaw != newValue else { return }
                                IOSHaptics.light()
                                withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                                    appearanceModeRaw = newValue
                                }
                            }
                        )
                    ) {
                        ForEach([IOSAppearanceMode.dark, .light, .system]) { mode in
                            Text(IOSLocalization.t(mode.titleKey))
                                .tag(mode.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                Divider()
                    .opacity(isDark ? 0.25 : 0.45)

                // 主题色卡（4 套 HighlightMoment 专属色板）
                VStack(alignment: .leading, spacing: 10) {
                    Text(IOSLocalization.t("ios_settings_theme"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)

                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10)
                        ],
                        spacing: 10
                    ) {
                        ForEach(AppTheme.allCases) { theme in
                            themeSwatchButton(for: theme, isDark: isDark)
                        }
                    }
                }

                Divider()
                    .opacity(isDark ? 0.25 : 0.45)

                // 界面语言切换（简体中文 / English）
                VStack(alignment: .leading, spacing: 8) {
                    Text(IOSLocalization.t("ios_settings_language"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)

                    Picker(
                        IOSLocalization.t("ios_settings_language"),
                        selection: Binding(
                            get: {
                                localization.isChinese ? "zh-Hans" : "en"
                            },
                            set: { code in
                                guard localization.currentLanguage != code else { return }
                                IOSHaptics.light()
                                withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                                    localization.switchLanguage(to: code)
                                }
                            }
                        )
                    ) {
                        Text("简体中文").tag("zh-Hans")
                        Text("English").tag("en")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
        }
    }

    private func themeSwatchButton(for item: AppTheme, isDark: Bool) -> some View {
        let palette = item.palette
        let isSelected = themeManager.currentTheme == item
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let cardFill: Color = isSelected
            ? palette.accent.opacity(isDark ? 0.16 : 0.11)
            : (isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.03))
        let strokeColor: Color = isSelected
            ? palette.accent.opacity(0.85)
            : (isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.08))
        let strokeWidth: CGFloat = isSelected ? 1.5 : 1.0

        return Button {
            guard themeManager.currentTheme != item else { return }
            IOSHaptics.light()
            withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                themeManager.select(item)
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                themeSwatchPreview(palette: palette, isSelected: isSelected)

                VStack(alignment: .leading, spacing: 2) {
                    Text(IOSLocalization.t(item.titleKey))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(IOSLocalization.t(item.subtitleKey))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(shape.fill(cardFill))
            .overlay(shape.strokeBorder(strokeColor, lineWidth: strokeWidth))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(IOSLocalization.t(item.titleKey)))
        .accessibilityValue(Text(IOSLocalization.t(item.subtitleKey)))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func themeSwatchPreview(palette: ThemePalette, isSelected: Bool) -> some View {
        let previewShape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return ZStack(alignment: .bottomLeading) {
            previewShape
                .fill(
                    LinearGradient(
                        colors: [palette.darkBg, palette.panelBg],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RadialGradient(
                        colors: [palette.ambientGlow.opacity(0.35), Color.clear],
                        center: .bottomTrailing,
                        startRadius: 2,
                        endRadius: 56
                    )
                    .clipShape(previewShape)
                )
                .frame(height: 36)

            HStack(spacing: 6) {
                Circle()
                    .fill(palette.accent)
                    .frame(width: 10, height: 10)
                Capsule()
                    .fill(palette.accentLight.opacity(0.88))
                    .frame(width: 24, height: 4)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(palette.accentLight)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 7)
        }
    }

    // MARK: - 2. Detection & Clipping

    private func detectionAndClippingSection(isDark: Bool) -> some View {
        IOSGlassCard {
            VStack(alignment: .leading, spacing: 16) {
                sectionHeader(
                    titleKey: "ios_settings_section_detection",
                    systemImage: "basketball.fill",
                    isDark: isDark
                )

                // 默认机位模式（Fixed / Dynamic）
                VStack(alignment: .leading, spacing: 8) {
                    Text(IOSLocalization.t("ios_settings_camera_mode"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)

                    Picker(
                        IOSLocalization.t("ios_settings_camera_mode"),
                        selection: Binding(
                            get: {
                                CameraMode(rawValue: settings.cameraMode)?.rawValue ?? CameraMode.fixed.rawValue
                            },
                            set: { newValue in
                                guard settings.cameraMode != newValue else { return }
                                IOSHaptics.light()
                                withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                                    settings.cameraMode = newValue
                                }
                            }
                        )
                    ) {
                        Text(IOSLocalization.t("ios_import_camera_fixed")).tag(CameraMode.fixed.rawValue)
                        Text(IOSLocalization.t("ios_import_camera_dynamic")).tag(CameraMode.dynamic.rawValue)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Text(
                        settings.cameraMode == CameraMode.dynamic.rawValue
                            ? IOSLocalization.t("ios_import_camera_dynamic_desc")
                            : IOSLocalization.t("ios_import_camera_fixed_desc")
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Divider()
                    .opacity(isDark ? 0.25 : 0.45)

                // 检测灵敏度（Balanced / High Recall）
                VStack(alignment: .leading, spacing: 8) {
                    Text(IOSLocalization.t("ios_settings_sensitivity"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)

                    Picker(
                        IOSLocalization.t("ios_settings_sensitivity"),
                        selection: Binding(
                            get: {
                                settings.detectionSensitivity == DetectionSensitivity.balanced.rawValue
                                    ? DetectionSensitivity.balanced.rawValue
                                    : DetectionSensitivity.highRecall.rawValue
                            },
                            set: { newValue in
                                guard settings.detectionSensitivity != newValue else { return }
                                IOSHaptics.light()
                                withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                                    settings.detectionSensitivity = newValue
                                }
                            }
                        )
                    ) {
                        Text(IOSLocalization.t("settings_mode_balanced"))
                            .tag(DetectionSensitivity.balanced.rawValue)
                        Text(IOSLocalization.t("settings_mode_loose"))
                            .tag(DetectionSensitivity.highRecall.rawValue)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Text(
                        settings.detectionSensitivity == DetectionSensitivity.balanced.rawValue
                            ? IOSLocalization.t("settings_mode_balanced_desc")
                            : IOSLocalization.t("settings_mode_loose_desc")
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Divider()
                    .opacity(isDark ? 0.25 : 0.45)

                // 前置保留时长（0.0s - 10.0s）
                durationControlRow(
                    titleKey: "ios_settings_lead_time",
                    systemImage: "backward.fill",
                    value: $settings.clipLeadSeconds
                )

                Divider()
                    .opacity(isDark ? 0.25 : 0.45)

                // 后置保留时长（0.0s - 10.0s）
                durationControlRow(
                    titleKey: "ios_settings_trail_time",
                    systemImage: "forward.fill",
                    value: $settings.clipTrailSeconds
                )
            }
        }
    }

    private func durationControlRow(
        titleKey: String,
        systemImage: String,
        value: Binding<Double>
    ) -> some View {
        let clampedBinding = Binding<Double>(
            get: { min(10.0, max(0.0, value.wrappedValue)) },
            set: { value.wrappedValue = min(10.0, max(0.0, ($0 * 2.0).rounded() / 2.0)) }
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(themeManager.palette.accent)
                    .accessibilityHidden(true)

                Text(IOSLocalization.t(titleKey))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)

                Spacer()

                Text(IOSLocalization.t("ios_settings_seconds_value", clampedBinding.wrappedValue))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(themeManager.palette.accent)
            }

            HStack(spacing: 12) {
                Slider(value: clampedBinding, in: 0.0...10.0, step: 0.5)
                    .tint(themeManager.palette.accent)
                    .frame(minHeight: 44)
                    .accessibilityLabel(Text(IOSLocalization.t(titleKey)))
                    .accessibilityValue(Text(IOSLocalization.t("ios_settings_seconds_value", clampedBinding.wrappedValue)))

                Stepper("", value: clampedBinding, in: 0.0...10.0, step: 0.5)
                    .labelsHidden()
                    .frame(minHeight: 44)
                    .accessibilityLabel(Text(IOSLocalization.t(titleKey)))
            }
        }
    }

    // MARK: - 3. Storage

    private func storageSection(isDark: Bool) -> some View {
        IOSGlassCard {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader(
                    titleKey: "ios_settings_section_storage",
                    systemImage: "internaldrive.fill",
                    isDark: isDark
                )

                HStack(spacing: 12) {
                    Text(IOSLocalization.t("ios_settings_import_cache"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)

                    Spacer()

                    Text(formattedCacheSize)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .frame(minHeight: 28)

                Button {
                    showClearCacheConfirm = true
                } label: {
                    Label(IOSLocalization.t("ios_settings_clear_cache"), systemImage: "trash")
                }
                .buttonStyle(.iosGlass(.destructive, expandsHorizontally: true))
                .disabled(analysisEngine.isAnalyzing || importService.isImporting || importCacheBytes == 0)

                if analysisEngine.isAnalyzing {
                    Label(IOSLocalization.t("ios_settings_clear_cache_busy"), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let cacheFeedbackMessage {
                    Label(cacheFeedbackMessage, systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.neonGreen)
                        .transition(.opacity)
                }
            }
        }
    }

    // MARK: - 4. About

    private func aboutSection(isDark: Bool) -> some View {
        IOSGlassCard {
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader(
                    titleKey: "ios_settings_section_about",
                    systemImage: "info.circle.fill",
                    isDark: isDark
                )

                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(IOSLocalization.t("app_name"))
                            .font(.headline)
                            .foregroundStyle(.primary)

                        HStack(spacing: 6) {
                            Text(IOSLocalization.t("ios_settings_version"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(appVersionText)
                                .font(.caption.weight(.medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()

                    IOSGlassBadge(
                        IOSLocalization.t("ios_studio_offline_badge"),
                        systemImage: "cpu.fill",
                        tint: themeManager.palette.accent
                    )
                }

                Divider()
                    .opacity(isDark ? 0.25 : 0.45)

                Text(IOSLocalization.t("ios_settings_privacy_note"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Helpers

    private func sectionHeader(titleKey: String, systemImage: String, isDark: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(themeManager.palette.accent)
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(themeManager.palette.accent.opacity(isDark ? 0.18 : 0.12))
                )
                .accessibilityHidden(true)

            Text(IOSLocalization.t(titleKey))
                .font(.headline)
                .foregroundStyle(.primary)
        }
    }

    private func refreshCacheSize() {
        importCacheBytes = importService.importCacheSizeBytes()
    }

    private func performClearImportCache() {
        guard !analysisEngine.isAnalyzing, !importService.isImporting else {
            return
        }
        do {
            let freed = try importService.clearImportCache()
            importCacheBytes = importService.importCacheSizeBytes()
            let formatted = ByteCountFormatter.string(fromByteCount: max(0, freed), countStyle: .file)
            withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                cacheFeedbackMessage = IOSLocalization.t("ios_settings_cache_cleared", formatted)
            }
            IOSHaptics.success()
        } catch {
            cacheErrorMessage = error.localizedDescription
            showCacheErrorAlert = true
            IOSHaptics.warning()
        }
    }
}
#endif
