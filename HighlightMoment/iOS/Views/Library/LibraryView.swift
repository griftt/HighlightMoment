#if os(iOS)
//
//  LibraryView.swift
//  HighlightMoment
//
//  iOS V1 精彩库场次列表（空状态引导、Hero 场次卡片、重命名/删除与程序化跳转审核）
//

import SwiftUI
import AVFoundation
import UIKit

struct LibraryView: View {
    @Binding var selectedSessionName: String?
    @Binding var isImmersiveReviewPresented: Bool
    let onSwitchToStudio: () -> Void

    @ObservedObject private var store = IOSLibraryStore.shared
    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var localization = LocalizationManager.shared

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var renamingSessionName: String?
    @State private var renameDraft: String = ""
    @State private var renameError: String?

    @State private var deletingSession: IOSSessionAggregate?

    init(
        selectedSessionName: Binding<String?>,
        isImmersiveReviewPresented: Binding<Bool>,
        onSwitchToStudio: @escaping () -> Void
    ) {
        self._selectedSessionName = selectedSessionName
        self._isImmersiveReviewPresented = isImmersiveReviewPresented
        self.onSwitchToStudio = onSwitchToStudio
    }

    private var heroSession: IOSSessionAggregate? {
        store.sessions.first(where: { $0.pendingCount > 0 }) ?? store.sessions.first
    }

    private var remainingSessions: [IOSSessionAggregate] {
        guard let hero = heroSession else { return [] }
        return store.sessions.filter { $0.id != hero.id }
    }

    var body: some View {
        let _ = localization.currentLanguage
        let isDark = colorScheme == .dark
        let palette = theme.palette

        NavigationStack {
            ZStack {
                IOSGlassBackground()

                if store.sessions.isEmpty {
                    emptyStateView(isDark: isDark, palette: palette)
                } else {
                    sessionsScrollView(isDark: isDark, palette: palette)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $selectedSessionName) { sessionName in
                ClipReviewView(sessionName: sessionName)
                    .onAppear {
                        updateImmersivePresentation(true)
                    }
                    .onDisappear {
                        if selectedSessionName == nil {
                            updateImmersivePresentation(false)
                        }
                    }
            }
        }
        .onAppear {
            validateExternalSelection()
            updateImmersivePresentation(selectedSessionName != nil)
        }
        .onChange(of: selectedSessionName) { _, newValue in
            validateExternalSelection()
            updateImmersivePresentation(newValue != nil)
        }
        .onChange(of: store.sessions) { _, _ in
            validateExternalSelection()
        }
        .sheet(isPresented: renameSheetPresented) {
            renameSessionSheet
                .presentationDetents([.height(270)])
                .presentationDragIndicator(.visible)
        }
        .alert(
            IOSLocalization.t("ios_library_delete_confirm_title"),
            isPresented: deleteAlertPresented,
            presenting: deletingSession
        ) { session in
            Button(IOSLocalization.t("ios_common_delete"), role: .destructive) {
                IOSHaptics.warning()
                withAnimation(IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion)) {
                    if selectedSessionName == session.name {
                        selectedSessionName = nil
                    }
                    store.deleteSession(session.name)
                }
            }
            Button(IOSLocalization.t("ios_common_cancel"), role: .cancel) {
                deletingSession = nil
            }
        } message: { session in
            Text(IOSLocalization.t("ios_library_delete_confirm_message", session.name, session.clipCount))
        }
    }

    // MARK: - Empty State

    private func emptyStateView(isDark: Bool, palette: ThemePalette) -> some View {
        ScrollView {
            VStack(spacing: 24) {
                headerBar(isDark: isDark, palette: palette)

                IOSGlassCard(cornerRadius: 24, padding: 24, isHighlighted: true) {
                    VStack(spacing: 18) {
                        ZStack {
                            Circle()
                                .fill(palette.accent.opacity(isDark ? 0.20 : 0.14))
                                .frame(width: 72, height: 72)
                            Image(systemName: "film.stack.fill")
                                .font(.system(size: 30, weight: .semibold))
                                .foregroundStyle(palette.accentLight)
                        }
                        .accessibilityHidden(true)

                        VStack(spacing: 8) {
                            Text(IOSLocalization.t("ios_library_empty_title"))
                                .font(.title3.weight(.bold))
                                .foregroundStyle(isDark ? .white : .primary)
                                .multilineTextAlignment(.center)

                            Text(IOSLocalization.t("ios_library_empty_subtitle"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Button {
                            IOSHaptics.light()
                            onSwitchToStudio()
                        } label: {
                            Label(
                                IOSLocalization.t("ios_library_empty_cta"),
                                systemImage: "basketball.fill"
                            )
                        }
                        .buttonStyle(.iosGlass(.primary, expandsHorizontally: true))
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 110)
        }
    }

    // MARK: - Populated Sessions List

    private func sessionsScrollView(isDark: Bool, palette: ThemePalette) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerBar(isDark: isDark, palette: palette)

                if let hero = heroSession {
                    heroSessionCard(hero, isDark: isDark, palette: palette)
                }

                if !remainingSessions.isEmpty {
                    LazyVStack(spacing: 14) {
                        ForEach(remainingSessions) { session in
                            compactSessionCard(session, isDark: isDark, palette: palette)
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 112)
        }
    }

    private func headerBar(isDark: Bool, palette: ThemePalette) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(IOSLocalization.t("ios_library_title"))
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(isDark ? .white : .primary)
            }

            Spacer(minLength: 8)

            if !store.clips.isEmpty {
                IOSGlassBadge(
                    IOSLocalization.t("ios_library_clips_count", store.clips.count),
                    systemImage: "sparkles",
                    tint: palette.accent
                )
            }
        }
        .padding(.top, 4)
    }

    // MARK: - Hero Session Card

    private func heroSessionCard(
        _ session: IOSSessionAggregate,
        isDark: Bool,
        palette: ThemePalette
    ) -> some View {
        IOSGlassCard(cornerRadius: 24, padding: 16, isHighlighted: true) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            if session.pendingCount > 0 {
                                IOSGlassBadge(
                                    IOSLocalization.t("ios_library_pending_count", session.pendingCount),
                                    systemImage: "clock.badge.exclamationmark",
                                    tint: palette.accent
                                )
                            } else {
                                IOSGlassBadge(
                                    IOSLocalization.t("ios_library_hero_badge"),
                                    systemImage: "flame.fill",
                                    tint: palette.accent
                                )
                            }

                            groupingBadge(for: session.groupingState, palette: palette)
                        }

                        Text(session.name)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(isDark ? .white : .primary)
                            .lineLimit(2)

                        Text(formattedSessionDate(session.sessionDate))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 4)

                    sessionActionMenu(for: session, isDark: isDark)
                }

                SessionCoverThumbnail(
                    clipURL: session.coverClipURL,
                    aspectRatio: 16.0 / 9.0,
                    cornerRadius: 16
                )
                .overlay(alignment: .bottomLeading) {
                    HStack(spacing: 8) {
                        metricPill(
                            text: IOSLocalization.t("ios_library_clips_count", session.clipCount),
                            systemImage: "film"
                        )
                        metricPill(
                            text: "\(IOSLocalization.t("ios_review_status_keep")) \(session.keepCount)",
                            systemImage: "checkmark.circle.fill"
                        )
                        metricPill(
                            text: formattedDuration(session.totalDuration),
                            systemImage: "timer"
                        )
                    }
                    .padding(10)
                }
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .onTapGesture {
                    openSession(session)
                }

                HStack(spacing: 12) {
                    if session.playerCount > 0 {
                        Label(
                            IOSLocalization.t("ios_library_players_count", session.playerCount),
                            systemImage: "person.2.fill"
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    }

                    Spacer(minLength: 8)

                    Button {
                        openSession(session)
                    } label: {
                        Label(
                            IOSLocalization.t("ios_library_open_review"),
                            systemImage: "play.fill"
                        )
                    }
                    .buttonStyle(.iosGlass(.primary, compact: true))
                }
            }
        }
    }

    // MARK: - Stacked Session Card

    private func compactSessionCard(
        _ session: IOSSessionAggregate,
        isDark: Bool,
        palette: ThemePalette
    ) -> some View {
        IOSGlassCard(cornerRadius: 20, padding: 14, isHighlighted: false) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    SessionCoverThumbnail(
                        clipURL: session.coverClipURL,
                        aspectRatio: 16.0 / 10.0,
                        cornerRadius: 12
                    )
                    .frame(width: 96, height: 60)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(session.name)
                            .font(.headline)
                            .foregroundStyle(isDark ? .white : .primary)
                            .lineLimit(1)

                        HStack(spacing: 8) {
                            Text(IOSLocalization.t("ios_library_clips_count", session.clipCount))
                            Text("·")
                            Text("\(IOSLocalization.t("ios_review_status_keep")) \(session.keepCount)")
                            Text("·")
                            Text(formattedDuration(session.totalDuration))
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)

                        HStack(spacing: 6) {
                            groupingBadge(for: session.groupingState, palette: palette)
                            if session.playerCount > 0 {
                                IOSGlassBadge(
                                    IOSLocalization.t("ios_library_players_count", session.playerCount),
                                    tint: .neonBlue
                                )
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    sessionActionMenu(for: session, isDark: isDark)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                openSession(session)
            }
        }
        .contextMenu {
            sessionMenuItems(for: session)
        }
    }

    // MARK: - Menus & Badges

    private func sessionActionMenu(for session: IOSSessionAggregate, isDark: Bool) -> some View {
        Menu {
            sessionMenuItems(for: session)
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(isDark ? .white.opacity(0.85) : .primary)
                .frame(width: 44, height: 44)
                .background(
                    Circle()
                        .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                )
                .contentShape(Circle())
        }
        .accessibilityLabel(Text(session.name))
    }

    @ViewBuilder
    private func sessionMenuItems(for session: IOSSessionAggregate) -> some View {
        Button {
            openSession(session)
        } label: {
            Label(IOSLocalization.t("ios_library_open_review"), systemImage: "play.circle")
        }

        Button {
            renameDraft = session.name
            renameError = nil
            renamingSessionName = session.name
        } label: {
            Label(IOSLocalization.t("ios_common_rename"), systemImage: "pencil")
        }

        Button(role: .destructive) {
            deletingSession = session
        } label: {
            Label(IOSLocalization.t("ios_common_delete"), systemImage: "trash")
        }
    }

    @ViewBuilder
    private func groupingBadge(for state: IOSSessionGroupingState, palette: ThemePalette) -> some View {
        switch state {
        case .notStarted:
            IOSGlassBadge(
                IOSLocalization.t("ios_grouping_title"),
                systemImage: "person.crop.circle.badge.questionmark",
                tint: .secondary
            )
        case .queued:
            IOSGlassBadge(
                IOSLocalization.t("ios_grouping_queued"),
                systemImage: "hourglass",
                tint: .neonBlue
            )
        case .running(let done, let total):
            IOSGlassBadge(
                IOSLocalization.t("ios_grouping_running", done, max(1, total)),
                systemImage: "person.2.wave.2",
                tint: .neonBlue
            )
        case .done(let players, let reviewPlayers, let failed):
            if failed != nil {
                IOSGlassBadge(
                    IOSLocalization.t("ios_common_error"),
                    systemImage: "exclamationmark.triangle.fill",
                    tint: .brandRed
                )
            } else if reviewPlayers > 0 {
                IOSGlassBadge(
                    IOSLocalization.t("ios_grouping_review_needed", reviewPlayers),
                    systemImage: "person.fill.questionmark",
                    tint: palette.accent
                )
            } else {
                IOSGlassBadge(
                    IOSLocalization.t("ios_grouping_done_summary", players),
                    systemImage: "person.2.fill",
                    tint: .neonGreen
                )
            }
        }
    }

    private func metricPill(text: String, systemImage: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.caption2.weight(.semibold))
                .accessibilityHidden(true)
            Text(text)
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
        )
    }

    // MARK: - Rename Sheet

    private var renameSheetPresented: Binding<Bool> {
        Binding(
            get: { renamingSessionName != nil },
            set: { if !$0 { renamingSessionName = nil; renameError = nil } }
        )
    }

    private var deleteAlertPresented: Binding<Bool> {
        Binding(
            get: { deletingSession != nil },
            set: { if !$0 { deletingSession = nil } }
        )
    }

    private var renameSessionSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                TextField(
                    IOSLocalization.t("ios_library_rename_placeholder"),
                    text: $renameDraft
                )
                .textFieldStyle(.roundedBorder)
                .submitLabel(.done)
                .onChange(of: renameDraft) { _, _ in
                    renameError = nil
                }
                .onSubmit {
                    commitRename()
                }

                if let renameError {
                    Text(renameError)
                        .font(.caption)
                        .foregroundStyle(Color.brandRed)
                }

                Spacer(minLength: 0)

                HStack(spacing: 12) {
                    Button(IOSLocalization.t("ios_common_cancel")) {
                        renamingSessionName = nil
                    }
                    .buttonStyle(.iosGlass(.secondary, expandsHorizontally: true))

                    Button(IOSLocalization.t("ios_common_save")) {
                        commitRename()
                    }
                    .buttonStyle(.iosGlass(.primary, expandsHorizontally: true))
                    .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
            .navigationTitle(IOSLocalization.t("ios_library_rename_title"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func commitRename() {
        guard let oldName = renamingSessionName else { return }
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if trimmed == oldName {
            renamingSessionName = nil
            return
        }

        if store.renameSession(from: oldName, to: trimmed) {
            IOSHaptics.success()
            if selectedSessionName == oldName {
                selectedSessionName = trimmed
            }
            renamingSessionName = nil
        } else {
            IOSHaptics.warning()
            renameError = IOSLocalization.t("ios_library_rename_duplicate")
        }
    }

    // MARK: - Navigation & Helpers

    private func openSession(_ session: IOSSessionAggregate) {
        IOSHaptics.light()
        withAnimation(IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion)) {
            selectedSessionName = session.name
        }
    }

    private func validateExternalSelection() {
        guard let current = selectedSessionName else { return }
        if !store.sessions.contains(where: { $0.name == current }) {
            selectedSessionName = nil
        }
    }

    private func updateImmersivePresentation(_ presented: Bool) {
        guard isImmersiveReviewPresented != presented else { return }
        withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
            isImmersiveReviewPresented = presented
        }
    }

    private func formattedDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }

    private func formattedSessionDate(_ date: Date) -> String {
        guard date > Date.distantPast else { return "" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

// MARK: - Session Cover Thumbnail

private struct SessionCoverThumbnail: View {
    let clipURL: URL?
    let aspectRatio: CGFloat
    let cornerRadius: CGFloat

    @State private var image: UIImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        ZStack {
            LinearGradient(
                colors: [Color.black.opacity(0.65), Color.black.opacity(0.35)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "basketball.fill")
                    .font(.title2)
                    .foregroundStyle(Color.white.opacity(0.45))
            }
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .task(id: clipURL) {
            await loadThumbnail()
        }
    }

    private func loadThumbnail() async {
        guard let clipURL else {
            image = nil
            return
        }
        let cacheKey = IOSAppPaths.relativePath(for: clipURL)
        if let cached = IOSThumbnailCache.image(forRelativePath: cacheKey) {
            image = cached
            return
        }

        let generated = await Task.detached(priority: .utility) { () -> UIImage? in
            guard FileManager.default.fileExists(atPath: clipURL.path) else { return nil }
            let asset = AVURLAsset(url: clipURL)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 720, height: 720)
            let time = CMTime(seconds: 0.4, preferredTimescale: 600)
            if let result = try? await generator.image(at: time) {
                return UIImage(cgImage: result.image)
            }
            if let fallback = try? await generator.image(at: .zero) {
                return UIImage(cgImage: fallback.image)
            }
            return nil
        }.value

        if let generated {
            IOSThumbnailCache.setImage(generated, forRelativePath: cacheKey)
        }
        if !Task.isCancelled {
            image = generated
        }
    }
}
#endif
