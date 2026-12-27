#if os(iOS)
//
//  StudioView.swift
//  HighlightMoment
//
//  iOS 工作台主视图：待机导入（相册/文件 + 断点续传 + 机位指南）、实时分析与完成总结
//

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct StudioView: View {
    let onOpenLibrary: (_ sessionName: String?) -> Void

    @ObservedObject private var engine = IOSAnalysisEngine.shared
    @ObservedObject private var importService = IOSPhotoLibraryImportService.shared
    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var localization = LocalizationManager.shared

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var showCameraGuide = false

    @State private var showImportSheet = false
    @State private var activeDraft = IOSStudioImportDraft(segments: [])
    @State private var dismissedErrorBanner = false

    init(onOpenLibrary: @escaping (_ sessionName: String?) -> Void) {
        self.onOpenLibrary = onOpenLibrary
    }

    var body: some View {
        let _ = localization.currentLanguage
        let palette = theme.palette
        let isDark = colorScheme == .dark

        ZStack {
            IOSGlassBackground()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    brandHeader(palette: palette)

                    if engine.isAnalyzing {
                        StudioAnalysisProgressView(
                            progressState: engine.progressState,
                            onPause: { engine.pause() },
                            onResume: { engine.resume() },
                            onStop: { engine.stop() }
                        )
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
                    } else if let summary = engine.latestSummary {
                        completionSummaryView(summary: summary, palette: palette, isDark: isDark)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
                    } else {
                        idleView(palette: palette, isDark: isDark)
                            .transition(reduceMotion ? .opacity : .opacity)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                // 预留充足底部空间，确保在 iPhone 14 Pro (393×852pt) 上不被 IOSFloatingTabBar 遮挡
                .padding(.bottom, 120)
                .animation(
                    IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion),
                    value: studioPhaseKey
                )
            }
        }
        .onAppear {
            if engine.onClipsReady == nil {
                engine.onClipsReady = { sessionName, payloads in
                    IOSLibraryStore.shared.ingestAnalyzedClips(
                        sessionName: sessionName,
                        payloads: payloads
                    )
                }
            }
            if engine.onSingleClipCreated == nil {
                engine.onSingleClipCreated = { payload in
                    IOSLibraryStore.shared.ingestAnalyzedClips(
                        sessionName: payload.sessionName,
                        payloads: [payload]
                    )
                }
            }
            engine.refreshPendingCheckpoint()
        }
        .onChange(of: selectedPhotoItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let captured = newItems
            selectedPhotoItems = []
            startPhotosImport(captured)
        }
        .onChange(of: importService.errorMessage) { _, _ in
            dismissedErrorBanner = false
        }
        .onChange(of: engine.errorMessage) { _, _ in
            dismissedErrorBanner = false
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.movie, .video],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                guard !urls.isEmpty else { return }
                startFilesImport(urls)
            case .failure(let error):
                dismissedErrorBanner = false
                importService.errorMessage = error.localizedDescription
            }
        }
        .sheet(isPresented: $showImportSheet) {
            StudioImportSheetView(
                draft: $activeDraft,
                initialPreviewFrame: engine.previewFrame,
                onStart: { finalizedDraft in
                    showImportSheet = false
                    engine.startAnalysis(draft: finalizedDraft)
                },
                onCancel: {
                    showImportSheet = false
                }
            )
            .interactiveDismissDisabled(importService.isImporting)
        }
        .sheet(isPresented: $showCameraGuide) {
            IOSCameraGuideSheet()
        }
    }

    // MARK: - Brand Header

    private func brandHeader(palette: ThemePalette) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(IOSLocalization.t("ios_studio_title"))
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(.primary)

                    IOSGlassBadge(
                        IOSLocalization.t("ios_studio_offline_badge"),
                        systemImage: "cpu.fill",
                        tint: palette.accent
                    )
                }

                Text(IOSLocalization.t("ios_studio_subtitle"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            Button {
                IOSHaptics.light()
                showCameraGuide = true
            } label: {
                Image(systemName: "questionmark.circle.fill")
                    .font(.title3.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.iosGlass(.secondary, compact: true))
            .accessibilityLabel(Text(IOSLocalization.t("ios_studio_camera_guide")))
        }
    }

    // MARK: - Idle State

    private func idleView(palette: ThemePalette, isDark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let checkpoint = engine.pendingCheckpoint {
                StudioCheckpointBannerView(
                    checkpoint: checkpoint,
                    onResume: {
                        engine.resumeFromCheckpoint()
                    },
                    onDiscard: {
                        engine.discardCheckpoint()
                    }
                )
            }

            if !dismissedErrorBanner, let errorText = currentErrorMessage {
                errorBanner(message: errorText, isDark: isDark)
            }

            importHeroCard(palette: palette, isDark: isDark)

            Button {
                IOSHaptics.light()
                showCameraGuide = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "viewfinder.circle.fill")
                        .font(.title3)
                        .foregroundStyle(palette.accent)
                    Text(IOSLocalization.t("ios_studio_camera_guide"))
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
            .buttonStyle(.iosGlass(.secondary, expandsHorizontally: true))
        }
    }

    private func importHeroCard(palette: ThemePalette, isDark: Bool) -> some View {
        IOSGlassCard(cornerRadius: 24, padding: 20, isHighlighted: true) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [palette.accentLight, palette.accentDeep],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 52, height: 52)
                            .shadow(color: palette.accent.opacity(0.35), radius: 10, x: 0, y: 4)

                        Image(systemName: "basketball.fill")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(.white)
                            .accessibilityHidden(true)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(IOSLocalization.t("ios_studio_import_title"))
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.primary)

                        Text(IOSLocalization.t("ios_studio_import_subtitle"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if importService.isImporting {
                    importProgressBox(palette: palette, isDark: isDark)
                } else {
                    VStack(spacing: 10) {
                        PhotosPicker(
                            selection: $selectedPhotoItems,
                            matching: .videos,
                            preferredItemEncoding: .current
                        ) {
                            Label(
                                IOSLocalization.t("ios_studio_import_photos"),
                                systemImage: "photo.on.rectangle.angled"
                            )
                        }
                        .buttonStyle(.iosGlass(.primary, expandsHorizontally: true))

                        Button {
                            IOSHaptics.light()
                            showFileImporter = true
                        } label: {
                            Label(
                                IOSLocalization.t("ios_studio_import_files"),
                                systemImage: "folder.fill"
                            )
                        }
                        .buttonStyle(.iosGlass(.secondary, expandsHorizontally: true))
                    }
                }
            }
        }
    }

    private func importProgressBox(palette: ThemePalette, isDark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(importService.statusMessage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text("\(Int((importService.overallProgress * 100).rounded()))%")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(palette.accent)
            }

            ProgressView(value: importService.overallProgress)
                .tint(palette.accent)

            Button {
                IOSHaptics.light()
                importService.cancelImport()
            } label: {
                Text(IOSLocalization.t("ios_common_cancel"))
            }
            .buttonStyle(.iosGlass(.destructive, compact: true, expandsHorizontally: true))
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.04))
        )
    }

    private func errorBanner(message: String, isDark: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.brandRed)
                .padding(.top, 2)
                .accessibilityHidden(true)

            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            Button {
                dismissedErrorBanner = true
                importService.errorMessage = nil
                engine.errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(Text(IOSLocalization.t("ios_common_close")))
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.brandRed.opacity(isDark ? 0.16 : 0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.brandRed.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: - Completion Summary State

    private func completionSummaryView(
        summary: IOSSessionSummary,
        palette: ThemePalette,
        isDark: Bool
    ) -> some View {
        IOSGlassCard(cornerRadius: 24, padding: 20, isHighlighted: true) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Color.neonGreen.opacity(isDark ? 0.22 : 0.14))
                            .frame(width: 52, height: 52)
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(Color.neonGreen)
                            .accessibilityHidden(true)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(IOSLocalization.t("ios_summary_title"))
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.primary)

                        Text(
                            IOSLocalization.t(
                                "ios_summary_subtitle",
                                summary.goalsDetected,
                                formatElapsed(summary.elapsedSeconds)
                            )
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(spacing: 10) {
                    summaryMetricCard(
                        title: IOSLocalization.t("ios_summary_goals"),
                        value: "\(summary.goalsDetected)",
                        tint: palette.accent,
                        isDark: isDark
                    )
                    summaryMetricCard(
                        title: IOSLocalization.t("ios_summary_elapsed"),
                        value: formatElapsed(summary.elapsedSeconds),
                        tint: Color.neonGreen,
                        isDark: isDark
                    )
                    summaryMetricCard(
                        title: IOSLocalization.t("ios_summary_avg_fps"),
                        value: summary.averageFPS > 0.1 ? String(format: "%.1f", summary.averageFPS) : "—",
                        tint: Color.neonBlue,
                        isDark: isDark
                    )
                }

                VStack(spacing: 10) {
                    Button {
                        IOSHaptics.success()
                        onOpenLibrary(summary.sessionName)
                    } label: {
                        Label(
                            IOSLocalization.t("ios_summary_open_library"),
                            systemImage: "film.stack.fill"
                        )
                    }
                    .buttonStyle(.iosGlass(.primary, expandsHorizontally: true))

                    Button {
                        IOSHaptics.light()
                        engine.resetToIdle()
                    } label: {
                        Label(
                            IOSLocalization.t("ios_summary_new_session"),
                            systemImage: "plus.circle"
                        )
                    }
                    .buttonStyle(.iosGlass(.secondary, expandsHorizontally: true))
                }
            }
        }
    }

    private func summaryMetricCard(
        title: String,
        value: String,
        tint: Color,
        isDark: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Text(value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.04))
        )
    }

    // MARK: - Helpers

    private var studioPhaseKey: String {
        if engine.isAnalyzing { return "analyzing" }
        if engine.latestSummary != nil { return "summary" }
        return "idle"
    }

    private var currentErrorMessage: String? {
        if let err = importService.errorMessage, !err.isEmpty { return err }
        if let err = engine.errorMessage, !err.isEmpty { return err }
        return nil
    }

    private func startPhotosImport(_ items: [PhotosPickerItem]) {
        dismissedErrorBanner = false
        engine.errorMessage = nil
        Task {
            do {
                let segments = try await importService.importPhotosPickerItems(items)
                presentImportSheet(with: segments)
            } catch {
                // 错误信息已由 importService.errorMessage 发布
            }
        }
    }

    private func startFilesImport(_ urls: [URL]) {
        dismissedErrorBanner = false
        engine.errorMessage = nil
        Task {
            do {
                let segments = try await importService.importFileURLs(urls)
                presentImportSheet(with: segments)
            } catch {
                // 错误信息已由 importService.errorMessage 发布
            }
        }
    }

    private func presentImportSheet(with segments: [IOSVideoSegment]) {
        guard !segments.isEmpty else {
            importService.errorMessage = IOSLocalization.t("ios_studio_import_err_empty")
            return
        }
        let draft = IOSStudioImportDraft(segments: segments)
        activeDraft = draft
        engine.setDraft(draft)
        showImportSheet = true
    }

    private func formatElapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
#endif
