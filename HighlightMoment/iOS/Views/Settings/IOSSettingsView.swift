#if os(iOS)
//
//  IOSSettingsView.swift
//  HighlightMoment
//
//  iOS V1 设置页：原生 insetGrouped Form（外观与语言、检测与剪辑、存储空间、关于）
//

import SwiftUI
import VideoAnalysisSDK

struct IOSSettingsView: View {
    let showsDoneButton: Bool

    @AppStorage("ios.appearanceMode") private var appearanceModeRaw: String = IOSAppearanceMode.dark.rawValue

    @ObservedObject private var localization = LocalizationManager.shared
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var settings = SettingsService.shared
    @ObservedObject private var analysisEngine = IOSAnalysisEngine.shared
    @ObservedObject private var importService = IOSPhotoLibraryImportService.shared

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var importCacheBytes: Int64 = 0
    @State private var showClearCacheConfirm = false
    @State private var cacheFeedbackMessage: String?
    @State private var cacheErrorMessage: String?
    @State private var showCacheErrorAlert = false

    init(showsDoneButton: Bool = false) {
        self.showsDoneButton = showsDoneButton
    }

    private var accentColor: Color {
        IOSDesign.accent(for: themeManager.currentTheme, colorScheme: colorScheme)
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

        NavigationStack {
            Form {
                appearanceAndLanguageSection
                detectionAndClippingSection
                storageSection
                aboutSection
            }
            .formStyle(.grouped)
            .navigationTitle(IOSLocalization.t("ios_settings_title"))
            .navigationBarTitleDisplayMode(showsDoneButton ? .inline : .large)
            .toolbar {
                if showsDoneButton {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(IOSLocalization.t("ios_common_done")) {
                            IOSHaptics.light()
                            dismiss()
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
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

    private var appearanceAndLanguageSection: some View {
        Section(IOSLocalization.t("ios_settings_section_appearance")) {
            VStack(alignment: .leading, spacing: 10) {
                Text(IOSLocalization.t("ios_settings_appearance_mode"))
                    .font(.body)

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
                    ForEach(IOSAppearanceMode.allCases) { mode in
                        Text(IOSLocalization.t(mode.titleKey))
                            .tag(mode.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(IOSLocalization.t("ios_settings_theme"))
                    Spacer()
                    Text(IOSLocalization.t(themeManager.currentTheme.titleKey))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 12) {
                    ForEach(AppTheme.allCases) { item in
                        themeDotButton(for: item)
                    }
                }
            }
            .padding(.vertical, 2)

            Picker(
                IOSLocalization.t("ios_settings_language"),
                selection: Binding(
                    get: { localization.isChinese ? "zh-Hans" : "en" },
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
        }
    }

    private func themeDotButton(for item: AppTheme) -> some View {
        let isSelected = themeManager.currentTheme == item
        let swatch = IOSDesign.swatchColor(for: item)

        return Button {
            guard themeManager.currentTheme != item else { return }
            IOSHaptics.light()
            withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                themeManager.select(item)
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(swatch)
                        .frame(width: 28, height: 28)

                    if isSelected {
                        Circle()
                            .strokeBorder(swatch, lineWidth: 2)
                            .frame(width: 36, height: 36)
                        Image(systemName: "checkmark")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 44, height: 44)

                Text(IOSLocalization.t(item.titleKey))
                    .font(.caption2.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(IOSLocalization.t(item.titleKey)))
        .accessibilityValue(Text(IOSLocalization.t(item.subtitleKey)))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    // MARK: - 2. Detection & Clipping

    private var detectionAndClippingSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(IOSLocalization.t("ios_settings_camera_mode"))
                    .font(.body)

                Picker(
                    IOSLocalization.t("ios_settings_camera_mode"),
                    selection: Binding(
                        get: {
                            CameraMode(rawValue: settings.cameraMode)?.rawValue ?? CameraMode.fixed.rawValue
                        },
                        set: { newValue in
                            guard settings.cameraMode != newValue else { return }
                            IOSHaptics.light()
                            settings.cameraMode = newValue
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
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 8) {
                Text(IOSLocalization.t("ios_settings_sensitivity"))
                    .font(.body)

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
                            settings.detectionSensitivity = newValue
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
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)

            durationSliderRow(
                titleKey: "ios_settings_lead_time",
                value: $settings.clipLeadSeconds
            )

            durationSliderRow(
                titleKey: "ios_settings_trail_time",
                value: $settings.clipTrailSeconds
            )
        } header: {
            Text(IOSLocalization.t("ios_settings_section_detection"))
        }
    }

    private func durationSliderRow(
        titleKey: String,
        value: Binding<Double>
    ) -> some View {
        let clampedBinding = Binding<Double>(
            get: { min(10.0, max(0.0, value.wrappedValue)) },
            set: { value.wrappedValue = min(10.0, max(0.0, ($0 * 2.0).rounded() / 2.0)) }
        )

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(IOSLocalization.t(titleKey))
                Spacer()
                Text(IOSLocalization.t("ios_settings_seconds_value", clampedBinding.wrappedValue))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(accentColor)
            }

            Slider(value: clampedBinding, in: 0.0...10.0, step: 0.5)
                .tint(accentColor)
                .accessibilityLabel(Text(IOSLocalization.t(titleKey)))
                .accessibilityValue(
                    Text(IOSLocalization.t("ios_settings_seconds_value", clampedBinding.wrappedValue))
                )
        }
        .padding(.vertical, 2)
    }

    // MARK: - 3. Storage

    private var storageSection: some View {
        Section {
            LabeledContent(IOSLocalization.t("ios_settings_import_cache")) {
                Text(formattedCacheSize)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Button(role: .destructive) {
                showClearCacheConfirm = true
            } label: {
                Text(IOSLocalization.t("ios_settings_clear_cache"))
            }
            .disabled(analysisEngine.isAnalyzing || importService.isImporting || importCacheBytes == 0)
        } header: {
            Text(IOSLocalization.t("ios_settings_section_storage"))
        } footer: {
            if analysisEngine.isAnalyzing {
                Text(IOSLocalization.t("ios_settings_clear_cache_busy"))
                    .foregroundStyle(.orange)
            } else if let cacheFeedbackMessage {
                Text(cacheFeedbackMessage)
                    .foregroundStyle(.green)
            }
        }
    }

    // MARK: - 4. About

    private var aboutSection: some View {
        Section {
            LabeledContent(IOSLocalization.t("app_name")) {
                Text(IOSLocalization.t("ios_studio_offline_badge"))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(accentColor)
            }

            LabeledContent(IOSLocalization.t("ios_settings_version")) {
                Text(appVersionText)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(IOSLocalization.t("ios_settings_section_about"))
        } footer: {
            Text(IOSLocalization.t("ios_settings_privacy_note"))
        }
    }

    // MARK: - Helpers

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
