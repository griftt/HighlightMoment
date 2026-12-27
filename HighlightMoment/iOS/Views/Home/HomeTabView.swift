#if os(iOS)
//
//  HomeTabView.swift
//  HighlightMoment
//
//  一级页 Tab 1 · 首页（全 App 唯一导入入口）：
//  HIGHLIGHT 品牌字标 + 右上拍摄指南、时段问候、最近一场电影感主卡、
//  条件断点续跑烟熏玻璃卡、双列快捷磁贴（全部场次 / 文件导入）与全宽纯白胶囊「导入新比赛」主 CTA
//

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation
import UIKit

struct HomeTabView: View {
    let onOpenGame: (String) -> Void
    let onSwitchToGames: () -> Void
    let onOpenCameraGuide: () -> Void
    let onPresentImport: (IOSStudioImportDraft) -> Void
    let onResumeCheckpoint: () -> Void

    @ObservedObject private var store = IOSLibraryStore.shared
    @ObservedObject private var engine = IOSAnalysisEngine.shared
    @ObservedObject private var importService = IOSPhotoLibraryImportService.shared
    @ObservedObject private var localization = LocalizationManager.shared

    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var dismissedErrorBanner = false
    @State private var showDiscardCheckpointConfirm = false

    private var displayedSessions: [IOSSessionAggregate] {
        #if DEBUG
        if IOSDemoScreen.active == .empty { return [] }
        if IOSDemoScreen.active == .home || IOSDemoScreen.active == .guide {
            return IOSDemoPreviewData.demoSessions
        }
        #endif
        return store.sessions
    }

    private var displayedCheckpoint: IOSAnalysisCheckpoint? {
        #if DEBUG
        if IOSDemoScreen.active == .empty { return nil }
        if IOSDemoScreen.active == .home || IOSDemoScreen.active == .guide {
            return IOSDemoPreviewData.demoCheckpoint
        }
        #endif
        return engine.pendingCheckpoint
    }

    private var latestSession: IOSSessionAggregate? {
        displayedSessions.first
    }

    private var greetingText: String {
        let hour = Calendar.current.component(.hour, from: Date())
        if hour < 12 {
            return IOSLocalization.t("ios_v3_greeting_morning")
        } else if hour < 18 {
            return IOSLocalization.t("ios_v3_greeting_afternoon")
        } else {
            return IOSLocalization.t("ios_v3_greeting_evening")
        }
    }

    private var currentErrorMessage: String? {
        if let err = importService.errorMessage, !err.isEmpty { return err }
        if let err = engine.errorMessage, !err.isEmpty { return err }
        return nil
    }

    var body: some View {
        let _ = localization.currentLanguage

        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 15) {
                topBar
                greetingSection

                if !dismissedErrorBanner, let errorText = currentErrorMessage {
                    errorBanner(errorText)
                }

                if let latest = latestSession {
                    featuredGameHeroCard(latest)
                } else {
                    firstRunHeroCard
                }

                if let checkpoint = displayedCheckpoint {
                    resumeCheckpointSection(checkpoint)
                }

                shortcutTilesGrid

                if importService.isImporting {
                    importProgressCard
                } else {
                    PhotosPicker(
                        selection: $selectedPhotoItems,
                        matching: .videos,
                        preferredItemEncoding: .current
                    ) {
                        Label(
                            IOSLocalization.t("ios_home_import_new"),
                            systemImage: "plus"
                        )
                    }
                    .buttonStyle(.iosAction(.primary, expandsHorizontally: true))
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 96)
        }
        .onChange(of: selectedPhotoItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let captured = newItems
            selectedPhotoItems = []
            startPhotosImport(captured)
        }
        .onChange(of: importService.errorMessage) { _, _ in dismissedErrorBanner = false }
        .onChange(of: engine.errorMessage) { _, _ in dismissedErrorBanner = false }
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
        .alert(
            IOSLocalization.t("ios_checkpoint_discard_confirm_title"),
            isPresented: $showDiscardCheckpointConfirm
        ) {
            Button(IOSLocalization.t("ios_checkpoint_discard"), role: .destructive) {
                IOSHaptics.warning()
                engine.discardCheckpoint()
            }
            Button(IOSLocalization.t("ios_common_cancel"), role: .cancel) {}
        } message: {
            Text(IOSLocalization.t("ios_checkpoint_discard_confirm_message"))
        }
    }

    // MARK: - Top Bar & Greeting

    private var topBar: some View {
        HStack {
            IOSBrandWordmark("HIGHLIGHT")
            Spacer()
            IOSGlassCircleButton(
                systemImage: "viewfinder",
                accessibilityLabel: IOSLocalization.t("ios_v3_guide_title")
            ) {
                onOpenCameraGuide()
            }
        }
    }

    private var greetingSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(greetingText)
                .font(.system(size: 26, weight: .bold))
                .tracking(-0.4)
                .foregroundStyle(IOSDesign.textPrimary)

            Text(IOSLocalization.t("ios_v3_home_editorial_sub"))
                .font(.system(size: 13.5))
                .foregroundStyle(IOSDesign.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Featured Latest Game Hero Card

    private func featuredGameHeroCard(_ session: IOSSessionAggregate) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

        return ZStack(alignment: .bottom) {
            HomeHeroThumbnail(clipURL: session.coverClipURL)

            LinearGradient(
                stops: [
                    .init(color: IOSDesign.obsidianBg.opacity(0.05), location: 0.12),
                    .init(color: IOSDesign.obsidianBg.opacity(0.42), location: 0.54),
                    .init(color: IOSDesign.obsidianBg.opacity(0.94), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(IOSLocalization.t("ios_v3_home_latest_kicker"))
                        .font(.system(size: 10.5, weight: .bold))
                        .tracking(1.0)
                        .foregroundStyle(IOSDesign.themeOrangeWarm)

                    Text(session.name)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(IOSDesign.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(IOSLocalization.t("ios_home_kept_goals", session.keepCount))
                        if session.playerCount > 0 {
                            Text("·")
                            Text(IOSLocalization.t("ios_library_players_count", session.playerCount))
                        }
                        Text("·")
                        Text(formatDuration(session.totalDuration))
                    }
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(IOSDesign.textSecondary)
                    .lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: "play")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background {
                        Circle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                        Circle().fill(Color.white.opacity(0.12))
                    }
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 15)
        }
        .aspectRatio(16.0 / 10.2, contentMode: .fit)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
        .contentShape(shape)
        .onTapGesture {
            IOSHaptics.light()
            onOpenGame(session.name)
        }
    }

    private var firstRunHeroCard: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

        return ZStack(alignment: .bottomLeading) {
            ZStack {
                Color(red: 18.0 / 255.0, green: 14.0 / 255.0, blue: 12.0 / 255.0)
                RadialGradient(
                    colors: [IOSDesign.themeOrange.opacity(0.32), .clear],
                    center: UnitPoint(x: 0.78, y: 0.22),
                    startRadius: 10,
                    endRadius: 210
                )
                IOSHoopBrandMark(size: 62)
                    .offset(y: -24)
            }

            LinearGradient(
                colors: [.clear, IOSDesign.obsidianBg.opacity(0.92)],
                startPoint: .center,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 5) {
                Text(IOSLocalization.t("ios_home_empty_headline"))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(IOSDesign.textPrimary)

                Text(IOSLocalization.t("ios_home_empty_subheadline"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(IOSDesign.textSecondary)
                    .lineLimit(2)
            }
            .padding(16)
        }
        .aspectRatio(16.0 / 10.2, contentMode: .fit)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
    }

    // MARK: - Conditional Resume Checkpoint Card

    private func resumeCheckpointSection(_ checkpoint: IOSAnalysisCheckpoint) -> some View {
        let totalSegments = max(1, checkpoint.segments.count)
        let currentSeg = min(max(1, checkpoint.currentSegmentIndex + 1), totalSegments)
        let savedGoals = checkpoint.exportedClipRelativePaths.count
        let progress = estimatedProgress(for: checkpoint)

        return VStack(alignment: .leading, spacing: 8) {
            Text(IOSLocalization.t("ios_v3_home_resume_section"))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.88))

            IOSSmokedGlassCard(cornerRadius: 18, padding: 12) {
                HStack(spacing: 12) {
                    Color(red: 22.0 / 255.0, green: 17.0 / 255.0, blue: 14.0 / 255.0)
                        .overlay {
                            if let rel = checkpoint.exportedClipRelativePaths.last,
                               let cached = IOSThumbnailCache.image(forRelativePath: rel) {
                                Image(uiImage: cached)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(IOSDesign.themeOrangeWarm)
                            }
                        }
                        .frame(width: 52, height: 42)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75)
                        )

                    VStack(alignment: .leading, spacing: 5) {
                        Text(checkpoint.sessionName)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(IOSDesign.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Text(IOSLocalization.t("ios_v3_home_resume_meta", currentSeg, totalSegments, savedGoals))
                            .font(.system(size: 11.5))
                            .monospacedDigit()
                            .foregroundStyle(IOSDesign.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        // 细主题橙微光进度条
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(0.14))
                                Capsule(style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [IOSDesign.themeOrange, IOSDesign.themeOrangeWarm],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(width: max(8, geo.size.width * progress))
                                    .shadow(color: IOSDesign.themeOrange.opacity(0.55), radius: 4, x: 0, y: 0)
                            }
                        }
                        .frame(height: 3.5)
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(IOSDesign.textTertiary)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    IOSHaptics.medium()
                    onResumeCheckpoint()
                }
            }
            .contextMenu {
                Button {
                    onResumeCheckpoint()
                } label: {
                    Label(IOSLocalization.t("ios_home_resume_cta"), systemImage: "play.fill")
                }
                Button(role: .destructive) {
                    showDiscardCheckpointConfirm = true
                } label: {
                    Label(IOSLocalization.t("ios_checkpoint_discard"), systemImage: "trash")
                }
            }
        }
    }

    // MARK: - 2-Column Smoked-Glass Shortcut Tiles

    private var shortcutTilesGrid: some View {
        HStack(spacing: 10) {
            Button {
                IOSHaptics.light()
                onSwitchToGames()
            } label: {
                IOSSmokedGlassCard(cornerRadius: 16, padding: 13) {
                    HStack(spacing: 10) {
                        Image(systemName: "square.stack.3d.up")
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.86))
                            .frame(width: 24)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(IOSLocalization.t("ios_v3_home_shortcut_games"))
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(IOSDesign.textPrimary)
                                .lineLimit(1)
                            Text(IOSLocalization.t("ios_home_games_count", displayedSessions.count))
                                .font(.system(size: 11.5))
                                .monospacedDigit()
                                .foregroundStyle(IOSDesign.textSecondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 34)
                }
            }
            .buttonStyle(.plain)

            Button {
                IOSHaptics.light()
                showFileImporter = true
            } label: {
                IOSSmokedGlassCard(cornerRadius: 16, padding: 13) {
                    HStack(spacing: 10) {
                        Image(systemName: "folder")
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.86))
                            .frame(width: 24)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(IOSLocalization.t("ios_v3_home_shortcut_files"))
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(IOSDesign.textPrimary)
                                .lineLimit(1)
                            Text(IOSLocalization.t("ios_v3_home_shortcut_files_sub"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(IOSDesign.textSecondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 34)
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Import Progress & Error Banner

    private var importProgressCard: some View {
        IOSSmokedGlassCard(cornerRadius: 18, padding: 14, highlighted: true) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(importService.statusMessage)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(IOSDesign.textPrimary)
                    Spacer()
                    Text("\(Int((importService.overallProgress * 100).rounded()))%")
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(IOSDesign.themeOrangeWarm)
                }

                ProgressView(value: importService.overallProgress)
                    .tint(IOSDesign.themeOrange)

                Button {
                    IOSHaptics.light()
                    importService.cancelImport()
                } label: {
                    Text(IOSLocalization.t("ios_common_cancel"))
                }
                .buttonStyle(.iosAction(.destructive, compact: true, expandsHorizontally: true))
            }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        IOSSmokedGlassCard(cornerRadius: 14, padding: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Color(red: 1.0, green: 0.42, blue: 0.39))
                    .padding(.top, 1)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(IOSDesign.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button {
                    dismissedErrorBanner = true
                    importService.errorMessage = nil
                    engine.errorMessage = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(IOSDesign.textSecondary)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Helpers

    private func estimatedProgress(for checkpoint: IOSAnalysisCheckpoint) -> Double {
        let total = checkpoint.segments.reduce(0) { $0 + $1.effectiveDuration }
        guard total > 0.1 else { return 0.1 }
        let idx = min(max(0, checkpoint.currentSegmentIndex), checkpoint.segments.count)
        let prior = checkpoint.segments.prefix(idx).reduce(0) { $0 + $1.effectiveDuration }
        let currentPart: TimeInterval
        if idx < checkpoint.segments.count {
            let seg = checkpoint.segments[idx]
            currentPart = max(0, min(checkpoint.lastProcessedTime - seg.effectiveStartTime, seg.effectiveDuration))
        } else {
            currentPart = 0
        }
        return min(max((prior + currentPart) / total, 0.05), 0.99)
    }

    private func startPhotosImport(_ items: [PhotosPickerItem]) {
        dismissedErrorBanner = false
        engine.errorMessage = nil
        Task {
            do {
                let segments = try await importService.importPhotosPickerItems(items)
                presentImport(segments: segments)
            } catch {}
        }
    }

    private func startFilesImport(_ urls: [URL]) {
        dismissedErrorBanner = false
        engine.errorMessage = nil
        Task {
            do {
                let segments = try await importService.importFileURLs(urls)
                presentImport(segments: segments)
            } catch {}
        }
    }

    private func presentImport(segments: [IOSVideoSegment]) {
        guard !segments.isEmpty else {
            importService.errorMessage = IOSLocalization.t("ios_studio_import_err_empty")
            return
        }
        let draft = IOSStudioImportDraft(segments: segments)
        onPresentImport(draft)
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Home Hero Thumbnail Loader

private struct HomeHeroThumbnail: View {
    let clipURL: URL?
    @State private var image: UIImage?

    var body: some View {
        Color(red: 20.0 / 255.0, green: 16.0 / 255.0, blue: 13.0 / 255.0)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    IOSHoopBrandMark(size: 56)
                        .opacity(0.65)
                }
            }
            .clipped()
            .task(id: clipURL) {
                await load()
            }
    }

    private func load() async {
        guard let clipURL else {
            image = nil
            return
        }
        let key = IOSAppPaths.relativePath(for: clipURL)
        if let cached = IOSThumbnailCache.image(forRelativePath: key) {
            image = cached
            return
        }
        let generated = await Task.detached(priority: .utility) { () -> UIImage? in
            guard FileManager.default.fileExists(atPath: clipURL.path) else { return nil }
            let asset = AVURLAsset(url: clipURL)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 720, height: 480)
            let t = CMTime(seconds: 0.4, preferredTimescale: 600)
            if let res = try? await generator.image(at: t) { return UIImage(cgImage: res.image) }
            if let fb = try? await generator.image(at: .zero) { return UIImage(cgImage: fb.image) }
            return nil
        }.value
        if let generated { IOSThumbnailCache.setImage(generated, forRelativePath: key) }
        if !Task.isCancelled { image = generated }
    }
}
#endif
