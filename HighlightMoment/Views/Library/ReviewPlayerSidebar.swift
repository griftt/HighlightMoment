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

    var body: some View {
        VStack(spacing: 6) {
            header

            if stats.isEmpty {
                emptyHint
            }

            ForEach(stats) { stat in
                playerRow(stat)
            }

            addPlayerButton
            tipsButton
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

    private var emptyHint: some View {
        Text("library_no_players_hint".localized)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
    }

    private var addPlayerButton: some View {
        Button(action: onAdd) {
            Label("library_add_player".localized, systemImage: "plus.circle")
        }
        .disabled(!canAdd)
    }

    private var tipsButton: some View {
        Button(action: onShowTips) {
            HStack(spacing: 5) {
                Image(systemName: "keyboard")
                Text("library_tips_title".localized)
                Spacer()
                Text("1–9")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.orange)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("library_tips_title".localized)
    }

    @ViewBuilder
    private func playerRow(_ stat: ResultsViewModel.PlayerStat) -> some View {
        let isSelected = stat.groupId == selectedGroupId
        HStack(spacing: 8) {
            slotLabel(stat: stat, isSelected: isSelected)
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
        .background(rowBackground(isSelected: isSelected))
        .overlay(rowBorder(isSelected: isSelected))
        .overlay(alignment: .leading) { selectionBar(isSelected: isSelected) }
        .contentShape(Rectangle())
        .onTapGesture { onSelect(isSelected ? nil : stat.groupId) }
        .help(stat.slot.map { "library_player_row_help".localized($0, stat.displayName) } ?? "")
        .contextMenu { contextMenu(for: stat) }
    }

    private func slotLabel(stat: ResultsViewModel.PlayerStat, isSelected: Bool) -> some View {
        Text(stat.slot.map { String($0) } ?? "·")
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(isSelected ? Color.brandOrange : .secondary)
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
            get: { hasAvatar && hoveredGroupId == groupId },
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
            .background(Color.orange.opacity(0.18))
            .foregroundStyle(.orange)
            .clipShape(Capsule())
    }

    private func countLabel(stat: ResultsViewModel.PlayerStat, isSelected: Bool) -> some View {
        Text("\(stat.count)")
            .foregroundStyle(isSelected ? Color.brandOrange : .secondary)
            .fontWeight(isSelected ? .semibold : .regular)
    }

    private func rowBackground(isSelected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 7)
            .fill(isSelected ? Color.brandOrange.opacity(0.16) : Color.clear)
    }

    private func rowBorder(isSelected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 7)
            .stroke(isSelected ? Color.brandOrange.opacity(0.65) : Color.clear, lineWidth: 1)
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

    @ViewBuilder
    private func contextMenu(for stat: ResultsViewModel.PlayerStat) -> some View {
        Button("library_assign_to_player".localized) { onAssign(stat.groupId) }
        Menu("library_merge_player_into".localized) {
            ForEach(stats.filter { $0.groupId != stat.groupId }) { target in
                Button(mergeTargetLabel(target)) { onMerge(stat, target) }
            }
        }
        .disabled(stats.count < 2)
        Button("library_rename".localized) { onRename(stat) }
        Button("library_change_avatar".localized) { onChangeAvatar(stat) }
            .disabled(!stat.isManual)
        Divider()
        Button("library_player_delete_empty".localized) { onDelete(stat) }
    }

    private func mergeTargetLabel(_ target: ResultsViewModel.PlayerStat) -> String {
        guard let slot = target.slot else { return target.displayName }
        return "\(slot)  \(target.displayName)"
    }
}

private struct PlayerAvatarView: View {
    let path: String?
    let fallback: String
    var side: CGFloat = 44

    var body: some View {
        Group {
            if let path, let image = NSImage(contentsOfFile: path) {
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
            if let path = stat.avatarPath, let image = NSImage(contentsOfFile: path) {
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
