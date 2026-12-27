#if os(iOS)
//
//  GameWorkspaceView.swift
//  HighlightMoment
//
//  非一级页 · Step 3 场次工作区（1:1 匹配 FRAME 中屏质感）：
//  全幅顶图渐隐融入 #080707 + 左上圆形玻璃返回键 `<` + 右上「切网格/切列表」与 `⋯` 菜单、
//  页内烟熏玻璃球员筛选条、默认精致 01~NN 烟熏玻璃列表（每行 1 键单条极速转发）+ 网格切换、
//  底部吸底纯白胶囊动态导出按钮与原比例说明
//

import SwiftUI
import AVFoundation
import UIKit

enum IOSWorkspacePlayerFilter: Equatable, Hashable {
    case all
    case player(String)
    case unassigned
}

enum IOSWorkspaceLayoutMode: Equatable {
    case list
    case grid
}

struct GameWorkspaceView: View {
    let sessionName: String

    @ObservedObject private var store = IOSLibraryStore.shared
    @ObservedObject private var groupingService = IOSPlayerGroupingService.shared
    @ObservedObject private var exportService = IOSPhotoLibraryExportService.shared
    @ObservedObject private var localization = LocalizationManager.shared

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var playerFilter: IOSWorkspacePlayerFilter = .all
    @State private var layoutMode: IOSWorkspaceLayoutMode = .list
    @State private var showExcludedClips: Bool = false
    @State private var highlightedClipId: UUID?

    @State private var activeReviewClipId: UUID?
    @State private var showReviewPlayer: Bool = false
    @State private var showManagePlayersSheet: Bool = false
    @State private var showExportCover: Bool = false

    @State private var sharingClipId: UUID?
    @State private var sharePayload: IOSSharePayload?
    @State private var shareErrorMessage: String?

    @State private var showRenameSheet: Bool = false
    @State private var renameDraft: String = ""
    @State private var renameError: String?
    @State private var showDeleteConfirm: Bool = false

    private var isDemoMode: Bool {
        #if DEBUG
        return (IOSDemoScreen.active == .workspace || IOSDemoScreen.active == .export)
            && sessionName == IOSDemoPreviewData.primarySessionName
        #else
        return false
        #endif
    }

    private var allSessionClips: [IOSClipItem] {
        #if DEBUG
        if isDemoMode { return IOSDemoPreviewData.demoClips }
        #endif
        return store.clips(inSession: sessionName, filter: .all, playerGroupId: nil)
    }

    private var players: [IOSPlayerGroup] {
        #if DEBUG
        if isDemoMode { return IOSDemoPreviewData.demoPlayers }
        #endif
        return store.players(inSession: sessionName)
    }

    private var sessionAggregate: IOSSessionAggregate? {
        #if DEBUG
        if isDemoMode { return IOSDemoPreviewData.demoSessions.first }
        #endif
        return store.sessions.first(where: { $0.name == sessionName })
    }

    private var groupingState: IOSSessionGroupingState {
        sessionAggregate?.groupingState ?? .notStarted(manualCount: players.filter(\.isManual).count)
    }

    private var excludedCount: Int {
        allSessionClips.filter { $0.selectionStatus == .excluded }.count
    }

    private var activeClips: [IOSClipItem] {
        allSessionClips.filter { clip in
            if !showExcludedClips && clip.selectionStatus == .excluded {
                return false
            }
            switch playerFilter {
            case .all:
                return true
            case .player(let gid):
                return clip.playerGroupId == gid
            case .unassigned:
                return clip.playerGroupId == nil
            }
        }
    }

    private var keptClipsForCurrentFilter: [IOSClipItem] {
        activeClips.filter { $0.selectionStatus == .keep }
    }

    private var hasUnassignedClips: Bool {
        allSessionClips.contains { $0.selectionStatus != .excluded && $0.playerGroupId == nil }
    }

    private var totalKeptDuration: TimeInterval {
        keptClipsForCurrentFilter.reduce(0) { $0 + $1.duration }
    }

    private var selectedPlayerGroup: IOSPlayerGroup? {
        guard case .player(let gid) = playerFilter else { return nil }
        return players.first(where: { $0.groupId == gid })
    }

    private var exportButtonTitle: String {
        let count = keptClipsForCurrentFilter.count
        if let player = selectedPlayerGroup {
            return IOSLocalization.t("ios_workspace_export_player", player.displayName, count)
        }
        if count > 0 {
            return IOSLocalization.t("ios_v3_workspace_export_all_pill", count)
        }
        return IOSLocalization.t("ios_workspace_export_generic")
    }

    private var exportSheetInitialScope: IOSExportScope {
        selectedPlayerGroup != nil ? .perPlayer : .fullGame
    }

    private var exportSheetInitialPlayerId: String? {
        selectedPlayerGroup?.groupId
    }

    private var bindingForGroupingSheetPlayerId: Binding<String?> {
        Binding(
            get: {
                if case .player(let gid) = playerFilter { return gid }
                return nil
            },
            set: { newValue in
                playerFilter = newValue.map { .player($0) } ?? .all
            }
        )
    }

    var body: some View {
        let _ = localization.currentLanguage

        ZStack(alignment: .bottom) {
            IOSObsidianAmbientCanvas(glowIntensity: 0.65)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    fullBleedHeroHeader

                    VStack(alignment: .leading, spacing: 14) {
                        playerGroupingSection

                        if let shareErrorMessage {
                            shareErrorBanner(shareErrorMessage)
                        }

                        if activeClips.isEmpty {
                            emptyFilterCard
                        } else if layoutMode == .list {
                            smokedGlassClipsList
                        } else {
                            smokedGlassClipsGrid
                        }

                        if excludedCount > 0 {
                            excludedToggleRow
                        }
                    }
                    .padding(.horizontal, 18)
                }
                .padding(.bottom, 126)
            }
            .ignoresSafeArea(edges: .top)

            bottomExportBar
        }
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(.dark)
        .onAppear {
            if highlightedClipId == nil {
                highlightedClipId = activeClips.count >= 3 ? activeClips[2].id : activeClips.first?.id
            }
        }
        .fullScreenCover(isPresented: $showReviewPlayer) {
            ClipReviewView(
                sessionName: sessionName,
                clipsOverride: isDemoMode ? activeClips : nil,
                initialClipId: activeReviewClipId ?? activeClips.first?.id,
                playersOverride: isDemoMode ? players : nil,
                filteredClipIds: activeClips.map(\.id)
            )
            .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showManagePlayersSheet) {
            ShooterGroupingView(
                sessionName: sessionName,
                currentClipId: activeClips.first?.id,
                selectedPlayerGroupId: bindingForGroupingSheetPlayerId
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .preferredColorScheme(.dark)
        }
        .fullScreenCover(isPresented: $showExportCover) {
            ExportHighlightSheet(
                sessionName: sessionName,
                selectedClip: nil,
                initialScope: exportSheetInitialScope,
                initialPlayerGroupId: exportSheetInitialPlayerId,
                demoClipsOverride: isDemoMode ? allSessionClips : nil,
                demoPlayersOverride: isDemoMode ? players : nil,
                onNavigateToHighlights: {
                    showExportCover = false
                    dismiss()
                }
            )
            .preferredColorScheme(.dark)
        }
        .sheet(item: $sharePayload) { payload in
            IOSShareSheet(items: payload.items)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showRenameSheet) {
            renameSessionSheet
                .presentationDetents([.height(240)])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.dark)
        }
        .alert(
            IOSLocalization.t("ios_library_delete_confirm_title"),
            isPresented: $showDeleteConfirm
        ) {
            Button(IOSLocalization.t("ios_common_delete"), role: .destructive) {
                IOSHaptics.warning()
                store.deleteSession(sessionName)
                dismiss()
            }
            Button(IOSLocalization.t("ios_common_cancel"), role: .cancel) {}
        } message: {
            Text(IOSLocalization.t("ios_library_delete_confirm_message", sessionName, allSessionClips.count))
        }
    }

    // MARK: - Full-Bleed Top Court Hero + Circular Glass Back & Controls

    private var fullBleedHeroHeader: some View {
        ZStack(alignment: .bottom) {
            WorkspaceHeroImage(clipURL: sessionAggregate?.coverClipURL ?? allSessionClips.first?.videoURL)
                .frame(maxWidth: .infinity)
                .frame(height: 232)
                .clipped()

            LinearGradient(
                stops: [
                    .init(color: IOSDesign.obsidianBg.opacity(0.45), location: 0.0),
                    .init(color: IOSDesign.obsidianBg.opacity(0.14), location: 0.44),
                    .init(color: IOSDesign.obsidianBg, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 0) {
                // 顶部导航：左上圆形玻璃返回键 < + 右上切网格/切列表与更多菜单
                HStack(spacing: 8) {
                    IOSGlassCircleButton(
                        systemImage: "chevron.left",
                        accessibilityLabel: IOSLocalization.t("ios_common_close")
                    ) {
                        dismiss()
                    }

                    Spacer()

                    Button {
                        IOSHaptics.light()
                        withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                            layoutMode = (layoutMode == .list) ? .grid : .list
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: layoutMode == .list ? "square.grid.2x2" : "list.bullet")
                                .font(.system(size: 12, weight: .semibold))
                            Text(IOSLocalization.t(layoutMode == .list ? "ios_v3_workspace_view_grid" : "ios_v3_workspace_view_list"))
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                        .background {
                            Capsule(style: .continuous).fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                            Capsule(style: .continuous).fill(Color.white.opacity(0.10))
                        }
                        .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Menu {
                        Button { showManagePlayersSheet = true } label: {
                            Label(IOSLocalization.t("ios_grouping_title"), systemImage: "person.2")
                        }
                        Button {
                            renameDraft = sessionName
                            renameError = nil
                            showRenameSheet = true
                        } label: {
                            Label(IOSLocalization.t("ios_common_rename"), systemImage: "pencil")
                        }
                        Button(role: .destructive) { showDeleteConfirm = true } label: {
                            Label(IOSLocalization.t("ios_common_delete"), systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background {
                                Circle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                                Circle().fill(Color.white.opacity(0.10))
                            }
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(Text(sessionName))
                }
                .padding(.horizontal, 14)
                .padding(.top, 52)

                Spacer()

                VStack(alignment: .leading, spacing: 4) {
                    Text(sessionName)
                        .font(.system(size: 25, weight: .bold))
                        .tracking(-0.4)
                        .foregroundStyle(IOSDesign.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(IOSLocalization.t("ios_home_kept_goals", keptClipsForCurrentFilter.count))
                            .foregroundStyle(IOSDesign.themeOrangeWarm)
                            .fontWeight(.semibold)
                        if !players.isEmpty {
                            Text("·")
                            Text(IOSLocalization.t("ios_library_players_count", players.count))
                        }
                        Text("·")
                        Text(formatDuration(totalKeptDuration))
                    }
                    .font(.system(size: 12.5))
                    .monospacedDigit()
                    .foregroundStyle(IOSDesign.textSecondary)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 6)
            }
        }
        .frame(height: 232)
    }

    // MARK: - In-Page Smoked-Glass Player Filter Strip

    @ViewBuilder
    private var playerGroupingSection: some View {
        switch groupingState {
        case .queued:
            IOSSmokedGlassCard(cornerRadius: 14, padding: 12) {
                HStack(spacing: 10) {
                    ProgressView().tint(IOSDesign.themeOrange)
                    Text(IOSLocalization.t("ios_grouping_queued"))
                        .font(.subheadline)
                        .foregroundStyle(IOSDesign.textPrimary)
                    Spacer()
                    Button(IOSLocalization.t("ios_common_cancel"), role: .cancel) {
                        groupingService.cancel()
                    }
                    .font(.subheadline)
                }
            }

        case .running(let done, let total):
            let safeTotal = max(1, total)
            IOSSmokedGlassCard(cornerRadius: 14, padding: 14, highlighted: true) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(
                            done == 0
                                ? IOSLocalization.t("ios_grouping_loading_model")
                                : IOSLocalization.t("ios_grouping_running", done, total)
                        )
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(IOSDesign.textPrimary)

                        Spacer()

                        Button(IOSLocalization.t("ios_common_cancel"), role: .destructive) {
                            IOSHaptics.light()
                            groupingService.cancel()
                        }
                        .font(.subheadline.weight(.medium))
                    }

                    ProgressView(value: Double(done), total: Double(safeTotal))
                        .tint(IOSDesign.themeOrange)
                }
            }

        default:
            if players.isEmpty {
                IOSSmokedGlassCard(cornerRadius: 16, padding: 13, highlighted: true) {
                    HStack(spacing: 12) {
                        Image(systemName: "person.2.wave.2")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(IOSDesign.themeOrangeWarm)
                            .frame(width: 36, height: 36)
                            .background(IOSDesign.themeOrange.opacity(0.18), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(IOSLocalization.t("ios_workspace_group_banner_title"))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(IOSDesign.textPrimary)
                            Text(IOSLocalization.t("ios_workspace_group_banner_desc"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(IOSDesign.textSecondary)
                                .lineLimit(2)
                        }

                        Spacer(minLength: 4)

                        Button {
                            startOnDeviceGrouping()
                        } label: {
                            Text(IOSLocalization.t("ios_workspace_group_start"))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Color(red: 11 / 255, green: 10 / 255, blue: 10 / 255))
                                .padding(.horizontal, 13)
                                .frame(minHeight: 32)
                                .background(Color.white, in: Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(allSessionClips.isEmpty || groupingService.isRunning)
                    }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        playerPill(isSelected: playerFilter == .all) {
                            selectPlayerFilter(.all)
                        } label: {
                            Text("\(IOSLocalization.t("ios_workspace_all_clips")) · \(allSessionClips.filter { $0.selectionStatus != .excluded }.count)")
                                .monospacedDigit()
                        }

                        ForEach(players) { player in
                            let selected = playerFilter == .player(player.groupId)
                            playerPill(isSelected: selected) {
                                selectPlayerFilter(selected ? .all : .player(player.groupId))
                            } label: {
                                HStack(spacing: 6) {
                                    WorkspacePlayerAvatar(player: player, size: 18)
                                    Text("\(player.displayName) · \(player.clipCount)")
                                        .monospacedDigit()
                                        .lineLimit(1)
                                }
                            }
                        }

                        if hasUnassignedClips {
                            let selected = playerFilter == .unassigned
                            playerPill(isSelected: selected) {
                                selectPlayerFilter(selected ? .all : .unassigned)
                            } label: {
                                Text(IOSLocalization.t("ios_workspace_unassigned"))
                            }
                        }

                        Button {
                            IOSHaptics.light()
                            showManagePlayersSheet = true
                        } label: {
                            Text(IOSLocalization.t("ios_workspace_manage_players"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(IOSDesign.themeOrangeWarm)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .background(IOSDesign.glassFill, in: Capsule(style: .continuous))
                                .overlay(Capsule(style: .continuous).strokeBorder(IOSDesign.glassBorderHighlight, lineWidth: 0.9))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func playerPill<LabelContent: View>(
        isSelected: Bool,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> LabelContent
    ) -> some View {
        Button {
            IOSHaptics.light()
            action()
        } label: {
            label()
                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? .white : IOSDesign.textSecondary)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(
                    isSelected ? IOSDesign.themeOrange.opacity(0.24) : IOSDesign.glassFill,
                    in: Capsule(style: .continuous)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            isSelected ? IOSDesign.themeOrangeWarm.opacity(0.60) : IOSDesign.glassBorder,
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Default Refined 01~NN Smoked-Glass List (Matches FRAME Reference)

    private var smokedGlassClipsList: some View {
        IOSSmokedGlassCard(cornerRadius: 18, padding: 6) {
            LazyVStack(spacing: 3) {
                ForEach(Array(activeClips.enumerated()), id: \.element.id) { index, clip in
                    WorkspaceClipListRow(
                        index: index + 1,
                        clip: clip,
                        isSelected: highlightedClipId == clip.id,
                        isPreparingShare: sharingClipId == clip.id,
                        onTap: {
                            IOSHaptics.light()
                            highlightedClipId = clip.id
                            activeReviewClipId = clip.id
                            showReviewPlayer = true
                        },
                        onQuickShare: {
                            triggerInstantShare(for: clip)
                        },
                        onToggleKeep: {
                            toggleKeepStatus(for: clip)
                        }
                    )
                }
            }
        }
    }

    // MARK: - Alternate 2-Column Smoked-Glass Grid

    private var smokedGlassClipsGrid: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: 10),
                GridItem(.flexible(), spacing: 10)
            ],
            spacing: 10
        ) {
            ForEach(activeClips) { clip in
                WorkspaceClipGridCard(
                    clip: clip,
                    isPreparingShare: sharingClipId == clip.id,
                    onTap: {
                        IOSHaptics.light()
                        highlightedClipId = clip.id
                        activeReviewClipId = clip.id
                        showReviewPlayer = true
                    },
                    onQuickShare: {
                        triggerInstantShare(for: clip)
                    },
                    onToggleKeep: {
                        toggleKeepStatus(for: clip)
                    }
                )
            }
        }
    }

    // MARK: - Empty / Excluded / Error Helpers

    private var emptyFilterCard: some View {
        IOSSmokedGlassCard(cornerRadius: 18, padding: 24) {
            VStack(spacing: 12) {
                Image(systemName: "film")
                    .font(.title2)
                    .foregroundStyle(IOSDesign.textTertiary)
                Text(IOSLocalization.t("ios_review_empty_filter"))
                    .font(.subheadline)
                    .foregroundStyle(IOSDesign.textSecondary)
                if playerFilter != .all || !showExcludedClips {
                    Button(IOSLocalization.t("ios_review_clear_filter")) {
                        IOSHaptics.light()
                        withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                            playerFilter = .all
                            showExcludedClips = true
                        }
                    }
                    .buttonStyle(.iosAction(.secondary, compact: true))
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var excludedToggleRow: some View {
        Button {
            IOSHaptics.light()
            withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                showExcludedClips.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: showExcludedClips ? "eye.slash" : "eye")
                    .font(.caption.weight(.semibold))
                Text(IOSLocalization.t("ios_workspace_filter_excluded_toggle", excludedCount))
                    .font(.footnote.weight(.medium))
                    .monospacedDigit()
            }
            .foregroundStyle(IOSDesign.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 38)
        }
        .buttonStyle(.plain)
    }

    private func shareErrorBanner(_ message: String) -> some View {
        IOSSmokedGlassCard(cornerRadius: 12, padding: 10) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(IOSDesign.themeOrangeWarm)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(IOSDesign.textPrimary)
                Spacer()
                Button { shareErrorMessage = nil } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(IOSDesign.textSecondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Sticky Bottom Pure White Pill Export CTA

    private var bottomExportBar: some View {
        VStack(spacing: 7) {
            Button {
                IOSHaptics.medium()
                showExportCover = true
            } label: {
                Text(exportButtonTitle)
            }
            .buttonStyle(.iosAction(.primary, expandsHorizontally: true))
            .disabled(keptClipsForCurrentFilter.isEmpty)

            Text(IOSLocalization.t("ios_v3_workspace_export_hint"))
                .font(.system(size: 11))
                .foregroundStyle(IOSDesign.textTertiary)
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 14)
        .background(
            LinearGradient(
                stops: [
                    .init(color: IOSDesign.obsidianBg.opacity(0), location: 0.0),
                    .init(color: IOSDesign.obsidianBg.opacity(0.90), location: 0.34),
                    .init(color: IOSDesign.obsidianBg, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }

    // MARK: - Rename Sheet & Actions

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
                        Text(renameError).foregroundStyle(Color(uiColor: .systemRed))
                    }
                }
            }
            .navigationTitle(IOSLocalization.t("ios_library_rename_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(IOSLocalization.t("ios_common_cancel")) { showRenameSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(IOSLocalization.t("ios_common_save")) { commitRename() }
                        .fontWeight(.semibold)
                        .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func selectPlayerFilter(_ next: IOSWorkspacePlayerFilter) {
        withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
            playerFilter = next
        }
    }

    private func startOnDeviceGrouping() {
        guard !groupingService.isRunning else { return }
        IOSHaptics.medium()
        Task {
            await groupingService.groupSession(sessionName, replaceManual: false, store: store)
        }
    }

    private func triggerInstantShare(for clip: IOSClipItem) {
        guard sharingClipId == nil else { return }
        IOSHaptics.light()
        shareErrorMessage = nil

        let resolution = IOSSingleClipShareResolver.resolve(clip: clip)
        if let directURL = resolution.shareURL {
            sharePayload = IOSSharePayload(items: [directURL])
            return
        }

        sharingClipId = clip.id
        Task {
            defer { sharingClipId = nil }
            do {
                let url = try await exportService.prepareSingleClipForInstantShare(clip)
                sharePayload = IOSSharePayload(items: [url])
            } catch {
                IOSHaptics.warning()
                shareErrorMessage = error.localizedDescription
            }
        }
    }

    private func toggleKeepStatus(for clip: IOSClipItem) {
        let next: ClipSelectionStatus = clip.selectionStatus == .excluded ? .keep : .excluded
        if next == .keep { IOSHaptics.success() } else { IOSHaptics.medium() }
        withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
            store.setSelectionStatus(next, for: clip.id, inSession: sessionName)
        }
    }

    private func commitRename() {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != sessionName else {
            showRenameSheet = false
            return
        }
        if store.renameSession(from: sessionName, to: trimmed) {
            IOSHaptics.success()
            showRenameSheet = false
            dismiss()
        } else {
            IOSHaptics.warning()
            renameError = IOSLocalization.t("ios_library_rename_duplicate")
        }
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - 01~NN Smoked-Glass Clip List Row (with 1-Tap Circular Glass Quick Share)

private struct WorkspaceClipListRow: View {
    let index: Int
    let clip: IOSClipItem
    let isSelected: Bool
    let isPreparingShare: Bool
    let onTap: () -> Void
    let onQuickShare: () -> Void
    let onToggleKeep: () -> Void

    @State private var thumbnail: UIImage?

    private var isExcluded: Bool { clip.selectionStatus == .excluded }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        HStack(spacing: 10) {
            Text(String(format: "%02d", index))
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(isSelected ? IOSDesign.themeOrangeWarm : IOSDesign.textTertiary)
                .frame(width: 20, alignment: .leading)

            Color(red: 18.0 / 255.0, green: 14.0 / 255.0, blue: 12.0 / 255.0)
                .overlay {
                    if let thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                    } else {
                        IOSHoopBrandMark(size: 20).opacity(0.55)
                    }
                }
                .frame(width: 48, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75)
                )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(IOSLocalization.t("ios_review_clip_number", clip.clipNumber))
                        .font(.system(size: 13.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(IOSDesign.textPrimary)

                    if let playerName = clip.displayPlayerName {
                        Text(playerName)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(IOSDesign.themeOrangeSoftText)
                            .lineLimit(1)
                    }
                }

                Text(formatTimestamp(clip.goalTimestamp))
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(IOSDesign.textSecondary)
            }

            Spacer(minLength: 4)

            Text(formatClipLength(clip.duration))
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(IOSDesign.textTertiary)

            // 1-Tap 单条极速转发圆形玻璃按钮
            Button {
                onQuickShare()
            } label: {
                Group {
                    if isPreparingShare {
                        ProgressView().tint(.white).controlSize(.small)
                    } else {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 30, height: 30)
                .background(Color.white.opacity(0.10), in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
                .frame(minWidth: 38, minHeight: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isPreparingShare)
            .accessibilityLabel(Text(IOSLocalization.t("ios_workspace_quick_share")))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(isSelected ? IOSDesign.glassHighlightFill : Color.clear, in: shape)
        .overlay(shape.strokeBorder(isSelected ? IOSDesign.glassBorderHighlight : Color.clear, lineWidth: 1))
        .opacity(isExcluded ? 0.48 : 1.0)
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
        .contextMenu {
            Button { onQuickShare() } label: {
                Label(IOSLocalization.t("ios_workspace_quick_share"), systemImage: "square.and.arrow.up")
            }
            Button { onToggleKeep() } label: {
                Label(
                    IOSLocalization.t(isExcluded ? "ios_review_toggle_keep" : "ios_review_toggle_discard"),
                    systemImage: isExcluded ? "checkmark.circle" : "xmark.circle"
                )
            }
        }
        .task(id: clip.relativeVideoPath) {
            await loadThumbnail()
        }
    }

    private func loadThumbnail() async {
        if let cached = IOSThumbnailCache.image(forRelativePath: clip.relativeVideoPath) {
            thumbnail = cached
            return
        }
        let url = clip.videoURL
        let loaded = await Task.detached(priority: .utility) { () -> UIImage? in
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 320, height: 200)
            let t = CMTime(seconds: 0.35, preferredTimescale: 600)
            if let res = try? await generator.image(at: t) { return UIImage(cgImage: res.image) }
            if let fb = try? await generator.image(at: .zero) { return UIImage(cgImage: fb.image) }
            return nil
        }.value
        if let loaded { IOSThumbnailCache.setImage(loaded, forRelativePath: clip.relativeVideoPath) }
        if !Task.isCancelled { thumbnail = loaded }
    }

    private func formatTimestamp(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func formatClipLength(_ seconds: TimeInterval) -> String {
        let total = max(1, Int(seconds.rounded()))
        return String(format: "0:%02d", total)
    }
}

// MARK: - Alternate 2-Column Smoked-Glass Grid Card

private struct WorkspaceClipGridCard: View {
    let clip: IOSClipItem
    let isPreparingShare: Bool
    let onTap: () -> Void
    let onQuickShare: () -> Void
    let onToggleKeep: () -> Void

    @State private var thumbnail: UIImage?
    private var isExcluded: Bool { clip.selectionStatus == .excluded }

    var body: some View {
        IOSSmokedGlassCard(cornerRadius: 15, padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Color(red: 18.0 / 255.0, green: 14.0 / 255.0, blue: 12.0 / 255.0)
                    .overlay {
                        if let thumbnail {
                            Image(uiImage: thumbnail).resizable().scaledToFill()
                        } else {
                            IOSHoopBrandMark(size: 30).opacity(0.5)
                        }
                    }
                    .aspectRatio(16.0 / 10.0, contentMode: .fit)
                    .clipped()
                .overlay(alignment: .topLeading) {
                    Text("#\(clip.clipNumber)")
                        .font(.system(size: 10.5, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(IOSDesign.obsidianBg.opacity(0.68), in: Capsule(style: .continuous))
                        .padding(6)
                }
                .overlay(alignment: .bottomTrailing) {
                    Text("\(max(1, Int(clip.duration.rounded())))s")
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(IOSDesign.obsidianBg.opacity(0.72), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .padding(6)
                }
                .contentShape(Rectangle())
                .onTapGesture { onTap() }

                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(formatTimestamp(clip.goalTimestamp))
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(IOSDesign.textPrimary)
                        Text(clip.displayPlayerName ?? IOSLocalization.t("ios_review_clip_number", clip.clipNumber))
                            .font(.system(size: 10.5))
                            .foregroundStyle(IOSDesign.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    Button { onQuickShare() } label: {
                        Group {
                            if isPreparingShare {
                                ProgressView().tint(.white).controlSize(.small)
                            } else {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(IOSDesign.themeOrangeWarm)
                            }
                        }
                        .frame(width: 32, height: 32)
                        .background(Color.white.opacity(0.08), in: Circle())
                        .overlay(Circle().strokeBorder(IOSDesign.glassBorder, lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                    .disabled(isPreparingShare)
                    .accessibilityLabel(Text(IOSLocalization.t("ios_workspace_quick_share")))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
            }
        }
        .opacity(isExcluded ? 0.5 : 1.0)
        .contextMenu {
            Button { onQuickShare() } label: {
                Label(IOSLocalization.t("ios_workspace_quick_share"), systemImage: "square.and.arrow.up")
            }
            Button { onToggleKeep() } label: {
                Label(
                    IOSLocalization.t(isExcluded ? "ios_review_toggle_keep" : "ios_review_toggle_discard"),
                    systemImage: isExcluded ? "checkmark.circle" : "xmark.circle"
                )
            }
        }
        .task(id: clip.relativeVideoPath) {
            if let cached = IOSThumbnailCache.image(forRelativePath: clip.relativeVideoPath) {
                thumbnail = cached
            }
        }
    }

    private func formatTimestamp(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

private struct WorkspaceHeroImage: View {
    let clipURL: URL?
    @State private var image: UIImage?

    var body: some View {
        Color(red: 20.0 / 255.0, green: 14.0 / 255.0, blue: 10.0 / 255.0)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    IOSHoopBrandMark(size: 54).opacity(0.45)
                }
            }
            .clipped()
            .task(id: clipURL) {
            guard let clipURL else { return }
            let key = IOSAppPaths.relativePath(for: clipURL)
            if let cached = IOSThumbnailCache.image(forRelativePath: key) {
                image = cached
                return
            }
            let generated = await Task.detached(priority: .utility) { () -> UIImage? in
                guard FileManager.default.fileExists(atPath: clipURL.path) else { return nil }
                let asset = AVURLAsset(url: clipURL)
                let gen = AVAssetImageGenerator(asset: asset)
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 720, height: 420)
                if let r = try? await gen.image(at: CMTime(seconds: 0.4, preferredTimescale: 600)) { return UIImage(cgImage: r.image) }
                if let f = try? await gen.image(at: .zero) { return UIImage(cgImage: f.image) }
                return nil
            }.value
            if let generated { IOSThumbnailCache.setImage(generated, forRelativePath: key) }
            if !Task.isCancelled { image = generated }
        }
    }
}

private struct WorkspacePlayerAvatar: View {
    let player: IOSPlayerGroup
    let size: CGFloat
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                BilliardBallBadge(number: player.slot, isSelected: false, diameter: size)
            }
        }
        .task(id: player.avatarRelativePath) {
            guard let rel = player.avatarRelativePath, !rel.isEmpty else {
                image = nil
                return
            }
            if let cached = IOSAvatarImageCache.image(forRelativePath: rel) {
                image = cached
                return
            }
            let url = IOSAppPaths.resolve(relativePath: rel)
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
