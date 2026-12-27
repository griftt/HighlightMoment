//
//  ReviewPlayerSidebar.swift
//  HighlightMoment
//
//  审核台右侧球员栏：点选筛选、右键分配/合并/重命名/头像/删除，新增球员入口。
//

#if os(macOS)
import SwiftUI
import AppKit

struct ReviewPlayerSidebar: View {
    @ObservedObject private var theme = ThemeManager.shared
    let stats: [ResultsViewModel.PlayerStat]
    let selectedGroupId: String?
    let canAdd: Bool
    let onSelect: (String?) -> Void
    let onAssign: (String) -> Void
    let onMerge: (ResultsViewModel.PlayerStat, ResultsViewModel.PlayerStat) -> Void
    let onAdd: () -> Void
    let onShowTips: () -> Void
    let onRename: (ResultsViewModel.PlayerStat) -> Void
    let onChangeAvatar: (ResultsViewModel.PlayerStat) -> Void
    let onDelete: (ResultsViewModel.PlayerStat) -> Void

    @State private var hoveredGroupId: String?
    @State private var hoveredRowGroupId: String?
    @State private var showMergePopover = false

    var body: some View {
        VStack(spacing: 6) {
            header

            if let selectedStat = stats.first(where: { $0.groupId == selectedGroupId }), stats.count >= 2 {
                selectedPlayerActionBar(for: selectedStat)
            }

            if stats.isEmpty {
                emptyHint
            }

            ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
                playerRow(stat, displayNumber: stat.slot ?? index)
            }
        }
        .onChange(of: selectedGroupId) { _, _ in
            showMergePopover = false
        }
    }

    private var header: some View {
        HStack {
            Text("library_players_hint".localized)
            Spacer()
            Text("library_players_count_sidebar".localized(stats.count))
                .font(.caption2)
        }
    }

    private func selectedPlayerActionBar(for stat: ResultsViewModel.PlayerStat) -> some View {
        HStack(spacing: 6) {
            Text(stat.displayName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.88))
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                hoveredGroupId = nil
                showMergePopover.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.merge")
                        .font(.system(size: 10, weight: .semibold))
                    Text("library_merge_player_into".localized)
                        .font(.system(size: 11, weight: .medium))
                    InlineKeyCap(text: "M", tone: .accent)
                }
                .foregroundStyle(Color.brandOrange)
                .padding(.horizontal, 7)
                .frame(height: 22)
                .background(Color.brandOrange.opacity(0.12))
                .cornerRadius(5)
            }
            .buttonStyle(.desktopHover)
            .help("library_tips_merge".localized + " (M)")
            .popover(isPresented: $showMergePopover, arrowEdge: .leading) {
                mergeTargetPopover(source: stat)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.05))
        .cornerRadius(7)
    }

    private func mergeTargetPopover(source: ResultsViewModel.PlayerStat) -> some View {
        let targets = stats.filter { $0.groupId != source.groupId }
        return VStack(alignment: .leading, spacing: 6) {
            Text("library_merge_source_into".localized(source.displayName))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 4) {
                    ForEach(Array(targets.enumerated()), id: \.element.id) { index, target in
                        Button {
                            showMergePopover = false
                            onMerge(source, target)
                        } label: {
                            HStack(spacing: 8) {
                                BilliardBallBadge(
                                    number: target.slot ?? index,
                                    isSelected: false,
                                    diameter: 18
                                )
                                PlayerAvatarView(path: target.avatarPath, fallback: target.displayName, side: 24)
                                Text(target.displayName)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Text("\(target.count)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.05))
                            .cornerRadius(6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.desktopHover)
                    }
                }
            }
            .frame(maxHeight: 280)
        }
        .padding(10)
        .frame(width: 220)
    }

    private var emptyHint: some View {
        Text("library_no_players_hint".localized)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
    }

    private var addPlayerButton: some View {
        Button(action: onAdd) {
            HStack(spacing: 6) {
                Label("library_add_player".localized, systemImage: "plus.circle")
                Spacer()
                InlineKeyCap(text: "N")
            }
            .contentShape(Rectangle())
        }
        .disabled(!canAdd)
    }

    private var tipsButton: some View {
        Button(action: onShowTips) {
            HStack(spacing: 5) {
                Image(systemName: "keyboard")
                Text("library_tips_title".localized)
                Spacer()
                InlineKeyCap(text: "0–9", tone: .accent)
                InlineKeyCap(text: "?")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.desktopHover)
        .help("library_tips_title".localized)
    }

    @ViewBuilder
    private func playerRow(_ stat: ResultsViewModel.PlayerStat, displayNumber: Int) -> some View {
        let isSelected = stat.groupId == selectedGroupId
        let isRowHovered = hoveredRowGroupId == stat.groupId
        HStack(spacing: 8) {
            slotLabel(number: displayNumber, isSelected: isSelected)
            avatar(stat: stat, isSelected: isSelected)
            nameLabel(stat: stat, isSelected: isSelected)
            if stat.needsReviewCount > 0 {
                reviewBadge
            }
            Spacer()
            countLabel(stat: stat, isSelected: isSelected)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(rowBackground(isSelected: isSelected, isHovered: isRowHovered))
        .overlay(rowBorder(isSelected: isSelected, isHovered: isRowHovered))
        .overlay(alignment: .leading) { selectionBar(isSelected: isSelected) }
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.12), value: isRowHovered)
        .onHover { hovering in
            if hovering {
                if hoveredRowGroupId != stat.groupId {
                    if hoveredRowGroupId == nil { NSCursor.pointingHand.push() }
                    hoveredRowGroupId = stat.groupId
                }
            } else if hoveredRowGroupId == stat.groupId {
                hoveredRowGroupId = nil
                NSCursor.pop()
            }
        }
        .onDisappear {
            if hoveredRowGroupId == stat.groupId {
                hoveredRowGroupId = nil
                NSCursor.pop()
            }
        }
        .onTapGesture { onSelect(isSelected ? nil : stat.groupId) }
        .help(stat.slot.map { "library_player_row_help".localized($0, stat.displayName) } ?? "")
        .nativeContextMenu { playerContextMenuEntries(for: stat) }
    }

    private func slotLabel(number: Int, isSelected: Bool) -> some View {
        BilliardBallBadge(number: number, isSelected: isSelected, diameter: 21)
    }

    private func avatar(stat: ResultsViewModel.PlayerStat, isSelected: Bool) -> some View {
        PlayerAvatarView(path: stat.avatarPath, fallback: stat.displayName)
            .overlay(
                Circle().stroke(
                    isSelected ? Color.brandOrange : Color.white.opacity(0.10),
                    lineWidth: 2
                )
            )
            .onHover { hovering in
                guard !showMergePopover else {
                    hoveredGroupId = nil
                    return
                }
                if hovering {
                    hoveredGroupId = stat.groupId
                } else if hoveredGroupId == stat.groupId {
                    hoveredGroupId = nil
                }
            }
            .popover(
                isPresented: avatarPreviewBinding(for: stat.groupId, hasAvatar: stat.avatarPath != nil),
                arrowEdge: .leading
            ) {
                PlayerAvatarPreview(stat: stat)
            }
    }

    private func avatarPreviewBinding(for groupId: String, hasAvatar: Bool) -> Binding<Bool> {
        Binding(
            get: { !showMergePopover && hasAvatar && hoveredGroupId == groupId },
            set: { presented in
                if !presented, hoveredGroupId == groupId {
                    hoveredGroupId = nil
                }
            }
        )
    }

    private func nameLabel(stat: ResultsViewModel.PlayerStat, isSelected: Bool) -> some View {
        Text(stat.displayName)
            .font(.system(size: 12.5))
            .fontWeight(isSelected ? .semibold : .regular)
            .foregroundStyle(isSelected ? .white : .primary)
            .lineLimit(1)
    }

    private var reviewBadge: some View {
        Text("library_clip_pending".localized)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Color.brandOrange.opacity(0.18))
            .foregroundStyle(Color.brandOrange)
            .clipShape(Capsule())
    }

    private func countLabel(stat: ResultsViewModel.PlayerStat, isSelected: Bool) -> some View {
        Text("\(stat.count)")
            .foregroundStyle(isSelected ? Color.brandOrange : .secondary)
            .fontWeight(isSelected ? .semibold : .regular)
    }

    private func rowBackground(isSelected: Bool, isHovered: Bool) -> some View {
        RoundedRectangle(cornerRadius: 7)
            .fill(
                isSelected
                    ? Color.brandOrange.opacity(isHovered ? 0.22 : 0.16)
                    : (isHovered ? Color.white.opacity(0.06) : Color.clear)
            )
    }

    private func rowBorder(isSelected: Bool, isHovered: Bool) -> some View {
        RoundedRectangle(cornerRadius: 7)
            .stroke(
                isSelected
                    ? Color.brandOrange.opacity(0.65)
                    : (isHovered ? Color.white.opacity(0.12) : Color.clear),
                lineWidth: 1
            )
    }

    @ViewBuilder
    private func selectionBar(isSelected: Bool) -> some View {
        if isSelected {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color.brandOrange)
                .frame(width: 3, height: 20)
                .padding(.leading, 1)
        }
    }

    private func playerContextMenuEntries(for stat: ResultsViewModel.PlayerStat) -> [ClipContextMenuEntry] {
        let accentNS = NSColor(Color.brandOrange)
        let mergeTargets: [ClipContextMenuEntry] = stats.enumerated().compactMap { index, target in
            guard target.groupId != stat.groupId else { return nil }
            let num = target.slot ?? index
            return .item(
                target.displayName,
                subtitle: "library_player_goal_count".localized(target.count),
                icon: .billiardBall(num)
            ) {
                onMerge(stat, target)
            }
        }
        return [
            .header(stat.displayName),
            .item(
                "library_assign_to_player".localized,
                icon: .symbol("checkmark.circle.fill", color: accentNS)
            ) {
                onAssign(stat.groupId)
            },
            .submenu(
                "library_merge_player_into".localized,
                icon: .symbol("arrow.triangle.merge", color: accentNS),
                enabled: stats.count >= 2,
                children: mergeTargets
            ),
            .separator,
            .item("library_rename".localized, icon: .symbol("pencil")) {
                onRename(stat)
            },
            .item("library_change_avatar".localized, icon: .symbol("person.crop.circle"), enabled: stat.isManual) {
                onChangeAvatar(stat)
            },
            .separator,
            .item("library_player_delete_empty".localized, icon: .symbol("trash"), destructive: true) {
                onDelete(stat)
            }
        ]
    }
}

private struct PlayerAvatarView: View {
    let path: String?
    let fallback: String
    var side: CGFloat = 44

    var body: some View {
        Group {
            if let path, let image = AvatarImageCache.image(atPath: path) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    // 头肩在裁剪图顶部，优先对齐顶部，避免居中裁到腰腹
                    .frame(width: side, height: side, alignment: .top)
                    .clipped()
            } else {
                ZStack {
                    Circle().fill(Color.white.opacity(0.08))
                    Text(String(fallback.prefix(1)))
                        .font(.system(size: side * 0.36, weight: .semibold))
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(Circle())
    }
}

private struct PlayerAvatarPreview: View {
    let stat: ResultsViewModel.PlayerStat

    var body: some View {
        VStack(spacing: 12) {
            if let path = stat.avatarPath, let image = AvatarImageCache.image(atPath: path) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 150, height: 240)
                    .background(Color.black.opacity(0.4))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            VStack(spacing: 3) {
                Text(stat.displayName)
                    .font(.system(size: 13, weight: .semibold))
                Text("library_card_goals".localized(stat.count) + " · " + "library_pending_count".localized(stat.needsReviewCount))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
        }
        .padding(14)
    }
}
#endif
