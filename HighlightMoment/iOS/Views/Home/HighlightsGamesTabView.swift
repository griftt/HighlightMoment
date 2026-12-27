#if os(iOS)
//
//  HighlightsGamesTabView.swift
//  HighlightMoment
//
//  一级页 Tab 2 · 高光（纯粹的比赛场次浏览与名称搜索）：
//  HIGHLIGHTS 字标 + 场次计数（严格无右上「+ 导入」按钮）、烟熏玻璃场次名称搜索栏（无状态筛选胶囊）、
//  16:9 电影感比赛卡片流与重命名/删除操作
//

import SwiftUI
import AVFoundation
import UIKit

struct HighlightsGamesTabView: View {
    let onOpenGame: (String) -> Void
    let onSwitchToHome: () -> Void

    @ObservedObject private var store = IOSLibraryStore.shared
    @ObservedObject private var localization = LocalizationManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var searchQuery: String = ""
    @State private var renamingSessionName: String?
    @State private var renameDraft: String = ""
    @State private var renameError: String?
    @State private var deletingSession: IOSSessionAggregate?

    private var allSessions: [IOSSessionAggregate] {
        #if DEBUG
        if IOSDemoScreen.active == .games {
            return IOSDemoPreviewData.demoSessions
        }
        #endif
        return store.sessions
    }

    private var filteredSessions: [IOSSessionAggregate] {
        IOSGameSearchFilter.filter(sessions: allSessions, query: searchQuery)
    }

    var body: some View {
        let _ = localization.currentLanguage

        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                topBar
                headerSection
                searchBar

                if allSessions.isEmpty {
                    emptyLibraryCard
                } else if filteredSessions.isEmpty {
                    emptySearchCard
                } else {
                    LazyVStack(spacing: 14) {
                        ForEach(filteredSessions) { session in
                            cinematicGameCard(session)
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 98)
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: renameSheetPresented) {
            renameSessionSheet
                .presentationDetents([.height(240)])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.dark)
        }
        .alert(
            IOSLocalization.t("ios_library_delete_confirm_title"),
            isPresented: deleteAlertPresented,
            presenting: deletingSession
        ) { session in
            Button(IOSLocalization.t("ios_common_delete"), role: .destructive) {
                IOSHaptics.warning()
                withAnimation(IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion)) {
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

    // MARK: - Top Bar (STRICTLY NO "+ Import" Button)

    private var topBar: some View {
        HStack {
            IOSBrandWordmark("HIGHLIGHTS")
            Spacer()
            Text(IOSLocalization.t("ios_home_games_count", allSessions.count))
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(IOSDesign.textSecondary)
        }
        .frame(minHeight: 36)
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(IOSLocalization.t("ios_v3_games_header_title"))
                .font(.system(size: 26, weight: .bold))
                .tracking(-0.4)
                .foregroundStyle(IOSDesign.textPrimary)

            Text(IOSLocalization.t("ios_v3_games_header_sub"))
                .font(.system(size: 13))
                .foregroundStyle(IOSDesign.textSecondary)
        }
    }

    // MARK: - Smoked-Glass Search Bar (Name Search Only, No Status Filter Pills)

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(IOSDesign.textTertiary)
                .accessibilityHidden(true)

            TextField(
                "",
                text: $searchQuery,
                prompt: Text(IOSLocalization.t("ios_v3_games_search_placeholder"))
                    .foregroundStyle(IOSDesign.textTertiary)
            )
            .font(.system(size: 13.5))
            .foregroundStyle(IOSDesign.textPrimary)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled(true)
            .submitLabel(.search)

            if !searchQuery.isEmpty {
                Button {
                    IOSHaptics.light()
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(IOSDesign.textSecondary)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(IOSLocalization.t("ios_common_close")))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
                .environment(\.colorScheme, .dark)
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.07))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    searchQuery.isEmpty ? IOSDesign.glassBorder : IOSDesign.glassBorderHighlight,
                    lineWidth: 1
                )
        )
    }

    // MARK: - Cinematic 16:9 Game Card

    private func cinematicGameCard(_ session: IOSSessionAggregate) -> some View {
        IOSSmokedGlassCard(cornerRadius: 20, padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    GameCardCoverThumbnail(clipURL: session.coverClipURL)

                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.35),
                            .init(color: IOSDesign.obsidianBg.opacity(0.86), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )

                    HStack(spacing: 6) {
                        Image(systemName: "basketball.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(IOSDesign.themeOrangeWarm)
                        Text(IOSLocalization.t("ios_home_kept_goals", session.keepCount))
                        Text("·")
                            .opacity(0.6)
                        Text(formatDuration(session.totalDuration))
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background {
                        Capsule(style: .continuous)
                            .fill(.ultraThinMaterial)
                            .environment(\.colorScheme, .dark)
                        Capsule(style: .continuous)
                            .fill(IOSDesign.obsidianBg.opacity(0.50))
                    }
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                    )
                    .padding(12)
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipped()
                .overlay(alignment: .topTrailing) {
                    Menu {
                        sessionMenuItems(for: session)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background {
                                Circle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                                Circle().fill(IOSDesign.obsidianBg.opacity(0.45))
                            }
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.8))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .padding(4)
                    .accessibilityLabel(Text(session.name))
                }

                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(session.name)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(IOSDesign.textPrimary)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            let dateText = formatDate(session.sessionDate)
                            if !dateText.isEmpty {
                                Text(dateText)
                            }
                            if session.playerCount > 0 {
                                if !dateText.isEmpty { Text("·") }
                                Text(IOSLocalization.t("ios_library_players_count", session.playerCount))
                                    .monospacedDigit()
                            }
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(IOSDesign.textSecondary)
                    }

                    Spacer(minLength: 6)

                    if !session.playerAvatarURLs.isEmpty {
                        GameAvatarStack(urls: Array(session.playerAvatarURLs.prefix(3)))
                    } else {
                        Text(IOSLocalization.t("ios_v3_games_groupable_tag"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(IOSDesign.themeOrangeWarm)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(IOSDesign.themeOrange.opacity(0.16), in: Capsule(style: .continuous))
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(IOSDesign.glassBorderHighlight, lineWidth: 0.75)
                            )
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                IOSHaptics.light()
                onOpenGame(session.name)
            }
        }
        .contextMenu {
            sessionMenuItems(for: session)
        }
    }

    // MARK: - Empty States

    private var emptySearchCard: some View {
        IOSSmokedGlassCard(cornerRadius: 18, padding: 24) {
            VStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.title2)
                    .foregroundStyle(IOSDesign.textTertiary)
                Text(IOSLocalization.t("ios_v3_games_search_empty", searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)))
                    .font(.subheadline)
                    .foregroundStyle(IOSDesign.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var emptyLibraryCard: some View {
        IOSSmokedGlassCard(cornerRadius: 20, padding: 24) {
            VStack(spacing: 14) {
                IOSHoopBrandMark(size: 48)
                Text(IOSLocalization.t("ios_library_empty_title"))
                    .font(.headline)
                    .foregroundStyle(IOSDesign.textPrimary)
                Text(IOSLocalization.t("ios_v3_games_empty_hint"))
                    .font(.subheadline)
                    .foregroundStyle(IOSDesign.textSecondary)
                    .multilineTextAlignment(.center)
                Button(IOSLocalization.t("ios_v3_tab_home")) {
                    IOSHaptics.light()
                    onSwitchToHome()
                }
                .buttonStyle(.iosAction(.secondary, compact: true))
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Menus & Rename Sheet

    @ViewBuilder
    private func sessionMenuItems(for session: IOSSessionAggregate) -> some View {
        Button {
            onOpenGame(session.name)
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
            Form {
                Section {
                    TextField(IOSLocalization.t("ios_library_rename_placeholder"), text: $renameDraft)
                        .submitLabel(.done)
                        .onChange(of: renameDraft) { _, _ in renameError = nil }
                        .onSubmit { commitRename() }
                } footer: {
                    if let renameError {
                        Text(renameError)
                            .foregroundStyle(Color(uiColor: .systemRed))
                    }
                }
            }
            .navigationTitle(IOSLocalization.t("ios_library_rename_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(IOSLocalization.t("ios_common_cancel")) { renamingSessionName = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(IOSLocalization.t("ios_common_save")) { commitRename() }
                        .fontWeight(.semibold)
                        .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func commitRename() {
        guard let oldName = renamingSessionName else { return }
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != oldName else {
            renamingSessionName = nil
            return
        }
        if store.renameSession(from: oldName, to: trimmed) {
            IOSHaptics.success()
            renamingSessionName = nil
        } else {
            IOSHaptics.warning()
            renameError = IOSLocalization.t("ios_library_rename_duplicate")
        }
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func formatDate(_ date: Date) -> String {
        guard date > Date.distantPast else { return "" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

// MARK: - Thumbnail & Avatar Helpers

private struct GameCardCoverThumbnail: View {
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
                    IOSHoopBrandMark(size: 48)
                        .opacity(0.5)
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
            generator.maximumSize = CGSize(width: 720, height: 420)
            let t = CMTime(seconds: 0.4, preferredTimescale: 600)
            if let res = try? await generator.image(at: t) { return UIImage(cgImage: res.image) }
            if let fb = try? await generator.image(at: .zero) { return UIImage(cgImage: fb.image) }
            return nil
        }.value
        if let generated { IOSThumbnailCache.setImage(generated, forRelativePath: key) }
        if !Task.isCancelled { image = generated }
    }
}

private struct GameAvatarStack: View {
    let urls: [URL]

    var body: some View {
        HStack(spacing: -7) {
            ForEach(Array(urls.enumerated()), id: \.offset) { _, url in
                GameMiniAvatar(url: url)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct GameMiniAvatar: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Circle()
                    .fill(Color.white.opacity(0.15))
                    .overlay(
                        Image(systemName: "person.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.75))
                    )
            }
        }
        .frame(width: 24, height: 24)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(IOSDesign.obsidianBg, lineWidth: 1.5))
        .task(id: url) {
            let rel = IOSAppPaths.relativePath(for: url)
            if let cached = IOSAvatarImageCache.image(forRelativePath: rel) {
                image = cached
                return
            }
            let loaded = await Task.detached(priority: .utility) { () -> UIImage? in
                guard FileManager.default.fileExists(atPath: url.path),
                      let data = try? Data(contentsOf: url) else { return nil }
                return UIImage(data: data)
            }.value
            if let loaded { IOSAvatarImageCache.setImage(loaded, forRelativePath: rel) }
            if !Task.isCancelled { image = loaded }
        }
    }
}
#endif
