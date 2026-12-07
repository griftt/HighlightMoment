//
//  ModernResultsView.swift
//  HighlightMoment
//
//  升级版：按场次分组 + 内嵌播放器快速筛片 + 一键合并导出集锦（支持横屏原画 / 9:16 竖屏裁剪）

import SwiftUI
import AVKit
#if os(macOS)
import AppKit
import AVFoundation
#endif

struct ModernResultsView: View {
    @EnvironmentObject var localization: LocalizationManager
    @ObservedObject private var viewModel = ResultsViewModel.shared

    @State private var activeClip: HighlightClip? = nil
    @State private var canRetrimActiveClip: Bool = false
    @State private var selectedClipIDs: Set<UUID> = []
    @State private var player: AVPlayer = AVPlayer()
    @State private var showMergeSheet: Bool = false
    @State private var showBatchDeleteConfirm: Bool = false
    @State private var retrimLeadSeconds: Double = 4.0
    @State private var retrimTrailSeconds: Double = 2.0
    @State private var isRetrimming: Bool = false
    @State private var showRetrimDoneToast: Bool = false
    @State private var retrimErrorText: String? = nil
    private enum BrowseMode {
        case theater
        case peopleWall
    }

    private enum InspectorTab {
        case groups
        case retrim
    }

    private var browseMode: BrowseMode {
        get { viewModel.isPeopleWallActive ? .peopleWall : .theater }
        nonmutating set { viewModel.isPeopleWallActive = (newValue == .peopleWall) }
    }
    @State private var showPlayerAssignPanel: Bool = false
    @State private var inspectorTab: InspectorTab = .groups
    @State private var showRegroupConfirm: Bool = false
    @State private var editingPlayerGroupId: String? = nil
    @State private var isMergePeopleMode: Bool = false
    @State private var selectedMergeGroupIds: Set<String> = []
    @State private var draggedOverGroupId: String? = nil
    @State private var renamingPlayerGroupId: String? = nil
    @State private var renamePlayerDraft: String = ""
    @State private var deletingPlayerGroup: ResultsViewModel.PlayerStat? = nil

    private var filteredClips: [HighlightClip] { viewModel.filteredClips }

    private var selectedClipsForMerge: [HighlightClip] {
        guard !selectedClipIDs.isEmpty else { return [] }
        return filteredClips.filter { selectedClipIDs.contains($0.id) }
    }

    /// 批量删除作用于「所有已勾选切片」，不受当前场次筛选限制
    private var selectedClipsForDeletion: [HighlightClip] {
        guard !selectedClipIDs.isEmpty else { return [] }
        return viewModel.clips.filter { selectedClipIDs.contains($0.id) }
    }
    
    var body: some View {
        ZStack {
            if viewModel.clips.isEmpty {
                emptyView
            } else {
                VStack(spacing: 0) {
                    toolbarSection
                    
                    Divider().background(Color.white.opacity(0.08))

                    if browseMode == .peopleWall {
                        peopleAlbumWallView
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        // 剧场预览工作区：上方左右分栏（左看片、右校准与微调），下方自适应 3 行可滚动网格
                        GeometryReader { geo in
                            let bottomGridHeight = min(390, max(132, (geo.size.height - 48) * 0.44))
                            VStack(spacing: 0) {
                                theaterPlayerPane(totalWidth: geo.size.width)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .clipped()

                                Divider().background(Color.white.opacity(0.08))

                                clipFilmstripPane(gridHeight: bottomGridHeight)
                                    .clipped()
                            }
                            .frame(width: geo.size.width, height: geo.size.height)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            
            if showMergeSheet {
                Color.black.opacity(0.55)
                    .ignoresSafeArea()
                
                MergeClipsSheet(
                    clips: selectedClipsForMerge.isEmpty ? filteredClips : selectedClipsForMerge,
                    sessionLabel: viewModel.selectedSession,
                    onClose: { showMergeSheet = false }
                )
                .transition(.scale(scale: 0.96).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showMergeSheet)
        .alert(
            localization.t("results_delete_selected_title", selectedClipIDs.count),
            isPresented: $showBatchDeleteConfirm
        ) {
            Button(localization.t("cancel"), role: .cancel) {}
            Button(localization.t("results_delete_selected_confirm"), role: .destructive) {
                deleteSelectedClips()
            }
        } message: {
            Text(localization.t("results_delete_selected_message", selectedClipIDs.count))
        }
        .alert("重命名球员", isPresented: Binding(
            get: { renamingPlayerGroupId != nil },
            set: { if !$0 { renamingPlayerGroupId = nil } }
        )) {
            TextField("输入球员名称（如：我 / 23号）", text: $renamePlayerDraft)
            Button("取消", role: .cancel) { renamingPlayerGroupId = nil }
            Button("确定") {
                if let gid = renamingPlayerGroupId {
                    ClipManager.shared.renamePlayerGroup(
                        inSession: viewModel.selectedSession,
                        groupId: gid,
                        newName: renamePlayerDraft
                    )
                }
                renamingPlayerGroupId = nil
            }
        }
        .alert("删除球员分组", isPresented: Binding(
            get: { deletingPlayerGroup != nil },
            set: { if !$0 { deletingPlayerGroup = nil } }
        )) {
            Button("取消", role: .cancel) { deletingPlayerGroup = nil }
            Button("确认删除分组", role: .destructive) {
                if let target = deletingPlayerGroup {
                    ClipManager.shared.deletePlayerGroup(
                        inSession: viewModel.selectedSession,
                        groupId: target.groupId
                    )
                    selectedMergeGroupIds.remove(target.groupId)
                    if viewModel.selectedPlayerGroupId == target.groupId {
                        viewModel.selectedPlayerGroupId = nil
                        viewModel.showNeedsReviewOnly = true
                        selectInitialClipIfNeeded()
                    }
                }
                deletingPlayerGroup = nil
            }
        } message: {
            if let target = deletingPlayerGroup {
                Text("删除分组「\(target.displayName)」后，原有的 \(target.count) 个进球视频不会被删除，将全部移入「待确认」列表以便重新分配。")
            }
        }
        .alert(localization.t("results_regroup_confirm_title"), isPresented: $showRegroupConfirm) {
            Button(localization.t("cancel"), role: .cancel) {}
            Button(localization.t("results_regroup_confirm_action"), role: .destructive) {
                viewModel.runPlayerGroupingForCurrentScope()
            }
        } message: {
            Text(localization.t("results_regroup_confirm_message"))
        }
        .onAppear {
            viewModel.loadClips()
            selectInitialClipIfNeeded()
        }
        .onChange(of: viewModel.clips) { _, _ in
            selectInitialClipIfNeeded()
        }
        .task(id: activeClip?.id) {
            await refreshRetrimAvailability()
        }
        .onDisappear {
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
    }

    // MARK: - 顶部极简导航栏（场次 + 视频/人物切换 + 侧栏开关）

    private var toolbarSection: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                adaptiveSessionBar
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)

                // 视图模式切换：视频 / 人物（顶栏唯一右侧控件）
                HStack(spacing: 2) {
                    modeToggleButton(title: localization.t("results_mode_theater"), icon: "play.rectangle", isActive: browseMode == .theater) {
                        browseMode = .theater
                    }
                    modeToggleButton(
                        title: viewModel.isGroupingPlayers
                            ? localization.t("results_ai_grouping_progress", viewModel.groupingDoneCount, viewModel.groupingTotalCount)
                            : localization.t("results_mode_people"),
                        icon: "person.2",
                        isActive: browseMode == .peopleWall
                    ) {
                        player.pause()
                        browseMode = .peopleWall
                    }
                }
                .padding(2)
                .background(Color.white.opacity(0.06))
                .clipShape(Capsule())
            }

            if let err = viewModel.groupingErrorMessage {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.brandRed)
                    Text(err)
                        .font(.caption)
                        .foregroundColor(.brandRed)
                    Spacer()
                }
            }

            // 在剧场模式下，仅当正在筛选某位球员或“仅看待确认”时显示极简上下文条
            if browseMode == .theater && (viewModel.selectedPlayerGroupId != nil || viewModel.showNeedsReviewOnly) {
                activeFilterBanner
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
    }

    @ViewBuilder
    private func modeToggleButton(title: String, icon: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                Text(title)
                    .font(.system(size: 11.5, weight: isActive ? .semibold : .regular))
            }
            .foregroundColor(isActive ? .white : .secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(isActive ? Color.white.opacity(0.16) : Color.clear)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var activeFilterBanner: some View {
        HStack(spacing: 10) {
            if let gid = viewModel.selectedPlayerGroupId,
               let stat = viewModel.playerStats.first(where: { $0.groupId == gid }) {
                Text(localization.t("results_group_viewing", stat.displayName, filteredClips.count))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
            } else if viewModel.showNeedsReviewOnly {
                HStack(spacing: 5) {
                    Circle().fill(Color.yellow).frame(width: 6, height: 6)
                    Text(localization.t("results_group_reviewing", filteredClips.count))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.yellow)
                }
            }

            Spacer()

            Button(action: {
                viewModel.selectedPlayerGroupId = nil
                viewModel.showNeedsReviewOnly = false
                selectInitialClipIfNeeded()
            }) {
                Text(localization.t("results_group_clear_filter"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.05))
        .cornerRadius(7)
    }

    // MARK: - 人物相册墙（一屏看全所有球员、一键多选合并同人、点击进入专属剧场）

    @ViewBuilder
    private var peopleAlbumWallView: some View {
        if viewModel.isGroupingCurrentScope {
            BasketballBounceProgressView(
                doneCount: viewModel.groupingDoneCount,
                totalCount: viewModel.groupingTotalCount,
                scopeTitle: viewModel.groupingTargetSession ?? localization.t("results_all_sessions", viewModel.groupingTotalCount)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(40)
        } else if viewModel.playerStats.isEmpty {
            VStack(spacing: 16) {
                Image(systemName: "person.2.crop.square.stack")
                    .font(.system(size: 52))
                    .foregroundColor(.brandOrange.opacity(0.7))
                Text("尚未生成当前场次的人物相册")
                    .font(.title3.bold())
                    .foregroundColor(.white)
                Text("点击下方按钮，离线识别本场所有进球人并自动聚类，方便按人一键合并导出个人集锦。")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                Button(action: {
                    viewModel.runPlayerGroupingForCurrentScope()
                }) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                        Text(viewModel.isGroupingPlayers
                             ? "其他场次识别中（\(viewModel.groupingDoneCount)/\(viewModel.groupingTotalCount)）..."
                             : "开始 AI 识别进球人")
                    }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(
                        viewModel.isGroupingPlayers
                            ? LinearGradient(colors: [.gray.opacity(0.45), .gray.opacity(0.35)], startPoint: .leading, endPoint: .trailing)
                            : LinearGradient(colors: [.brandOrange, .brandRed], startPoint: .leading, endPoint: .trailing)
                    )
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isGroupingPlayers)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(40)
        } else {
            VStack(spacing: 0) {
                peopleWallActionBar
                Divider().background(Color.white.opacity(0.08))
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 168, maximum: 210), spacing: 14)],
                        spacing: 14
                    ) {
                        ForEach(viewModel.playerStats) { stat in
                            peopleAlbumCard(stat: stat)
                        }
                    }
                    .padding(20)
                }
            }
        }
    }

    @ViewBuilder
    private var peopleWallActionBar: some View {
        HStack(spacing: 12) {
            Text("共 \(viewModel.playerStats.count) 位球员")
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.white)

            if viewModel.sessionNeedsReviewCount > 0 {
                Button(action: {
                    viewModel.selectedPlayerGroupId = nil
                    viewModel.showNeedsReviewOnly = true
                    browseMode = .theater
                    selectInitialClipIfNeeded()
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.circle.fill")
                        Text("去核对待确认 (\(viewModel.sessionNeedsReviewCount))")
                    }
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Color.yellow)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            Spacer()

            if isMergePeopleMode {
                Text("勾选多张其实是同一个人的卡片：已选 \(selectedMergeGroupIds.count) 组")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)

                Button(action: {
                    let ordered = viewModel.playerStats
                        .map(\.groupId)
                        .filter { selectedMergeGroupIds.contains($0) }
                    if let target = ordered.first, ordered.count >= 2 {
                        ClipManager.shared.mergeMultiplePlayerGroups(
                            inSession: viewModel.selectedSession,
                            groupIds: ordered,
                            into: target
                        )
                    }
                    selectedMergeGroupIds.removeAll()
                    isMergePeopleMode = false
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.merge")
                        Text("合并所选 (\(selectedMergeGroupIds.count))")
                    }
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(selectedMergeGroupIds.count >= 2 ? Color.neonGreen : Color.white.opacity(0.15))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(selectedMergeGroupIds.count < 2)

                Button("取消") {
                    selectedMergeGroupIds.removeAll()
                    isMergePeopleMode = false
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(.secondary)
            } else {
                Button(action: {
                    selectedMergeGroupIds.removeAll()
                    isMergePeopleMode = true
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.merge")
                        Text(localization.t("results_people_merge_batch"))
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(viewModel.playerStats.count < 2)

                Button(action: { showRegroupConfirm = true }) {
                    HStack(spacing: 4) {
                        if viewModel.isGroupingPlayers {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.7)
                            Text(localization.t("results_ai_grouping_progress", viewModel.groupingDoneCount, viewModel.groupingTotalCount))
                        } else {
                            Image(systemName: "sparkles")
                            Text(localization.t("results_regroup_confirm_action"))
                        }
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.85))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isGroupingPlayers)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color.black.opacity(0.16))
    }

    @ViewBuilder
    private func peopleAlbumCard(stat: ResultsViewModel.PlayerStat) -> some View {
        let isPickedForMerge = selectedMergeGroupIds.contains(stat.groupId)
        let isDropHover = draggedOverGroupId == stat.groupId
        VStack(spacing: 8) {
            ZStack(alignment: .topTrailing) {
                if let path = stat.avatarPath, let img = NSImage(contentsOfFile: path) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .frame(height: 175)
                        .background(Color.black.opacity(0.75))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.black.opacity(0.5))
                            .frame(height: 175)
                        Image(systemName: "person.fill")
                            .font(.system(size: 38))
                            .foregroundColor(.secondary)
                    }
                }

                if isMergePeopleMode {
                    Image(systemName: isPickedForMerge ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(isPickedForMerge ? .neonGreen : .white.opacity(0.8))
                        .padding(6)
                        .background(Color.black.opacity(0.55).clipShape(Circle()))
                        .padding(6)
                } else if stat.needsReviewCount > 0 {
                    Text("\(stat.needsReviewCount) 待确认")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.yellow)
                        .clipShape(Capsule())
                        .padding(8)
                }
            }

            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(stat.displayName)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text("\(stat.count) 个进球")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()
                if !isMergePeopleMode {
                    HStack(spacing: 4) {
                        Button(action: {
                            renamePlayerDraft = stat.displayName
                            renamingPlayerGroupId = stat.groupId
                        }) {
                            Image(systemName: "pencil")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.secondary)
                                .frame(width: 24, height: 24)
                                .background(Color.white.opacity(0.08))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)

                        Button(action: {
                            deletingPlayerGroup = stat
                        }) {
                            Image(systemName: "trash")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.brandRed.opacity(0.9))
                                .frame(width: 24, height: 24)
                                .background(Color.brandRed.opacity(0.14))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 4)
        }
        .padding(10)
        .background(isDropHover ? Color.brandOrange.opacity(0.22) : (isPickedForMerge ? Color.neonGreen.opacity(0.14) : Color.white.opacity(0.04)))
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(
                    isDropHover ? Color.brandOrange : (isPickedForMerge ? Color.neonGreen : Color.white.opacity(0.08)),
                    lineWidth: (isDropHover || isPickedForMerge) ? 2 : 1
                )
        )
        .draggable("group:\(stat.groupId)")
        .dropDestination(for: String.self) { items, _ in
            guard let payload = items.first, payload.hasPrefix("group:") else { return false }
            let sourceGroupId = String(payload.dropFirst("group:".count))
            guard sourceGroupId != stat.groupId else { return false }
            ClipManager.shared.mergePlayerGroup(
                inSession: viewModel.selectedSession,
                from: sourceGroupId,
                into: stat.groupId
            )
            return true
        } isTargeted: { targeted in
            draggedOverGroupId = targeted ? stat.groupId : (draggedOverGroupId == stat.groupId ? nil : draggedOverGroupId)
        }
        .onTapGesture {
            if isMergePeopleMode {
                if isPickedForMerge {
                    selectedMergeGroupIds.remove(stat.groupId)
                } else {
                    selectedMergeGroupIds.insert(stat.groupId)
                }
            } else {
                viewModel.showNeedsReviewOnly = false
                viewModel.selectedPlayerGroupId = stat.groupId
                browseMode = .theater
                selectInitialClipIfNeeded()
            }
        }
    }
    
    // MARK: - 剧场主播放器工作区

    private func activeClipIndexLabel(for clip: HighlightClip) -> String? {
        guard let idx = filteredClips.firstIndex(where: { $0.id == clip.id }) else { return nil }
        return "\(idx + 1) / \(filteredClips.count)"
    }

    @ViewBuilder
    private func playerHeaderBar(for clip: HighlightClip) -> some View {
        HStack(spacing: 8) {
            Text(clip.title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)

            if !viewModel.playerStats.isEmpty || clip.displayPlayerName != nil {
                Menu {
                    ForEach(viewModel.playerStats) { target in
                        Button {
                            ClipManager.shared.assignPlayerGroup(
                                for: clip,
                                groupId: target.groupId,
                                groupName: target.displayName
                            )
                        } label: {
                            HStack {
                                Text(target.displayName)
                                if clip.playerGroupId == target.groupId {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                    Divider()
                    Button(localization.t("results_group_new")) {
                        let newId = "Player_\(viewModel.playerStats.count + 1)"
                        ClipManager.shared.assignPlayerGroup(for: clip, groupId: newId, groupName: newId)
                    }
                    if clip.playerGroupId != nil {
                        Button("清除球员归属", role: .destructive) {
                            ClipManager.shared.assignPlayerGroup(for: clip, groupId: nil, groupName: nil)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        if clip.playerNeedsReview {
                            Circle()
                                .fill(Color.yellow)
                                .frame(width: 6, height: 6)
                        }
                        Text(clip.displayPlayerName ?? localization.t("results_group_unassigned"))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5))
                            .foregroundColor(.secondary)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.88))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Capsule())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            Spacer()

            // 极简翻页与序号（合并进标题栏，释放底部视频高度）
            HStack(spacing: 4) {
                Button(action: { stepClip(offset: -1) }) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white.opacity(0.8))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.07))
                        .cornerRadius(5)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.leftArrow, modifiers: [])

                if let counter = activeClipIndexLabel(for: clip) {
                    Text(counter)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 4)
                }

                Button(action: { stepClip(offset: 1) }) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white.opacity(0.8))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.07))
                        .cornerRadius(5)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.rightArrow, modifiers: [])
            }

            Button(action: {
                NSWorkspace.shared.open(clip.videoURL)
            }) {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
        }
    }

    private func theaterPlayerPane(totalWidth: CGFloat) -> some View {
        let inspectorWidth = min(420, max(280, totalWidth * 0.36))
        return Group {
            if let clip = activeClip {
                ZStack(alignment: .trailing) {
                    HStack(alignment: .top, spacing: 10) {
                        // 左栏：精简单行标题 + 更大面积 16:9 播放器
                        VStack(spacing: 8) {
                            playerHeaderBar(for: clip)

                            Color.clear
                                .frame(maxWidth: .infinity, minHeight: 110, maxHeight: .infinity)
                                .overlay {
                                    MacVideoPlayerView(player: player)
                                        .aspectRatio(16/9, contentMode: .fit)
                                        .cornerRadius(10)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10)
                                                .stroke(Color.white.opacity(0.1), lineWidth: 1)
                                        )
                                }
                                .clipped()
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)

                        // 右栏：点击右边缘小图标把手后弹出
                        if showPlayerAssignPanel {
                            HStack(spacing: 0) {
                                // 收起把手（紧贴功能区左边缘垂直居中）
                                Button(action: {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        showPlayerAssignPanel = false
                                    }
                                }) {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(.secondary)
                                        .frame(width: 18, height: 48)
                                        .background(Color.white.opacity(0.07))
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6)
                                                .stroke(Color.white.opacity(0.1), lineWidth: 1)
                                        )
                                }
                                .buttonStyle(.plain)
                                .padding(.trailing, 6)

                                inspectorPanel(for: clip)
                                    .frame(width: inspectorWidth)
                                    .frame(maxHeight: .infinity)
                            }
                            .padding(.trailing, 14)
                            .padding(.vertical, 10)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }

                    // 功能区收起时：固定在剧场区最右侧垂直居中的极简图标把手
                    if !showPlayerAssignPanel {
                        Button(action: {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showPlayerAssignPanel = true
                            }
                        }) {
                            Image(systemName: "sidebar.right")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.white.opacity(0.8))
                                .frame(width: 24, height: 52)
                                .background(Color.white.opacity(0.08))
                                .clipShape(
                                    UnevenRoundedRectangle(
                                        topLeadingRadius: 8,
                                        bottomLeadingRadius: 8,
                                        bottomTrailingRadius: 0,
                                        topTrailingRadius: 0
                                    )
                                )
                                .overlay(
                                    UnevenRoundedRectangle(
                                        topLeadingRadius: 8,
                                        bottomLeadingRadius: 8,
                                        bottomTrailingRadius: 0,
                                        topTrailingRadius: 0
                                    )
                                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                VStack {
                    Spacer()
                    Text(localization.t("results_select_to_preview"))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            }
        }
        .background(Color.black.opacity(0.18))
    }

    // MARK: - 右栏检查器（轻量 Tab：分组 | 微调，去除双层手风琴与重复标签）

    @ViewBuilder
    private func inspectorPanel(for clip: HighlightClip) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // 顶部极简 Tab 栏
            HStack(spacing: 4) {
                inspectorTabButton(title: localization.t("results_inspector_groups"), tab: .groups)
                inspectorTabButton(title: localization.t("results_inspector_retrim"), tab: .retrim)
                Spacer()
                if inspectorTab == .groups {
                    Button(action: {
                        let newId = "Player_\(viewModel.playerStats.count + 1)"
                        ClipManager.shared.assignPlayerGroup(for: clip, groupId: newId, groupName: newId)
                    }) {
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.secondary)
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.06))
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)

                    Menu {
                        Button {
                            if viewModel.playerStats.isEmpty {
                                viewModel.runPlayerGroupingForCurrentScope()
                            } else {
                                showRegroupConfirm = true
                            }
                        } label: {
                            Label(localization.t("results_regroup_shooters"), systemImage: "sparkles")
                        }
                        .disabled(viewModel.isGroupingPlayers)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.secondary)
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.06))
                            .cornerRadius(6)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Divider().background(Color.white.opacity(0.07))

            if inspectorTab == .groups {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 10) {
                        groupQuickFilterRow(for: clip)

                        if let editGid = editingPlayerGroupId,
                           let editStat = viewModel.playerStats.first(where: { $0.groupId == editGid }) {
                            groupEditingBanner(stat: editStat, currentClip: clip)
                        } else if clip.playerNeedsReview && clip.playerGroupId != nil {
                            HStack(spacing: 8) {
                                Circle().fill(Color.yellow).frame(width: 6, height: 6)
                                Text(clip.displayPlayerName ?? "")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.9))
                                Spacer()
                                Button("确认并下一球") {
                                    ClipManager.shared.confirmPlayerGroup(for: clip)
                                    stepClip(offset: 1)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(.black)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.neonGreen)
                                .cornerRadius(6)
                            }
                            .padding(8)
                            .background(Color.yellow.opacity(0.1))
                            .cornerRadius(8)
                        }

                        if viewModel.isGroupingCurrentScope {
                            BasketballBounceProgressView(
                                doneCount: viewModel.groupingDoneCount,
                                totalCount: viewModel.groupingTotalCount,
                                scopeTitle: nil,
                                isCompact: true
                            )
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                        } else if viewModel.playerStats.isEmpty {
                            Text(localization.t("results_group_empty_hint"))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .padding(.vertical, 12)
                        } else {
                            groupCardsGrid(for: clip)
                        }
                    }
                    .padding(10)
                }
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    if canRetrimActiveClip {
                        retrimPanel(for: clip)
                            .padding(10)
                    } else {
                        Text(localization.t("results_retrim_unavailable"))
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                            .padding(14)
                    }
                }
            }
        }
        .background(Color.white.opacity(0.035))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func inspectorTabButton(title: String, tab: InspectorTab) -> some View {
        let active = inspectorTab == tab
        Button(action: {
            withAnimation(.easeInOut(duration: 0.14)) {
                inspectorTab = tab
            }
        }) {
            Text(title)
                .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                .foregroundColor(active ? .white : .secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(active ? Color.white.opacity(0.14) : Color.clear)
                .cornerRadius(6)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func groupQuickFilterRow(for clip: HighlightClip) -> some View {
        HStack(spacing: 6) {
            Button(action: {
                viewModel.selectedPlayerGroupId = nil
                viewModel.showNeedsReviewOnly = false
                selectInitialClipIfNeeded()
            }) {
                let isAll = viewModel.selectedPlayerGroupId == nil && !viewModel.showNeedsReviewOnly
                Text(localization.t("results_group_all"))
                    .font(.system(size: 11, weight: isAll ? .semibold : .regular))
                    .foregroundColor(isAll ? .white : .secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(isAll ? Color.white.opacity(0.15) : Color.white.opacity(0.05))
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)

            if viewModel.sessionNeedsReviewCount > 0 {
                Button(action: {
                    viewModel.selectedPlayerGroupId = nil
                    viewModel.showNeedsReviewOnly.toggle()
                    selectInitialClipIfNeeded()
                }) {
                    Text(localization.t("results_group_review", viewModel.sessionNeedsReviewCount))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(viewModel.showNeedsReviewOnly ? .black : .yellow.opacity(0.9))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(viewModel.showNeedsReviewOnly ? Color.yellow : Color.yellow.opacity(0.13))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            Spacer()
        }
    }

    @ViewBuilder
    private func groupEditingBanner(stat: ResultsViewModel.PlayerStat, currentClip: HighlightClip) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3")
                    .foregroundColor(.brandOrange)
                Text("正在编辑「\(stat.displayName)」— 可拖入下方视频或一键分配")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Spacer()
                Button("完成") {
                    editingPlayerGroupId = nil
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundColor(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.16))
                .cornerRadius(5)
            }

            HStack(spacing: 6) {
                Button(action: {
                    ClipManager.shared.assignPlayerGroup(for: currentClip, groupId: stat.groupId, groupName: stat.displayName)
                    stepClip(offset: 1)
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "plus.circle.fill")
                        Text("当前视频归入此组并下一球")
                    }
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(Color.neonGreen)
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)

                if !selectedClipsForMerge.isEmpty {
                    Button(action: {
                        ClipManager.shared.assignPlayerGroup(for: selectedClipsForMerge, groupId: stat.groupId, groupName: stat.displayName)
                        selectedClipIDs.removeAll()
                    }) {
                        Text("勾选的 \(selectedClipsForMerge.count) 球归入此组")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4.5)
                            .background(Color.blue.opacity(0.45))
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
        }
        .padding(9)
        .background(Color.brandOrange.opacity(0.14))
        .cornerRadius(8)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.brandOrange.opacity(0.55), lineWidth: 1))
    }

    @ViewBuilder
    private func groupCardsGrid(for clip: HighlightClip) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 84, maximum: 106), spacing: 8)],
            spacing: 8
        ) {
                ForEach(viewModel.playerStats) { target in
                    let isViewingGroup = viewModel.selectedPlayerGroupId == target.groupId
                    let isEditingGroup = editingPlayerGroupId == target.groupId
                    PlayerQuickAssignCard(
                        target: target,
                        isCurrent: isViewingGroup,
                        isClipOwner: clip.playerGroupId == target.groupId,
                        isEditing: isEditingGroup,
                        onSelect: {
                            // 左键点击组：切换查看该组对应的视频内容（再次点击则回到全部）
                            viewModel.showNeedsReviewOnly = false
                            if viewModel.selectedPlayerGroupId == target.groupId {
                                viewModel.selectedPlayerGroupId = nil
                            } else {
                                viewModel.selectedPlayerGroupId = target.groupId
                            }
                            selectInitialClipIfNeeded()
                        },
                        onDropClipPayload: { payload in
                            if payload.hasPrefix("group:") {
                                let srcId = String(payload.dropFirst("group:".count))
                                guard srcId != target.groupId else { return false }
                                ClipManager.shared.mergePlayerGroup(
                                    inSession: viewModel.selectedSession,
                                    from: srcId,
                                    into: target.groupId
                                )
                                return true
                            }
                            return handleDropClip(payload: payload, onto: target)
                        }
                    )
                    .draggable("group:\(target.groupId)")
                    .contextMenu {
                        Button {
                            editingPlayerGroupId = target.groupId
                            viewModel.selectedPlayerGroupId = nil
                            viewModel.showNeedsReviewOnly = false
                        } label: {
                            Label("分配视频到此组", systemImage: "slider.horizontal.3")
                        }

                        Button {
                            ClipManager.shared.assignPlayerGroup(
                                for: clip,
                                groupId: target.groupId,
                                groupName: target.displayName
                            )
                        } label: {
                            Label("加入当前视频", systemImage: "plus.circle")
                        }

                        if !selectedClipsForMerge.isEmpty {
                            Button {
                                ClipManager.shared.assignPlayerGroup(
                                    for: selectedClipsForMerge,
                                    groupId: target.groupId,
                                    groupName: target.displayName
                                )
                                selectedClipIDs.removeAll()
                            } label: {
                                Label("加入已选视频 (\(selectedClipsForMerge.count))", systemImage: "checkmark.rectangle.stack")
                            }
                        }

                        Divider()

                        Button {
                            renamePlayerDraft = target.displayName
                            renamingPlayerGroupId = target.groupId
                        } label: {
                            Label("重命名", systemImage: "pencil")
                        }

                        let others = viewModel.playerStats.filter { $0.groupId != target.groupId }
                        if !others.isEmpty {
                            Menu {
                                ForEach(others) { dest in
                                    Button("\(dest.displayName) (\(dest.count))") {
                                        ClipManager.shared.mergePlayerGroup(
                                            inSession: viewModel.selectedSession,
                                            from: target.groupId,
                                            into: dest.groupId
                                        )
                                        if viewModel.selectedPlayerGroupId == target.groupId {
                                            viewModel.selectedPlayerGroupId = dest.groupId
                                        }
                                    }
                                }
                            } label: {
                                Label("合并到", systemImage: "arrow.triangle.merge")
                            }
                        }

                        Divider()

                        Button(role: .destructive) {
                            deletingPlayerGroup = target
                        } label: {
                            Label("删除分组", systemImage: "trash")
                        }
                    }
                }
            }
    }

    // MARK: - 底部自适应缩略图网格

    private func clipFilmstripPane(gridHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button(action: toggleSelectAll) {
                    Text(allFilteredSelected ? localization.t("results_deselect_all") : localization.t("results_select_all"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.05))
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)

                if !selectedClipIDs.isEmpty && !viewModel.playerStats.isEmpty {
                    Menu {
                        ForEach(viewModel.playerStats) { target in
                            Button("\(target.displayName) (\(target.count))") {
                                ClipManager.shared.assignPlayerGroup(
                                    for: selectedClipsForMerge,
                                    groupId: target.groupId,
                                    groupName: target.displayName
                                )
                                selectedClipIDs.removeAll()
                            }
                        }
                        Divider()
                        Button(localization.t("results_group_new")) {
                            let newId = "Player_\(viewModel.playerStats.count + 1)"
                            ClipManager.shared.assignPlayerGroup(
                                for: selectedClipsForMerge,
                                groupId: newId,
                                groupName: newId
                            )
                            selectedClipIDs.removeAll()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "person.badge.plus")
                            Text(localization.t("results_group_batch_assign", selectedClipsForMerge.count))
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.12))
                        .cornerRadius(6)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                if !selectedClipIDs.isEmpty {
                    Button(action: { showBatchDeleteConfirm = true }) {
                        HStack(spacing: 4) {
                            Image(systemName: "trash")
                            Text(localization.t("results_delete_selected", selectedClipIDs.count))
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.brandRed)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.brandRed.opacity(0.14))
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.delete, modifiers: [.command])
                }

                Spacer()

                Button(action: { ClipManager.shared.openClipsDirectory() }) {
                    Image(systemName: "folder")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.05))
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)

                Button(action: {
                    player.pause()
                    showMergeSheet = true
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: "film.stack.fill")
                        Text(selectedClipsForMerge.isEmpty
                             ? localization.t("results_merge_all", filteredClips.count)
                             : localization.t("results_merge_selected", selectedClipsForMerge.count))
                    }
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(
                        LinearGradient(colors: [.brandOrange, .brandRed], startPoint: .leading, endPoint: .trailing)
                    )
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)
                .disabled(filteredClips.isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.top, 9)
            .padding(.bottom, 2)

            ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 156, maximum: 196), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(filteredClips) { clip in
                        HighlightClipCard(
                            clip: clip,
                            isActive: activeClip?.id == clip.id,
                            isSelected: selectedClipIDs.contains(clip.id),
                            isCompact: true,
                            hasAnySelection: !selectedClipIDs.isEmpty,
                            hidePlayerBadge: viewModel.selectedPlayerGroupId != nil,
                            onPlay: { selectAndPlay(clip) },
                            onToggleSelect: { toggleSelection(clip) },
                            onDelete: { deleteAndAdvance(clip) }
                        )
                        .id(clip.id)
                        .draggable("clip:\(clip.videoURL.path)")
                        .onAppear {
                            if clip.thumbnail == nil {
                                ClipManager.shared.ensureThumbnail(for: clip.videoURL)
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
            }
            .frame(height: gridHeight)
            .background(Color.black.opacity(0.12))
            .onChange(of: activeClip?.id) { _, newID in
                if let id = newID {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }
            }
        }
        .background(Color.black.opacity(0.12))
    }
    
    private var emptyView: some View {
        VStack(spacing: 16) {
            Image(systemName: "film.fill")
                .font(.system(size: 56))
                .foregroundColor(.secondary.opacity(0.3))
            Text(localization.t("results_empty_title"))
                .font(.title2)
                .foregroundColor(.secondary)
            Text(localization.t("results_empty_subtitle"))
                .font(.subheadline)
                .foregroundColor(.secondary.opacity(0.7))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
    
    /// 根据顶栏可用宽度限制场次展示个数，所有目录等宽并截断标题，超出部分收纳至下拉菜单
    @ViewBuilder
    private var adaptiveSessionBar: some View {
        GeometryReader { geo in
            let pillWidth: CGFloat = 132
            let spacing: CGFloat = 6
            let overflowWidth: CGFloat = 54
            let allSessions = viewModel.sessionStats
            let totalItems = 1 + allSessions.count
            let fitAllCapacity = max(1, Int((geo.size.width + spacing) / (pillWidth + spacing)))
            let needsOverflow = totalItems > fitAllCapacity
            let visibleSlots = needsOverflow
                ? max(1, Int((geo.size.width - overflowWidth + spacing) / (pillWidth + spacing)))
                : totalItems
            let maxVisibleSessions = max(0, visibleSlots - 1)

            let partitioned: (visible: [ResultsViewModel.SessionStat], hidden: [ResultsViewModel.SessionStat]) = {
                guard maxVisibleSessions < allSessions.count else {
                    return (allSessions, [])
                }
                var visible = Array(allSessions.prefix(maxVisibleSessions))
                var hidden = Array(allSessions.dropFirst(maxVisibleSessions))
                // 若当前选中的场次落在隐藏列表中，则将其置换到可见列表末尾以保持可见高亮
                if let sel = viewModel.selectedSession,
                   let hiddenIdx = hidden.firstIndex(where: { $0.name == sel }),
                   !visible.isEmpty {
                    let chosen = hidden.remove(at: hiddenIdx)
                    let displaced = visible.removeLast()
                    visible.append(chosen)
                    hidden.insert(displaced, at: 0)
                }
                return (visible, hidden)
            }()

            HStack(spacing: spacing) {
                sessionPill(
                    title: localization.t("results_all_sessions", viewModel.clips.count),
                    count: nil,
                    width: pillWidth,
                    isSelected: viewModel.selectedSession == nil
                ) {
                    viewModel.selectedSession = nil
                    selectedMergeGroupIds.removeAll()
                    selectInitialClipIfNeeded()
                }

                ForEach(partitioned.visible) { stat in
                    sessionPill(
                        title: stat.name,
                        count: stat.count,
                        width: pillWidth,
                        isSelected: viewModel.selectedSession == stat.name
                    ) {
                        viewModel.selectedSession = stat.name
                        selectedMergeGroupIds.removeAll()
                        selectInitialClipIfNeeded()
                    }
                }

                if !partitioned.hidden.isEmpty {
                    let hiddenHasSelected = partitioned.hidden.contains { $0.name == viewModel.selectedSession }
                    Menu {
                        ForEach(partitioned.hidden) { stat in
                            Button {
                                viewModel.selectedSession = stat.name
                                selectedMergeGroupIds.removeAll()
                                selectInitialClipIfNeeded()
                            } label: {
                                HStack {
                                    Text("\(stat.name) (\(stat.count))")
                                    if viewModel.selectedSession == stat.name {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text("+\(partitioned.hidden.count)")
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(hiddenHasSelected ? .white : .secondary)
                        .frame(width: overflowWidth - spacing, height: 26)
                        .background(hiddenHasSelected ? Color.white.opacity(0.14) : Color.white.opacity(0.05))
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().stroke(Color.white.opacity(0.1), lineWidth: 1)
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func sessionPill(title: String, count: Int?, width: CGFloat, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let count {
                    Text("(\(count))")
                        .fixedSize()
                        .foregroundColor(isSelected ? .white.opacity(0.8) : .secondary.opacity(0.8))
                }
            }
            .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
            .foregroundColor(isSelected ? .white : .secondary)
            .padding(.horizontal, 10)
            .frame(width: width, height: 26)
            .background(isSelected ? Color.white.opacity(0.14) : Color.clear)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(isSelected ? Color.white.opacity(0.22) : Color.white.opacity(0.07), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - 交互逻辑
    
    private var allFilteredSelected: Bool {
        !filteredClips.isEmpty && filteredClips.allSatisfy { selectedClipIDs.contains($0.id) }
    }
    
    private func toggleSelectAll() {
        if allFilteredSelected {
            for clip in filteredClips { selectedClipIDs.remove(clip.id) }
        } else {
            for clip in filteredClips { selectedClipIDs.insert(clip.id) }
        }
    }
    
    private func toggleSelection(_ clip: HighlightClip) {
        if selectedClipIDs.contains(clip.id) {
            selectedClipIDs.remove(clip.id)
        } else {
            selectedClipIDs.insert(clip.id)
        }
    }

    /// 处理拖拽视频卡片到右侧球员卡片的归属操作（若被拖切片在多选集合内，则批量一起归属）
    private func handleDropClip(payload: String, onto target: ResultsViewModel.PlayerStat) -> Bool {
        guard payload.hasPrefix("clip:") else { return false }
        let path = String(payload.dropFirst("clip:".count))
        guard let draggedClip = viewModel.clips.first(where: { $0.videoURL.path == path }) else {
            return false
        }
        if selectedClipIDs.contains(draggedClip.id) && !selectedClipsForMerge.isEmpty {
            ClipManager.shared.assignPlayerGroup(
                for: selectedClipsForMerge,
                groupId: target.groupId,
                groupName: target.displayName
            )
            selectedClipIDs.removeAll()
        } else {
            ClipManager.shared.assignPlayerGroup(
                for: draggedClip,
                groupId: target.groupId,
                groupName: target.displayName
            )
        }
        return true
    }
    
    private func refreshRetrimAvailability() async {
        guard let clip = activeClip,
              let sourcePath = clip.sourceVideoURL?.path,
              clip.goalTimestamp != nil else {
            canRetrimActiveClip = false
            return
        }
        let exists = await Task.detached(priority: .userInitiated) {
            FileManager.default.fileExists(atPath: sourcePath)
        }.value
        guard !Task.isCancelled else { return }
        canRetrimActiveClip = exists
    }

    private func selectInitialClipIfNeeded() {
        guard !filteredClips.isEmpty else {
            activeClip = nil
            player.pause()
            return
        }
        if let current = activeClip,
           let refreshed = filteredClips.first(where: { $0.id == current.id }) {
            if refreshed != current {
                activeClip = refreshed
            }
            return
        }
        selectAndPlay(filteredClips[0], autoPlay: false)
    }

    private func selectAndPlay(_ clip: HighlightClip, autoPlay: Bool = true) {
        activeClip = clip
        retrimLeadSeconds = ((clip.leadTime ?? SettingsService.shared.clipLeadSeconds) * 2).rounded() / 2
        retrimTrailSeconds = ((clip.trailTime ?? SettingsService.shared.clipTrailSeconds) * 2).rounded() / 2
        showRetrimDoneToast = false
        retrimErrorText = nil
        let asset = AVURLAsset(url: clip.videoURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)
        if autoPlay {
            player.play()
        }
    }

    // MARK: - 无损微调时长面板

    @ViewBuilder
    private func retrimPanel(for clip: HighlightClip) -> some View {
        let baseLead = ((clip.leadTime ?? SettingsService.shared.clipLeadSeconds) * 2).rounded() / 2
        let baseTrail = ((clip.trailTime ?? SettingsService.shared.clipTrailSeconds) * 2).rounded() / 2
        let hasChanged = abs(retrimLeadSeconds - baseLead) >= 0.1 || abs(retrimTrailSeconds - baseTrail) >= 0.1

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "scissors")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.brandOrange)
                Text(localization.t("retrim_title"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.92))

                Spacer()

                if showRetrimDoneToast {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                        Text(localization.t("retrim_done_toast"))
                    }
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.neonGreen)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.neonGreen.opacity(0.16))
                    .clipShape(Capsule())
                } else if let goalSec = clip.goalTimestamp {
                    Text(localization.t("retrim_source_time", formatSourceSeconds(goalSec)))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.06))
                        .cornerRadius(4)
                }
            }

            HStack(spacing: 8) {
                retrimStepperPill(
                    label: localization.t("retrim_lead", retrimLeadSeconds),
                    onMinus: { retrimLeadSeconds = max(1.0, retrimLeadSeconds - 0.5) },
                    onPlus: { retrimLeadSeconds = min(15.0, retrimLeadSeconds + 0.5) }
                )

                retrimStepperPill(
                    label: localization.t("retrim_trail", retrimTrailSeconds),
                    onMinus: { retrimTrailSeconds = max(0.5, retrimTrailSeconds - 0.5) },
                    onPlus: { retrimTrailSeconds = min(12.0, retrimTrailSeconds + 0.5) }
                )

                Button(action: { performRetrim(clip) }) {
                    Text(localization.t(isRetrimming ? "retrim_applying" : "retrim_apply_btn"))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(
                            hasChanged
                                ? Color.brandOrange
                                : Color.white.opacity(0.14)
                        )
                        .cornerRadius(7)
                }
                .buttonStyle(.plain)
                .disabled(isRetrimming || !hasChanged)
            }

            if let err = retrimErrorText {
                Text(err)
                    .font(.caption2)
                    .foregroundColor(.brandRed)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.04))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func retrimStepperPill(
        label: String,
        onMinus: @escaping () -> Void,
        onPlus: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 4) {
            Button(action: onMinus) {
                Image(systemName: "minus")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 22, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundColor(.white.opacity(0.85))
            .disabled(isRetrimming)

            Text(label)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(.white)
                .lineLimit(1)

            Button(action: onPlus) {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 22, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundColor(.white.opacity(0.85))
            .disabled(isRetrimming)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .frame(height: 30)
        .background(Color.black.opacity(0.28))
        .cornerRadius(7)
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func formatSourceSeconds(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func performRetrim(_ clip: HighlightClip) {
        guard !isRetrimming else { return }
        isRetrimming = true
        retrimErrorText = nil
        showRetrimDoneToast = false
        player.pause()
        player.replaceCurrentItem(with: nil)

        let targetLead = retrimLeadSeconds
        let targetTrail = retrimTrailSeconds

        Task {
            do {
                let updated = try await ClipManager.shared.retrimClip(
                    clip,
                    leadTime: targetLead,
                    trailTime: targetTrail
                )
                await MainActor.run {
                    self.isRetrimming = false
                    self.activeClip = updated
                    self.retrimLeadSeconds = ((updated.leadTime ?? targetLead) * 2).rounded() / 2
                    self.retrimTrailSeconds = ((updated.trailTime ?? targetTrail) * 2).rounded() / 2
                    let freshAsset = AVURLAsset(url: updated.videoURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
                    self.player.replaceCurrentItem(with: AVPlayerItem(asset: freshAsset))
                    self.player.play()
                    self.showRetrimDoneToast = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                        self.showRetrimDoneToast = false
                    }
                }
            } catch {
                await MainActor.run {
                    self.isRetrimming = false
                    self.retrimErrorText = error.localizedDescription
                    let fallbackAsset = AVURLAsset(url: clip.videoURL)
                    self.player.replaceCurrentItem(with: AVPlayerItem(asset: fallbackAsset))
                }
            }
        }
    }
    
    private func stepClip(offset: Int) {
        guard let current = activeClip,
              let idx = filteredClips.firstIndex(where: { $0.id == current.id }) else {
            return
        }
        let nextIdx = idx + offset
        if nextIdx >= 0 && nextIdx < filteredClips.count {
            selectAndPlay(filteredClips[nextIdx])
        }
    }
    
    private func deleteAndAdvance(_ clip: HighlightClip) {
        let list = filteredClips
        let deletedIdx = list.firstIndex(where: { $0.id == clip.id })
        selectedClipIDs.remove(clip.id)
        
        var nextClip: HighlightClip? = nil
        if let idx = deletedIdx {
            if idx + 1 < list.count {
                nextClip = list[idx + 1]
            } else if idx - 1 >= 0 {
                nextClip = list[idx - 1]
            }
        }
        
        if activeClip?.id == clip.id {
            player.pause()
        }
        ClipManager.shared.removeClip(clip)
        
        if let next = nextClip {
            selectAndPlay(next, autoPlay: true)
        } else {
            activeClip = nil
        }
    }

    /// 批量删除已勾选的切片（含文件与元数据），并在当前切片被删时顺延到邻近切片
    private func deleteSelectedClips() {
        let targets = selectedClipsForDeletion
        guard !targets.isEmpty else { return }

        let targetIDs = Set(targets.map { $0.id })
        let deletesActiveClip = activeClip.map { targetIDs.contains($0.id) } ?? false

        // 删除前按当前可见顺序挑一个不在删除列表里的邻近切片
        var nextClip: HighlightClip? = nil
        if let current = activeClip,
           let idx = filteredClips.firstIndex(where: { $0.id == current.id }) {
            nextClip = filteredClips[(idx + 1)...].first { !targetIDs.contains($0.id) }
                ?? filteredClips[..<idx].last { !targetIDs.contains($0.id) }
        }
        if nextClip == nil {
            nextClip = filteredClips.first { !targetIDs.contains($0.id) }
        }

        if deletesActiveClip {
            player.pause()
            player.replaceCurrentItem(with: nil)
        }

        for clip in targets {
            ClipManager.shared.removeClip(clip)
        }
        selectedClipIDs.removeAll()

        if deletesActiveClip {
            if let next = nextClip {
                selectAndPlay(next, autoPlay: true)
            } else {
                activeClip = nil
            }
        }
    }
}

// MARK: - 篮球弹跳 + 进度条 Loading 动画（用于进球人识别进度展示）

struct BasketballBounceProgressView: View {
    let doneCount: Int
    let totalCount: Int
    let scopeTitle: String?
    var isCompact: Bool = false

    private var progress: Double {
        guard totalCount > 0 else { return 0 }
        return min(1.0, max(0.0, Double(doneCount) / Double(totalCount)))
    }

    private var percentText: String {
        "\(Int((progress * 100).rounded()))%"
    }

    var body: some View {
        let ballSize: CGFloat = isCompact ? 34 : 52
        let bounceHeight: CGFloat = isCompact ? 28 : 48
        let barWidth: CGFloat = isCompact ? 210 : 320
        let barHeight: CGFloat = isCompact ? 6 : 8

        VStack(spacing: isCompact ? 12 : 18) {
            // 物理抛物线弹跳篮球 + 落地挤压形变 + 底部动态投影
            TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let period = 0.68
                let phase = (t.truncatingRemainder(dividingBy: period) + period)
                    .truncatingRemainder(dividingBy: period) / period
                // 抛物线高度 [0, 1]：0 为触底，1 为最高点
                let normalizedHeight = 4.0 * phase * (1.0 - phase)
                let yOffset = -bounceHeight * normalizedHeight

                // 触底瞬间轻微压扁，空中略微舒展
                let impact = max(0.0, 1.0 - normalizedHeight / 0.16)
                let scaleX = 1.0 + 0.14 * impact
                let scaleY = 1.0 - 0.16 * impact
                let rotationDegrees = (t * 110.0).truncatingRemainder(dividingBy: 360.0)

                // 阴影随高度缩放与淡化
                let shadowWidth = ballSize * (0.95 - 0.42 * normalizedHeight)
                let shadowOpacity = 0.48 - 0.30 * normalizedHeight

                ZStack(alignment: .bottom) {
                    // 地面投影
                    Ellipse()
                        .fill(Color.black.opacity(shadowOpacity))
                        .frame(width: shadowWidth, height: isCompact ? 6 : 9)
                        .blur(radius: isCompact ? 2 : 3.5)

                    // 自绘渐变篮球（带经典球缝与高光）
                    BasketballGraphic(size: ballSize)
                        .rotationEffect(.degrees(rotationDegrees))
                        .scaleEffect(x: scaleX, y: scaleY, anchor: .bottom)
                        .offset(y: yOffset - (isCompact ? 2 : 3))
                }
                .frame(width: ballSize * 1.6, height: ballSize + bounceHeight + 10, alignment: .bottom)
            }

            // 篮球正下方进度条
            VStack(spacing: isCompact ? 6 : 9) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.09))
                            .overlay(
                                Capsule()
                                    .stroke(Color.white.opacity(0.1), lineWidth: 0.8)
                            )

                        if doneCount == 0 {
                            // 模型冷启动加载阶段：流光滑块提示正在初始化
                            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                                let cycle = 1.35
                                let p = timeline.date.timeIntervalSinceReferenceDate
                                    .truncatingRemainder(dividingBy: cycle) / cycle
                                let segW = geo.size.width * 0.32
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [.brandOrange.opacity(0.2), .brandOrange, .brandRed, .brandOrange.opacity(0.2)],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(width: segW)
                                    .offset(x: (geo.size.width + segW) * p - segW)
                            }
                        } else {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [.brandOrange, .brandRed],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(barHeight, geo.size.width * progress))
                                .shadow(color: Color.brandOrange.opacity(0.45), radius: 6, x: 0, y: 0)
                                .animation(.easeOut(duration: 0.25), value: progress)
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(width: barWidth, height: barHeight)

                // 进度数字与状态文案
                HStack(spacing: 6) {
                    Text(doneCount == 0
                         ? "正在加载端侧模型..."
                         : "正在识别进球人 \(doneCount) / \(totalCount)")
                        .font(.system(size: isCompact ? 11.5 : 13.5, weight: .semibold))
                        .foregroundColor(.white)

                    if doneCount > 0 {
                        Text(percentText)
                            .font(.system(size: isCompact ? 11 : 12.5, weight: .bold, design: .monospaced))
                            .foregroundColor(.brandOrange)
                    }
                }

                if !isCompact {
                    Text(scopeTitle.map { "当前场次：\($0) · 离线端侧运行中，可自由切换页面" }
                         ?? "离线端侧运行中，可自由切换页面")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 380)
                }
            }
        }
    }
}

private struct BasketballGraphic: View {
    let size: CGFloat

    var body: some View {
        Canvas { ctx, canvasSize in
            let rect = CGRect(origin: .zero, size: canvasSize)
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let radius = min(rect.width, rect.height) / 2.0

            // 1. 球体立体渐变
            let ballPath = Path(ellipseIn: rect)
            ctx.fill(
                ballPath,
                with: .radialGradient(
                    Gradient(colors: [
                        Color(red: 1.0, green: 0.62, blue: 0.22),
                        Color(red: 0.92, green: 0.36, blue: 0.12),
                        Color(red: 0.64, green: 0.18, blue: 0.06)
                    ]),
                    center: CGPoint(x: center.x - radius * 0.28, y: center.y - radius * 0.30),
                    startRadius: radius * 0.06,
                    endRadius: radius * 1.12
                )
            )

            // 2. 经典黑色球缝（裁剪在球内）
            ctx.clip(to: ballPath)
            let seamStyle = StrokeStyle(lineWidth: max(1.4, size * 0.048), lineCap: .round)
            let seamColor = Color.black.opacity(0.62)

            // 中央横线
            var hLine = Path()
            hLine.move(to: CGPoint(x: rect.minX, y: center.y))
            hLine.addLine(to: CGPoint(x: rect.maxX, y: center.y))
            ctx.stroke(hLine, with: .color(seamColor), style: seamStyle)

            // 中央竖线
            var vLine = Path()
            vLine.move(to: CGPoint(x: center.x, y: rect.minY))
            vLine.addLine(to: CGPoint(x: center.x, y: rect.maxY))
            ctx.stroke(vLine, with: .color(seamColor), style: seamStyle)

            // 左右对称弧线
            let arcRadius = radius * 0.72
            var leftArc = Path()
            leftArc.addArc(
                center: CGPoint(x: rect.minX - arcRadius * 0.18, y: center.y),
                radius: arcRadius,
                startAngle: .degrees(-68),
                endAngle: .degrees(68),
                clockwise: false
            )
            ctx.stroke(leftArc, with: .color(seamColor), style: seamStyle)

            var rightArc = Path()
            rightArc.addArc(
                center: CGPoint(x: rect.maxX + arcRadius * 0.18, y: center.y),
                radius: arcRadius,
                startAngle: .degrees(112),
                endAngle: .degrees(248),
                clockwise: false
            )
            ctx.stroke(rightArc, with: .color(seamColor), style: seamStyle)

            // 3. 左上角柔和高光
            let highlightRect = CGRect(
                x: center.x - radius * 0.52,
                y: center.y - radius * 0.58,
                width: radius * 0.42,
                height: radius * 0.28
            )
            ctx.fill(Path(ellipseIn: highlightRect), with: .color(Color.white.opacity(0.22)))

            // 4. 球体微轮廓
            ctx.stroke(Path(ellipseIn: rect.insetBy(dx: 0.7, dy: 0.7)), with: .color(Color.black.opacity(0.35)), lineWidth: 1.2)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - 球员全身立绘快捷归属卡片（竖版完整展示不裁头脚，悬停可放大看清细节）

struct PlayerQuickAssignCard: View {
    let target: ResultsViewModel.PlayerStat
    let isCurrent: Bool
    var isClipOwner: Bool = false
    var isEditing: Bool = false
    let onSelect: () -> Void
    let onDropClipPayload: (String) -> Bool

    @State private var isDropTargeted: Bool = false

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    if let path = target.avatarPath, let img = NSImage(contentsOfFile: path) {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: .infinity)
                            .frame(height: 82)
                            .background(Color.black.opacity(0.72))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.black.opacity(0.5))
                                .frame(height: 82)
                            Image(systemName: "person.fill")
                                .font(.system(size: 22))
                                .foregroundColor(.secondary)
                        }
                    }

                    if isDropTargeted {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.brandOrange)
                            .background(Color.black.opacity(0.75).clipShape(Circle()))
                            .padding(4)
                    } else if isEditing {
                        Circle()
                            .fill(Color.brandOrange)
                            .frame(width: 8, height: 8)
                            .padding(5)
                    } else if isClipOwner {
                        Circle()
                            .fill(Color.neonGreen)
                            .frame(width: 7, height: 7)
                            .padding(5)
                    }
                }

                Text("\(target.displayName) · \(target.count)")
                    .font(.system(size: 10.5, weight: (isCurrent || isEditing || isDropTargeted) ? .semibold : .regular))
                    .foregroundColor(isCurrent ? .white : .white.opacity(0.85))
                    .lineLimit(1)
            }
            .padding(5)
            .background(
                (isDropTargeted || isEditing) ? Color.brandOrange.opacity(0.2)
                : (isCurrent ? Color.white.opacity(0.14) : Color.white.opacity(0.035))
            )
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(
                        (isDropTargeted || isEditing) ? Color.brandOrange
                        : (isCurrent ? Color.white.opacity(0.45) : Color.white.opacity(0.06)),
                        lineWidth: (isDropTargeted || isEditing || isCurrent) ? 1.5 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .dropDestination(for: String.self) { items, _ in
            guard let payload = items.first else { return false }
            return onDropClipPayload(payload)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }
}

// MARK: - 切片卡片（带勾选、激活态与快捷删除）

struct HighlightClipCard: View {
    @EnvironmentObject var localization: LocalizationManager
    let clip: HighlightClip
    let isActive: Bool
    let isSelected: Bool
    var isCompact: Bool = false
    var hasAnySelection: Bool = false
    var hidePlayerBadge: Bool = false
    let onPlay: () -> Void
    let onToggleSelect: () -> Void
    let onDelete: () -> Void
    
    @State private var isHovering = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 使用固定 16:9 占位基座 + overlay 承载缩略图，避免竖屏缩略图在 ZStack 中撑高卡片
            Color.clear
                .aspectRatio(16/9, contentMode: .fit)
                .background(
                    LinearGradient(colors: [.gray.opacity(0.22), .gray.opacity(0.1)], startPoint: .top, endPoint: .bottom)
                )
                .overlay {
                    if let thumbnail = clip.thumbnail {
                        Image(nsImage: thumbnail)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: "play.circle.fill")
                            .font(.title)
                            .foregroundColor(.white.opacity(0.7))
                    }
                }
                .overlay(alignment: .top) {
                    // 仅在悬停或已进入多选状态时显示勾选圈；仅悬停时显示删除按钮
                    HStack {
                        if isHovering || isSelected || hasAnySelection {
                            Button(action: onToggleSelect) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(isSelected ? .neonGreen : .white.opacity(0.85))
                                    .padding(3)
                                    .background(Color.black.opacity(0.45))
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                        }

                        Spacer()

                        if isHovering {
                            Button(action: onDelete) {
                                Image(systemName: "trash.fill")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(5)
                                    .background(Color.brandRed.opacity(0.85))
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(6)
                }
                .overlay(alignment: .bottomLeading) {
                    if !hidePlayerBadge, let playerName = clip.displayPlayerName {
                        HStack(spacing: 4) {
                            if clip.playerNeedsReview {
                                Circle()
                                    .fill(Color.yellow)
                                    .frame(width: 5, height: 5)
                            }
                            Text(playerName)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundColor(.white.opacity(0.9))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.55))
                        .clipShape(Capsule())
                        .padding(5)
                    }
                }
                .clipped()
            
            VStack(alignment: .leading, spacing: isCompact ? 3 : 6) {
                HStack(spacing: 6) {
                    Text(clip.title)
                        .font(.system(size: isCompact ? 11 : 13, weight: .medium))
                        .foregroundColor(.white.opacity(0.92))
                        .lineLimit(1)
                    Spacer()
                    Text(String(format: "%.1fs", clip.duration))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.secondary)
                }

                if !isCompact {
                    HStack {
                        Text(clip.sessionName)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Text(formatDate(clip.timestamp))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(isCompact ? 7 : 10)
        }
        .background(Color.white.opacity(isActive ? 0.08 : 0.03))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(
                    isActive ? Color.brandOrange : (isSelected ? Color.neonGreen.opacity(0.6) : Color.white.opacity(0.08)),
                    lineWidth: isActive ? 2 : 1
                )
        )
        .onHover { hovering in isHovering = hovering }
        .onTapGesture { onPlay() }
    }
    
    private func formatDate(_ date: Date) -> String {
        date.formatted(date: .numeric, time: .shortened)
    }
}

// MARK: - 一键合并集锦弹窗

struct MergeClipsSheet: View {
    @EnvironmentObject var localization: LocalizationManager
    let clips: [HighlightClip]
    let sessionLabel: String?
    let onClose: () -> Void
    
    @State private var aspectMode: MergeAspectMode = .original
    @State private var isExporting: Bool = false
    @State private var exportProgress: Double = 0
    @State private var exportedURL: URL? = nil
    @State private var errorText: String? = nil
    
    private var mergePlan: (segments: [ClipManager.PreparedMergeSegment], overlapCount: Int, estimatedDuration: TimeInterval) {
        ClipManager.planMergeSegments(for: clips)
    }

    private var totalDuration: Double {
        mergePlan.estimatedDuration
    }

    private var hasSmartRimAnchor: Bool {
        clips.contains { $0.rimBox != nil }
    }
    
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "film.stack.fill")
                        .foregroundColor(.brandOrange)
                    Text(localization.t("merge_title"))
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                }
                Spacer()
                if !isExporting {
                    Button(action: onClose) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 20))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
            .background(Color.black.opacity(0.32))
            
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(localization.t("merge_clips_summary", clips.count, totalDuration))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                        Spacer()
                    }
                    if clips.count >= 2 && exportedURL == nil {
                        HStack(spacing: 5) {
                            Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                                .font(.system(size: 10, weight: .semibold))
                            Text(localization.t("merge_overlap_dedup_hint"))
                                .font(.system(size: 11))
                        }
                        .foregroundColor(mergePlan.overlapCount > 0 ? .neonBlue : .secondary)
                    }
                }
                
                if let outURL = exportedURL {
                    VStack(spacing: 14) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 42))
                            .foregroundColor(.neonGreen)
                        Text(localization.t("merge_done_title"))
                            .font(.headline)
                            .foregroundColor(.white)
                        Text(outURL.lastPathComponent)
                            .font(.caption)
                            .foregroundColor(.secondary)
                        
                        HStack(spacing: 12) {
                            Button(action: { NSWorkspace.shared.open(outURL) }) {
                                Label(localization.t("merge_play_now"), systemImage: "play.fill")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 16)
                                    .frame(height: 38)
                                    .background(Color.brandOrange)
                                    .cornerRadius(9)
                            }
                            .buttonStyle(.plain)
                            
                            Button(action: {
                                NSWorkspace.shared.activateFileViewerSelecting([outURL])
                            }) {
                                Label(localization.t("merge_reveal_finder"), systemImage: "folder.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 16)
                                    .frame(height: 38)
                                    .background(Color.white.opacity(0.1))
                                    .cornerRadius(9)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(localization.t("merge_aspect_label"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white.opacity(0.9))
                        
                        Picker("", selection: $aspectMode) {
                            Text(localization.t("merge_aspect_original")).tag(MergeAspectMode.original)
                            Text(localization.t("merge_aspect_vertical")).tag(MergeAspectMode.vertical9x16)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .disabled(isExporting)
                        
                        Text(aspectMode == .original
                             ? localization.t("merge_aspect_original_desc")
                             : localization.t("merge_aspect_vertical_desc"))
                            .font(.caption)
                            .foregroundColor(.secondary)

                        if aspectMode == .vertical9x16 && hasSmartRimAnchor {
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "scope")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(.neonGreen)
                                    .padding(.top, 1)
                                Text(localization.t("merge_smart_rim_badge"))
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(.neonGreen)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.neonGreen.opacity(0.10))
                            .cornerRadius(8)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(Color.neonGreen.opacity(0.28), lineWidth: 1)
                            )
                        }
                    }
                    
                    if isExporting {
                        VStack(alignment: .leading, spacing: 8) {
                            ProgressView(value: exportProgress)
                                .tint(.brandOrange)
                            Text(localization.t("merge_exporting_pct", Int(exportProgress * 100)))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    
                    if let err = errorText {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.brandRed)
                    }
                }
            }
            .padding(22)
            
            HStack(spacing: 12) {
                Button(action: onClose) {
                    Text(exportedURL != nil ? localization.t("done") : localization.t("cancel"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(Color.white.opacity(0.08))
                        .cornerRadius(10)
                }
                .buttonStyle(.plain)
                .disabled(isExporting)
                
                if exportedURL == nil {
                    Button(action: startMerge) {
                        HStack(spacing: 6) {
                            Image(systemName: "wand.and.stars")
                            Text(localization.t("merge_start_btn"))
                        }
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(
                            LinearGradient(colors: [.brandOrange, .brandRed], startPoint: .leading, endPoint: .trailing)
                        )
                        .cornerRadius(10)
                    }
                    .buttonStyle(.plain)
                    .disabled(isExporting || clips.isEmpty)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .background(Color.black.opacity(0.25))
        }
        .frame(width: 480)
        .background(Color.darkBg)
        .cornerRadius(16)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.55), radius: 24)
    }
    
    private func startMerge() {
        isExporting = true
        exportProgress = 0
        errorText = nil
        
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let tag = aspectMode == .vertical9x16 ? "9x16" : "full"
        let prefix = (sessionLabel?.isEmpty == false) ? "\(sessionLabel!)_" : ""
        let fileName = "\(prefix)HighlightMix_\(tag)_\(formatter.string(from: Date())).mp4"
        let outDir = ClipManager.shared.clipsDirectory
        let outputURL = outDir.appendingPathComponent(fileName)
        
        Task {
            do {
                let resultURL = try await ClipManager.shared.mergeClips(
                    clips,
                    aspectMode: aspectMode,
                    outputURL: outputURL
                ) { p in
                    self.exportProgress = p
                }
                await MainActor.run {
                    self.isExporting = false
                    self.exportedURL = resultURL
                    ClipManager.shared.reloadClips()
                }
            } catch {
                await MainActor.run {
                    self.isExporting = false
                    self.errorText = error.localizedDescription
                }
            }
        }
    }
}

// MARK: - 原生 AppKit AVPlayerView 封装（规避 macOS 15.0.x 下 SwiftUI _AVKit_SwiftUI.VideoPlayer 崩溃 Bug）

#if os(macOS)
struct MacVideoPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.updatesNowPlayingInfoCenter = false
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AVPlayerView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
#endif
