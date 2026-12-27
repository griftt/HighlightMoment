#if os(iOS)
//
//  ShooterGroupingView.swift
//  HighlightMoment
//
//  iOS V1 端侧进球人识别与球员管理弹窗：原生 insetGrouped List（识别状态、球员筛选与分配、2步合并、重命名、删除与新增）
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

    private var accentColor: Color {
        IOSDesign.accent(for: theme.currentTheme, colorScheme: colorScheme)
    }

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

        NavigationStack {
            List {
                groupingControlSection
                playersSection
                addPlayerSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle(IOSLocalization.t("ios_grouping_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(IOSLocalization.t("ios_common_done")) {
                        dismiss()
                    }
                    .fontWeight(.semibold)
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
                .presentationDetents([.height(230)])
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

    // MARK: - Grouping Control Section

    private var groupingControlSection: some View {
        Section {
            switch groupingState {
            case .notStarted:
                VStack(alignment: .leading, spacing: 12) {
                    Text(IOSLocalization.t("ios_grouping_not_started"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Button {
                        startGrouping(replaceManual: false)
                    } label: {
                        Label(
                            IOSLocalization.t("ios_grouping_cta"),
                            systemImage: "sparkles"
                        )
                    }
                    .buttonStyle(.iosAction(.primary, compact: true, expandsHorizontally: true))
                }
                .padding(.vertical, 4)

            case .queued:
                HStack(spacing: 12) {
                    ProgressView()
                    Text(IOSLocalization.t("ios_grouping_queued"))
                        .font(.subheadline)
                    Spacer()
                    Button(IOSLocalization.t("ios_common_cancel"), role: .cancel) {
                        groupingService.cancel()
                    }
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
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()

                        Spacer()

                        Button(IOSLocalization.t("ios_common_cancel"), role: .destructive) {
                            IOSHaptics.light()
                            groupingService.cancel()
                        }
                        .font(.subheadline.weight(.medium))
                    }

                    ProgressView(value: Double(done), total: Double(safeTotal))
                        .tint(accentColor)
                }
                .padding(.vertical, 4)

            case .done(let playerCount, let reviewPlayers, let failedMessage):
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        if let failedMessage {
                            IOSStatusPill(
                                IOSLocalization.t("ios_grouping_failed", failedMessage),
                                systemImage: "exclamationmark.triangle.fill",
                                tint: Color(uiColor: .systemRed)
                            )
                        } else {
                            IOSStatusPill(
                                IOSLocalization.t("ios_grouping_done_summary", playerCount),
                                systemImage: "checkmark.circle.fill",
                                tint: Color(uiColor: .systemGreen)
                            )
                            if reviewPlayers > 0 {
                                IOSStatusPill(
                                    IOSLocalization.t("ios_grouping_review_needed", reviewPlayers),
                                    systemImage: "questionmark.circle.fill",
                                    tint: accentColor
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
                    .buttonStyle(.iosAction(.secondary, compact: true, expandsHorizontally: true))
                    .disabled(groupingService.isRunning)
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: - Players Section

    private var playersSection: some View {
        Section {
            Button {
                IOSHaptics.light()
                withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                    selectedPlayerGroupId = nil
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "person.3")
                        .font(.body)
                        .foregroundStyle(selectedPlayerGroupId == nil ? accentColor : .secondary)
                        .frame(width: 34, height: 34)
                        .background(IOSDesign.subtleFill, in: Circle())

                    Text(IOSLocalization.t("ios_grouping_all_players"))
                        .font(.body)
                        .foregroundStyle(.primary)

                    Spacer()

                    if selectedPlayerGroupId == nil {
                        Image(systemName: "checkmark")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accentColor)
                    }
                }
            }

            ForEach(players) { player in
                playerRow(player)
            }
        } header: {
            HStack {
                Text(IOSLocalization.t("ios_grouping_title"))
                if let currentClip {
                    Spacer()
                    Text(currentClip.displayClipLabel)
                        .monospacedDigit()
                }
            }
        }
    }

    private func playerRow(_ player: IOSPlayerGroup) -> some View {
        let isSelected = selectedPlayerGroupId == player.groupId
        let hasOtherPlayers = players.count > 1

        return HStack(spacing: 10) {
            Button {
                IOSHaptics.light()
                withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                    selectedPlayerGroupId = isSelected ? nil : player.groupId
                }
            } label: {
                HStack(spacing: 12) {
                    ZStack(alignment: .bottomTrailing) {
                        PlayerAvatarBubble(player: player, isSelected: isSelected)

                        if player.needsReviewCount > 0 {
                            Circle()
                                .fill(accentColor)
                                .frame(width: 9, height: 9)
                                .overlay(Circle().strokeBorder(IOSDesign.surface, lineWidth: 1.5))
                                .offset(x: 2, y: 2)
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.displayName)
                            .font(.body.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            Text(IOSLocalization.t("ios_library_clips_count", player.clipCount))
                                .monospacedDigit()
                            if player.needsReviewCount > 0 {
                                Text("·")
                                Text(IOSLocalization.t("ios_player_needs_review"))
                                    .foregroundStyle(accentColor)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 4)

                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accentColor)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                playerActionMenuItems(player, hasOtherPlayers: hasOtherPlayers)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(player.displayName))
        }
        .contextMenu {
            playerActionMenuItems(player, hasOtherPlayers: hasOtherPlayers)
        }
    }

    private var addPlayerSection: some View {
        Section {
            Button {
                IOSHaptics.light()
                showAddPlayerSheet = true
            } label: {
                Label(
                    IOSLocalization.t("ios_player_add_title"),
                    systemImage: "person.badge.plus"
                )
            }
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
            Form {
                Section {
                    TextField(
                        IOSLocalization.t("ios_player_name_placeholder"),
                        text: $renameDraft
                    )
                    .submitLabel(.done)
                    .onSubmit {
                        commitRename(group)
                    }
                }
            }
            .navigationTitle(IOSLocalization.t("ios_player_rename"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(IOSLocalization.t("ios_common_cancel")) {
                        renamingGroup = nil
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(IOSLocalization.t("ios_common_save")) {
                        commitRename(group)
                    }
                    .fontWeight(.semibold)
                    .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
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

    var body: some View {
        let _ = localization.currentLanguage

        NavigationStack {
            List {
                Section(sourceGroup.displayName) {
                    ForEach(candidates) { candidate in
                        Button {
                            onSelectTarget(candidate)
                        } label: {
                            HStack(spacing: 12) {
                                PlayerAvatarBubble(player: candidate, isSelected: false)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(candidate.displayName)
                                        .font(.body)
                                        .foregroundStyle(.primary)
                                    Text(IOSLocalization.t("ios_library_clips_count", candidate.clipCount))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }

                                Spacer()

                                Image(systemName: "arrow.triangle.merge")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(IOSLocalization.t("ios_player_merge_into"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(IOSLocalization.t("ios_common_cancel")) {
                        dismiss()
                    }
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
                    .frame(width: 34, height: 34)
                    .clipShape(Circle())

                if let slot = player.slot {
                    BilliardBallBadge(number: slot, isSelected: isSelected, diameter: 15)
                        .offset(x: 4, y: 3)
                }
            } else {
                BilliardBallBadge(number: player.slot, isSelected: isSelected, diameter: 32)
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
