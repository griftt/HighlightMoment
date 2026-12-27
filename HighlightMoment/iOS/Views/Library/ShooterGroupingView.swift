#if os(iOS)
//
//  ShooterGroupingView.swift
//  HighlightMoment
//
//  iOS V1 端侧进球人识别与球员管理弹窗（进度、芯片筛选、分配当前片段、2步合并、重命名、删除与新增球员）
//

import SwiftUI
import UIKit

struct ShooterGroupingView: View {
    let sessionName: String
    let currentClipId: UUID?
    @Binding var selectedPlayerGroupId: String?

    @ObservedObject private var store = IOSLibraryStore.shared
    @ObservedObject private var groupingService = IOSPlayerGroupingService.shared
    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var localization = LocalizationManager.shared

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showAddPlayerSheet: Bool = false
    @State private var mergingSourceGroup: IOSPlayerGroup?
    @State private var renamingGroup: IOSPlayerGroup?
    @State private var renameDraft: String = ""
    @State private var deletingGroup: IOSPlayerGroup?

    private var players: [IOSPlayerGroup] {
        store.players(inSession: sessionName)
    }

    private var sessionAggregate: IOSSessionAggregate? {
        store.sessions.first(where: { $0.name == sessionName })
    }

    private var groupingState: IOSSessionGroupingState {
        sessionAggregate?.groupingState ?? .notStarted(manualCount: players.filter(\.isManual).count)
    }

    private var isGroupingCurrentSession: Bool {
        if groupingService.isRunning && groupingService.activeSession == sessionName {
            return true
        }
        switch groupingState {
        case .queued, .running:
            return true
        default:
            return false
        }
    }

    private var currentClip: IOSClipItem? {
        guard let currentClipId else { return nil }
        return store.clips.first(where: { $0.id == currentClipId && $0.sessionName == sessionName })
    }

    var body: some View {
        let _ = localization.currentLanguage
        let isDark = colorScheme == .dark
        let palette = theme.palette

        NavigationStack {
            ZStack {
                IOSGlassBackground()

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        groupingControlCard(isDark: isDark, palette: palette)
                        playersGridCard(isDark: isDark, palette: palette)

                        Button {
                            IOSHaptics.light()
                            showAddPlayerSheet = true
                        } label: {
                            Label(
                                IOSLocalization.t("ios_player_add_title"),
                                systemImage: "person.badge.plus"
                            )
                        }
                        .buttonStyle(.iosGlass(.secondary, expandsHorizontally: true))
                    }
                    .padding(18)
                }
            }
            .navigationTitle(IOSLocalization.t("ios_grouping_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(IOSLocalization.t("ios_common_done")) {
                        dismiss()
                    }
                    .frame(minWidth: 44, minHeight: 44)
                }
            }
        }
        .sheet(isPresented: $showAddPlayerSheet) {
            IOSAddPlayerSheet(
                sessionName: sessionName,
                currentClipId: currentClipId
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $mergingSourceGroup) { source in
            MergePlayerPickerSheet(
                sourceGroup: source,
                candidates: players.filter { $0.groupId != source.groupId }
            ) { target in
                IOSHaptics.success()
                withAnimation(IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion)) {
                    store.mergePlayers(
                        sourceGroupId: source.groupId,
                        targetGroupId: target.groupId,
                        inSession: sessionName
                    )
                    if selectedPlayerGroupId == source.groupId {
                        selectedPlayerGroupId = target.groupId
                    }
                }
                mergingSourceGroup = nil
            }
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $renamingGroup) { group in
            renamePlayerSheet(for: group)
                .presentationDetents([.height(250)])
                .presentationDragIndicator(.visible)
        }
        .alert(
            IOSLocalization.t("library_player_delete_empty"),
            isPresented: deleteAlertPresented,
            presenting: deletingGroup
        ) { group in
            Button(IOSLocalization.t("ios_common_delete"), role: .destructive) {
                IOSHaptics.warning()
                withAnimation(IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion)) {
                    if selectedPlayerGroupId == group.groupId {
                        selectedPlayerGroupId = nil
                    }
                    store.deletePlayerGroup(groupId: group.groupId, inSession: sessionName)
                }
                deletingGroup = nil
            }
            Button(IOSLocalization.t("ios_common_cancel"), role: .cancel) {
                deletingGroup = nil
            }
        } message: { group in
            Text(group.displayName)
        }
    }

    // MARK: - Grouping Control Card

    private func groupingControlCard(isDark: Bool, palette: ThemePalette) -> some View {
        IOSGlassCard(cornerRadius: 20, padding: 16, isHighlighted: true) {
            VStack(alignment: .leading, spacing: 14) {
                switch groupingState {
                case .notStarted:
                    HStack(spacing: 12) {
                        Image(systemName: "person.2.wave.2.fill")
                            .font(.title3)
                            .foregroundStyle(palette.accentLight)
                        Text(IOSLocalization.t("ios_grouping_not_started"))
                            .font(.subheadline)
                            .foregroundStyle(isDark ? .white.opacity(0.90) : .primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button {
                        startGrouping(replaceManual: false)
                    } label: {
                        Label(
                            IOSLocalization.t("ios_grouping_cta"),
                            systemImage: "sparkles"
                        )
                    }
                    .buttonStyle(.iosGlass(.primary, expandsHorizontally: true))

                case .queued:
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(IOSLocalization.t("ios_grouping_queued"))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(isDark ? .white : .primary)
                        Spacer()
                        Button(IOSLocalization.t("ios_common_cancel")) {
                            groupingService.cancel()
                        }
                        .buttonStyle(.iosGlass(.ghost, compact: true))
                    }

                case .running(let done, let total):
                    let safeTotal = max(1, total)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(
                                done == 0
                                    ? IOSLocalization.t("ios_grouping_loading_model")
                                    : IOSLocalization.t("ios_grouping_running", done, total)
                            )
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(isDark ? .white : .primary)

                            Spacer()

                            Button(IOSLocalization.t("ios_common_cancel")) {
                                IOSHaptics.light()
                                groupingService.cancel()
                            }
                            .buttonStyle(.iosGlass(.destructive, compact: true))
                        }

                        ProgressView(value: Double(done), total: Double(safeTotal))
                            .tint(palette.accent)
                    }

                case .done(let playerCount, let reviewPlayers, let failedMessage):
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            if let failedMessage {
                                IOSGlassBadge(
                                    IOSLocalization.t("ios_grouping_failed", failedMessage),
                                    systemImage: "exclamationmark.triangle.fill",
                                    tint: .brandRed
                                )
                            } else {
                                IOSGlassBadge(
                                    IOSLocalization.t("ios_grouping_done_summary", playerCount),
                                    systemImage: "checkmark.circle.fill",
                                    tint: .neonGreen
                                )
                                if reviewPlayers > 0 {
                                    IOSGlassBadge(
                                        IOSLocalization.t("ios_grouping_review_needed", reviewPlayers),
                                        systemImage: "questionmark.circle.fill",
                                        tint: palette.accent
                                    )
                                }
                            }
                        }

                        Button {
                            startGrouping(replaceManual: false)
                        } label: {
                            Label(
                                IOSLocalization.t("ios_grouping_rerun"),
                                systemImage: "arrow.clockwise"
                            )
                        }
                        .buttonStyle(.iosGlass(.secondary, expandsHorizontally: true))
                        .disabled(groupingService.isRunning)
                    }
                }
            }
        }
    }

    // MARK: - Player Chip Grid

    private func playersGridCard(isDark: Bool, palette: ThemePalette) -> some View {
        IOSGlassCard(cornerRadius: 20, padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(IOSLocalization.t("ios_grouping_title"))
                        .font(.headline)
                        .foregroundStyle(isDark ? .white : .primary)

                    Spacer()

                    if let currentClip {
                        Text(currentClip.displayClipLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 148), spacing: 10)],
                    spacing: 10
                ) {
                    allPlayersChip(isDark: isDark, palette: palette)

                    ForEach(players) { player in
                        playerChip(player, isDark: isDark, palette: palette)
                    }
                }
            }
        }
    }

    private func allPlayersChip(isDark: Bool, palette: ThemePalette) -> some View {
        let isSelected = selectedPlayerGroupId == nil
        return Button {
            IOSHaptics.light()
            withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                selectedPlayerGroupId = nil
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "person.3.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isSelected ? palette.accentLight : .secondary)

                Text(IOSLocalization.t("ios_grouping_all_players"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isDark ? .white : .primary)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 52)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        isSelected
                            ? palette.accent.opacity(isDark ? 0.28 : 0.16)
                            : (isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.04))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isSelected ? palette.accentLight.opacity(0.55) : Color.white.opacity(0.14),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func playerChip(
        _ player: IOSPlayerGroup,
        isDark: Bool,
        palette: ThemePalette
    ) -> some View {
        let isSelected = selectedPlayerGroupId == player.groupId
        let hasOtherPlayers = players.count > 1

        return HStack(spacing: 6) {
            Button {
                IOSHaptics.light()
                withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                    selectedPlayerGroupId = isSelected ? nil : player.groupId
                }
            } label: {
                HStack(spacing: 8) {
                    ZStack(alignment: .bottomTrailing) {
                        PlayerAvatarBubble(player: player, isSelected: isSelected)

                        if player.needsReviewCount > 0 {
                            Circle()
                                .fill(palette.accent)
                                .frame(width: 9, height: 9)
                                .overlay(Circle().strokeBorder(Color.black.opacity(0.6), lineWidth: 1))
                                .offset(x: 2, y: 2)
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isDark ? .white : .primary)
                            .lineLimit(1)

                        Text(IOSLocalization.t("ios_library_clips_count", player.clipCount))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }

                    Spacer(minLength: 0)
                }
                .frame(minHeight: 52)
                .padding(.leading, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                playerActionMenuItems(player, hasOtherPlayers: hasOtherPlayers)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 52)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(player.displayName))
        }
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    isSelected
                        ? palette.accent.opacity(isDark ? 0.28 : 0.16)
                        : (isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.04))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isSelected ? palette.accentLight.opacity(0.55) : Color.white.opacity(0.14),
                    lineWidth: 1
                )
        )
        .contextMenu {
            playerActionMenuItems(player, hasOtherPlayers: hasOtherPlayers)
        }
    }

    @ViewBuilder
    private func playerActionMenuItems(
        _ player: IOSPlayerGroup,
        hasOtherPlayers: Bool
    ) -> some View {
        if let currentClipId {
            Button {
                IOSHaptics.success()
                store.assignPlayer(
                    groupId: player.groupId,
                    name: player.displayName,
                    source: .manual,
                    toClipId: currentClipId
                )
            } label: {
                Label(IOSLocalization.t("ios_player_assign_current"), systemImage: "checkmark.circle")
            }
        }

        if hasOtherPlayers {
            Button {
                mergingSourceGroup = player
            } label: {
                Label(IOSLocalization.t("ios_player_merge_into"), systemImage: "arrow.triangle.merge")
            }
        }

        Button {
            renameDraft = player.displayName
            renamingGroup = player
        } label: {
            Label(IOSLocalization.t("ios_player_rename"), systemImage: "pencil")
        }

        Button(role: .destructive) {
            deletingGroup = player
        } label: {
            Label(IOSLocalization.t("library_player_delete_empty"), systemImage: "trash")
        }
    }

    // MARK: - Rename Player Sheet

    private func renamePlayerSheet(for group: IOSPlayerGroup) -> some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                TextField(
                    IOSLocalization.t("ios_player_name_placeholder"),
                    text: $renameDraft
                )
                .textFieldStyle(.roundedBorder)
                .submitLabel(.done)
                .onSubmit {
                    commitRename(group)
                }

                Spacer(minLength: 0)

                HStack(spacing: 12) {
                    Button(IOSLocalization.t("ios_common_cancel")) {
                        renamingGroup = nil
                    }
                    .buttonStyle(.iosGlass(.secondary, expandsHorizontally: true))

                    Button(IOSLocalization.t("ios_common_save")) {
                        commitRename(group)
                    }
                    .buttonStyle(.iosGlass(.primary, expandsHorizontally: true))
                    .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
            .navigationTitle(IOSLocalization.t("ios_player_rename"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func commitRename(_ group: IOSPlayerGroup) {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        IOSHaptics.success()
        store.renamePlayer(groupId: group.groupId, newName: trimmed, inSession: sessionName)
        renamingGroup = nil
    }

    private var deleteAlertPresented: Binding<Bool> {
        Binding(
            get: { deletingGroup != nil },
            set: { if !$0 { deletingGroup = nil } }
        )
    }

    private func startGrouping(replaceManual: Bool) {
        guard !isGroupingCurrentSession else { return }
        IOSHaptics.medium()
        Task {
            await groupingService.groupSession(
                sessionName,
                replaceManual: replaceManual,
                store: store
            )
        }
    }
}

// MARK: - Merge Target Picker (2-Step Merge)

private struct MergePlayerPickerSheet: View {
    let sourceGroup: IOSPlayerGroup
    let candidates: [IOSPlayerGroup]
    let onSelectTarget: (IOSPlayerGroup) -> Void

    @ObservedObject private var localization = LocalizationManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let _ = localization.currentLanguage
        let isDark = colorScheme == .dark

        NavigationStack {
            ZStack {
                IOSGlassBackground()

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(sourceGroup.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(candidates) { candidate in
                            Button {
                                onSelectTarget(candidate)
                            } label: {
                                IOSGlassCard(cornerRadius: 16, padding: 12) {
                                    HStack(spacing: 12) {
                                        PlayerAvatarBubble(player: candidate, isSelected: false)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(candidate.displayName)
                                                .font(.headline)
                                                .foregroundStyle(isDark ? .white : .primary)
                                            Text(IOSLocalization.t("ios_library_clips_count", candidate.clipCount))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .monospacedDigit()
                                        }

                                        Spacer()

                                        Image(systemName: "arrow.triangle.merge")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                    .frame(minHeight: 44)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(18)
                }
            }
            .navigationTitle(IOSLocalization.t("ios_player_merge_into"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(IOSLocalization.t("ios_common_cancel")) {
                        dismiss()
                    }
                    .frame(minWidth: 44, minHeight: 44)
                }
            }
        }
    }
}

// MARK: - Player Avatar / Billiard Ball Bubble

private struct PlayerAvatarBubble: View {
    let player: IOSPlayerGroup
    let isSelected: Bool

    @State private var avatarImage: UIImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let avatarImage {
                Image(uiImage: avatarImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 30, height: 30)
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(
                                isSelected ? Color.white : Color.white.opacity(0.28),
                                lineWidth: isSelected ? 1.5 : 1
                            )
                    )

                if let slot = player.slot {
                    BilliardBallBadge(number: slot, isSelected: isSelected, diameter: 15)
                        .offset(x: 4, y: 3)
                }
            } else {
                BilliardBallBadge(number: player.slot, isSelected: isSelected, diameter: 28)
            }
        }
        .task(id: player.avatarRelativePath) {
            await loadAvatar()
        }
    }

    private func loadAvatar() async {
        guard let rel = player.avatarRelativePath, !rel.isEmpty else {
            avatarImage = nil
            return
        }
        if let cached = IOSAvatarImageCache.image(forRelativePath: rel) {
            avatarImage = cached
            return
        }
        let url = IOSAppPaths.resolve(relativePath: rel)
        let loaded = await Task.detached(priority: .utility) { () -> UIImage? in
            guard FileManager.default.fileExists(atPath: url.path),
                  let data = try? Data(contentsOf: url) else {
                return nil
            }
            return UIImage(data: data)
        }.value
        if let loaded {
            IOSAvatarImageCache.setImage(loaded, forRelativePath: rel)
        }
        if !Task.isCancelled {
            avatarImage = loaded
        }
    }
}
#endif
