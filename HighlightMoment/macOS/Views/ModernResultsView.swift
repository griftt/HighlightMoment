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
import UniformTypeIdentifiers
#endif

struct ModernResultsView: View {
    /// 从精彩库首层进入时指定的场次；nil 表示使用顶栏场次切换（旧入口）。
    private let session: String?
    /// Task 8 审核台返回首层用；本任务只承接入口参数。
    private let onBack: (() -> Void)?
    /// 已应用过的入口场次，避免 minimize/restore 等重复 appear 时把用户切换的场次重置回入口场次。
    @State private var appliedEntrySession: String?

    init(session: String? = nil, onBack: (() -> Void)? = nil) {
        self.session = session
        self.onBack = onBack
    }

    @EnvironmentObject var localization: LocalizationManager
    @ObservedObject private var viewModel = ResultsViewModel.shared

    private struct ClipScrollRequest: Equatable {
        let id: UUID
        let token: Int
    }

    @State private var activeClip: HighlightClip? = nil
    @State private var clipScrollRequest: ClipScrollRequest?
    @State private var clipScrollToken = 0
    @State private var canRetrimActiveClip: Bool = false
    @State private var isActiveSourceMissing: Bool = false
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
    @State private var isMergePeopleMode: Bool = false
    @State private var selectedMergeGroupIds: Set<String> = []
    @State private var draggedOverGroupId: String? = nil
    @State private var renamingPlayerGroupId: String? = nil
    @State private var renamePlayerDraft: String = ""
    @State private var deletingPlayerGroup: ResultsViewModel.PlayerStat? = nil
    @State private var avatarPickerGroupId: String? = nil

    // MARK: - 审核台状态（Task 8）

    private enum ClipSelectionFilter: String, CaseIterable, Identifiable, Hashable {
        case all
        case pending
        case excluded
        var id: String { rawValue }
    }

    @State private var clipFilter: ClipSelectionFilter = .all
    @State private var undoStack = ReviewUndoStack()
    @State private var undoToast: String?

    // MARK: - 导出状态（Task 10）

    private struct PendingExport {
        let plan: ExportPlan
        let pendingCount: Int
        let excludedCount: Int
        let missingClips: [HighlightClip]
    }

    private struct ExportModalState {
        let sessionName: String
        let totalFiles: Int
        let startedAt: Date = Date()
        var currentFileIndex: Int = 0
        var currentFileName: String = ""
        var progress: Double = 0
        var estimatedRemainingSeconds: TimeInterval? = nil
        var bytesWritten: Int64 = 0
        var isCancelling: Bool = false
        var phase: SessionExportProgressModal.Phase = .running
    }

    @State private var exportError: String?
    @State private var pendingExport: PendingExport?
    @State private var exportModal: ExportModalState?
    @State private var exportTask: Task<Void, Never>?
    @State private var isExporting = false

    @State private var mergeSourceGroupId: String?
    @State private var showAddPlayer = false
    @State private var showShortcutTips = false
    @ObservedObject private var tagStore = GlobalTagStore.shared
    @ObservedObject private var theme = ThemeManager.shared
    @State private var showNewTagSheet = false
    @State private var newTagDraft = ""
    @State private var tagTargetClips: [HighlightClip] = []
    @FocusState private var isWorkbenchFocused: Bool
    @FocusState private var isTextInputFocused: Bool

    private var filteredClips: [HighlightClip] { viewModel.filteredClips }

    /// 仅当前场次、且判定为 keep 的片段数量（待确认与已排除都不计入导出）。
    private var exportableCount: Int {
        guard let session else { return 0 }
        return viewModel.clips.filter { $0.sessionName == session && $0.selectionStatus == .keep }.count
    }

    /// 进球判定为 ambiguous、等待用户拍板的片段数；与球员识别置信度的「球员待确认」区分。
    private var verdictPendingCount: Int {
        filteredClips.filter { $0.selectionStatus == .pending }.count
    }

    /// 胶片条与上下键实际可见的片段：在现有场次/球员筛选之上再叠加判定状态筛选。
    private var visibleClips: [HighlightClip] {
        switch clipFilter {
        case .all:
            return viewModel.filteredClips
        case .pending:
            return viewModel.filteredClips.filter { $0.selectionStatus == .pending }
        case .excluded:
            return viewModel.filteredClips.filter { $0.selectionStatus == .excluded }
        }
    }

    private var lastClipKey: String {
        "review.lastClip.\(session ?? "default")"
    }

    /// 旧胶片条合并入口也遵守「只导出 keep」：待确认与已排除不参与合并。
    private var mergeCandidates: [HighlightClip] {
        filteredClips.filter { $0.selectionStatus == .keep }
    }

    private var selectedClipsForMerge: [HighlightClip] {
        guard !selectedClipIDs.isEmpty else { return [] }
        return mergeCandidates.filter { selectedClipIDs.contains($0.id) }
    }

    /// 批量指派仍可作用于待确认片段，不受合并/导出的 keep 限制。
    private var selectedClipsForAssignment: [HighlightClip] {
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
            reviewContent
            mergeOverlay
            exportOverlay
            undoShortcutButton
        }
        .animation(.easeInOut(duration: 0.2), value: showMergeSheet)
        .animation(.easeInOut(duration: 0.2), value: exportModal != nil)
        .overlay(alignment: .bottom) { undoToastOverlay }
        .sheet(isPresented: $showAddPlayer) {
            AddPlayerSheet(
                existingNames: viewModel.playerStats.map(\.displayName),
                sessionAvailable: viewModel.selectedSession != nil,
                onCancel: { showAddPlayer = false },
                onCreate: { name, avatarURL, assignCurrent in
                    guard viewModel.selectedSession != nil else { return }
                    createManualPlayer(name: name, avatarURL: avatarURL, assignCurrent: assignCurrent)
                    showAddPlayer = false
                }
            )
        }
        .sheet(isPresented: $showNewTagSheet) {
            newGlobalTagSheet
        }
        .sheet(isPresented: $showShortcutTips) {
            ShortcutTipsSheet()
        }
        .fileImporter(
            isPresented: Binding(
                get: { avatarPickerGroupId != nil },
                set: { if !$0 { avatarPickerGroupId = nil } }
            ),
            allowedContentTypes: [.image],
            allowsMultipleSelection: false
        ) { result in
            guard let groupId = avatarPickerGroupId,
                  let targetSession = viewModel.selectedSession ?? session,
                  case .success(let urls) = result,
                  let url = urls.first else { return }
            ClipManager.shared.updateManualPlayer(
                inSession: targetSession,
                groupId: groupId,
                name: nil,
                avatarSourceURL: url
            )
            viewModel.refreshGroupingDerivedState()
            avatarPickerGroupId = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { note in
            guard let item = note.object as? AVPlayerItem, item === player.currentItem else { return }
            player.pause()
        }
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
        .alert("library_rename_player".localized, isPresented: Binding(
            get: { renamingPlayerGroupId != nil },
            set: { if !$0 { renamingPlayerGroupId = nil } }
        )) {
            TextField("library_rename_player_placeholder".localized, text: $renamePlayerDraft)
                .focused($isTextInputFocused)
            Button("cancel".localized, role: .cancel) { renamingPlayerGroupId = nil }
            Button("ok".localized) {
                if let gid = renamingPlayerGroupId {
                    let targetSession = viewModel.selectedSession ?? session
                    if let stat = viewModel.playerStats.first(where: { $0.groupId == gid }),
                       stat.isManual, let targetSession {
                        ClipManager.shared.updateManualPlayer(
                            inSession: targetSession,
                            groupId: gid,
                            name: renamePlayerDraft
                        )
                        // 手动组可能零片段，meta-only 变更需要显式刷新右侧球员栏
                        viewModel.refreshGroupingDerivedState()
                    } else {
                        ClipManager.shared.renamePlayerGroup(
                            inSession: targetSession,
                            groupId: gid,
                            newName: renamePlayerDraft
                        )
                    }
                }
                renamingPlayerGroupId = nil
            }
        }
        .alert("library_delete_player_group".localized, isPresented: Binding(
            get: { deletingPlayerGroup != nil },
            set: { if !$0 { deletingPlayerGroup = nil } }
        )) {
            Button("cancel".localized, role: .cancel) { deletingPlayerGroup = nil }
            Button("library_confirm_delete_group".localized, role: .destructive) {
                if let target = deletingPlayerGroup {
                    let targetSession = viewModel.selectedSession ?? session
                    if let targetSession {
                        let slots = ClipManager.shared.groupingMeta(for: targetSession).slots
                        let affected = viewModel.clips.filter {
                            $0.sessionName == targetSession && $0.playerGroupId == target.groupId
                        }
                        let manualGroup = target.isManual
                            ? ClipManager.shared.groupingMeta(for: targetSession).manualGroups
                                .first(where: { $0.groupId == target.groupId })
                            : nil
                        undoStack.push(.deletePlayer(
                            session: targetSession,
                            group: manualGroup,
                            before: affected.map { snapshot(of: $0, slot: slots[$0.playerGroupId ?? ""]) }
                        ))
                        // 组内片段移入待确认并清除归属；手动组的元数据由 removeManualGroups 一并清理
                        ClipManager.shared.deletePlayerGroup(
                            inSession: targetSession,
                            groupId: target.groupId
                        )
                        viewModel.refreshGroupingDerivedState()
                    }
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
                Text("library_delete_group_message".localized(target.displayName, target.count))
            }
        }
        .alert(localization.t("results_regroup_confirm_title"), isPresented: $showRegroupConfirm) {
            Button(localization.t("cancel"), role: .cancel) {}
            Button(localization.t("results_regroup_confirm_action"), role: .destructive) {
                viewModel.runPlayerGroupingForCurrentScope(replaceManual: true)
            }
        } message: {
            Text(localization.t("results_regroup_confirm_message"))
        }
        .alert("library_export_confirm_title".localized, isPresented: Binding(
            get: { pendingExport != nil },
            set: { if !$0 { pendingExport = nil } }
        )) {
            Button("cancel".localized, role: .cancel) { pendingExport = nil }
            Button("library_export_choose_dir".localized) {
                guard let request = pendingExport else { return }
                pendingExport = nil
                chooseExportDirectory(for: request)
            }
        } message: {
            if let request = pendingExport {
                Text("library_export_confirm_message".localized(
                    request.plan.files.count,
                    request.pendingCount,
                    request.excludedCount,
                    request.missingClips.count
                ))
            }
        }
        .alert("library_export_failed_title".localized, isPresented: Binding(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } }
        )) {
            Button("ok".localized, role: .cancel) {}
        } message: {
            Text(exportError ?? "")
        }
        .onAppear {
            if viewModel.clips.isEmpty {
                viewModel.loadClips()
            }
            applyEntrySessionIfNeeded()
            restoreLastClipIfPossible()
            selectInitialClipIfNeeded()
        }
        .onChange(of: viewModel.clips) { oldClips, newClips in
            // 仅缩略图/时长补齐时只刷新当前片段，不重跑选中逻辑，避免卡片抖动。
            if oldClips.count == newClips.count,
               zip(oldClips, newClips).allSatisfy({
                   $0.isSameContentIgnoringThumbnailAndDuration(as: $1)
               }) {
                if let current = activeClip,
                   let refreshed = newClips.first(where: { $0.id == current.id }),
                   refreshed != current {
                    activeClip = refreshed
                }
                return
            }
            restoreLastClipIfPossible()
            selectInitialClipIfNeeded()
        }
        .onChange(of: viewModel.isGroupingPlayers) { _, running in
            if running {
                // 重新识别开始即清空撤销栈，避免用旧快照覆盖新分组
                undoStack.clear()
                undoToast = nil
            }
        }
        .task(id: activeClip?.id) {
            await refreshRetrimAvailability()
        }
        .onDisappear {
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
    }

    // MARK: - 审核台主体（拆分表达式，避免 SwiftUI 类型检查超时）

    @ViewBuilder
    private var reviewContent: some View {
        if viewModel.clips.isEmpty {
            emptyView
        } else {
            workbenchVStack
        }
    }

    private var workbenchVStack: some View {
        VStack(spacing: 0) {
            if let session, let onBack, browseMode == .theater {
                narrowWorkbenchBar(session: session, onBack: handleBack)
            } else {
                toolbarSection
            }

            Divider().background(Color.white.opacity(0.08))

            workbenchMainArea
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isWorkbenchFocused)
        .onAppear { isWorkbenchFocused = true }
        .onKeyPress(.space) { handleKey { togglePlayback() } }
        .onKeyPress(.upArrow) { handleKey { stepClip(offset: -1) } }
        .onKeyPress(.downArrow) { handleKey { stepClip(offset: 1) } }
        .onKeyPress(.leftArrow, phases: [.down, .repeat]) { _ in handleKey { seek(by: -2) } }
        .onKeyPress(.rightArrow, phases: [.down, .repeat]) { _ in handleKey { seek(by: 2) } }
        .onKeyPress(characters: CharacterSet(charactersIn: "xX")) { _ in
            handleKey { toggleExclude() }
        }
        .onKeyPress(.return) {
            handleKey { confirmPending() }
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "0123456789")) { press in
            guard let ch = press.characters.first, let n = ch.wholeNumberValue else { return .ignored }
            // 0–9 直接一一对应 0–9 号球员（覆盖场上最多 10 人）
            return handleKey {
                if mergeSourceGroupId != nil {
                    mergeIntoTargetSlot(n)
                } else {
                    assignToSlot(n)
                }
            }
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "-")) { _ in
            return handleKey { clearAssignment() }
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "mM")) { _ in
            guard let selected = viewModel.selectedPlayerGroupId else { return .ignored }
            return handleKey {
                mergeSourceGroupId = selected
                undoToast = "library_merge_pick_target".localized
            }
        }
        .onKeyPress(.escape) { handleKey { mergeSourceGroupId = nil } }
        .onKeyPress(characters: CharacterSet(charactersIn: "nN")) { _ in
            guard viewModel.selectedSession != nil else { return .ignored }
            return handleKey { showAddPlayer = true }
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "?/")) { press in
            guard press.characters == "?" else { return .ignored }
            return handleKey { showShortcutTips.toggle() }
        }
        .onChange(of: clipFilter) { _, _ in
            if let active = activeClip, visibleClips.contains(where: { $0.id == active.id }) {
                return
            }
            if let first = visibleClips.first {
                selectAndPlay(first, autoPlay: false)
            } else {
                activeClip = nil
                player.pause()
                player.replaceCurrentItem(with: nil)
            }
        }
        .onChange(of: activeClip) { _, newValue in
            guard let newValue else { return }
            // clip ID 每次启动都会重新生成，路径才能跨启动稳定命中
            UserDefaults.standard.set(newValue.videoURL.standardizedFileURL.path, forKey: lastClipKey)
        }
    }

    @ViewBuilder
    private var workbenchMainArea: some View {
        if browseMode == .peopleWall {
            peopleAlbumWallView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filteredClips.isEmpty {
            // 当前筛选下没有可审核片段：不渲染播放器与控制条，避免出现空白播放区，
            // 但保留清除筛选入口，避免球员筛选/仅看待确认把界面困死。
            VStack(spacing: 10) {
                Spacer()
                Text(localization.t("results_select_to_preview"))
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                Button("library_clear_filter".localized) {
                    viewModel.selectedPlayerGroupId = nil
                    viewModel.showNeedsReviewOnly = false
                    clipFilter = .all
                    selectInitialClipIfNeeded()
                }
                .buttonStyle(.desktopHover)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.brandOrange)
                Spacer()
            }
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

    @ViewBuilder
    private var mergeOverlay: some View {
        if showMergeSheet {
            Color.black.opacity(0.55)
                .ignoresSafeArea()

            MergeClipsSheet(
                clips: selectedClipsForMerge.isEmpty ? mergeCandidates : selectedClipsForMerge,
                sessionLabel: viewModel.selectedSession,
                onClose: { showMergeSheet = false }
            )
            .transition(.scale(scale: 0.96).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private var exportOverlay: some View {
        if let state = exportModal {
            Color.black.opacity(0.55)
                .ignoresSafeArea()

            SessionExportProgressModal(
                sessionName: state.sessionName,
                totalFiles: state.totalFiles,
                startedAt: state.startedAt,
                currentFileIndex: state.currentFileIndex,
                currentFileName: state.currentFileName,
                progress: state.progress,
                estimatedRemainingSeconds: state.estimatedRemainingSeconds,
                bytesWritten: state.bytesWritten,
                isCancelling: state.isCancelling,
                phase: state.phase,
                onCancel: {
                    exportModal?.isCancelling = true
                    exportTask?.cancel()
                },
                onRevealInFinder: { folder in
                    NSWorkspace.shared.activateFileViewerSelecting([folder])
                },
                onClose: {
                    exportModal = nil
                }
            )
            .transition(.scale(scale: 0.96).combined(with: .opacity))
        }
    }

    /// ⌘Z 撤销：隐藏按钮只负责承接快捷键
    private var undoShortcutButton: some View {
        Button("") { undoLastAction() }
            .keyboardShortcut("z", modifiers: .command)
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityLabel("library_undo".localized)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var undoToastOverlay: some View {
        if let undoToast {
            Text(undoToast)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial)
                .clipShape(Capsule())
                .padding(.bottom, 18)
                .transition(.opacity)
                .task(id: undoToast) {
                    try? await Task.sleep(for: .seconds(2))
                    withAnimation { self.undoToast = nil }
                }
        }
    }

    // MARK: - 顶部极简导航栏（场次 + 视频/人物切换 + 侧栏开关）

    private var toolbarSection: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                if session == nil {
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
                } else {
                    // 审核台使用窄顶栏，旧场次切换与人物墙入口不再显示
                    Spacer()
                }
            }

            if let err = viewModel.visibleGroupingErrorMessage {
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

    /// 返回上一级：先退掉判定筛选（判定待确认 / 已排除），已在「全部」时才退出场次。
    private func handleBack() {
        if clipFilter != .all {
            clipFilter = .all
            return
        }
        onBack?()
    }

    /// 从精彩库进入场次后的窄顶栏：返回、场次信息、待确认筛选与导出入口。
    @ViewBuilder
    private func narrowWorkbenchBar(session: String, onBack: @escaping () -> Void) -> some View {
        let aggregate = viewModel.sessionAggregates.first(where: { $0.name == session })
        let pendingCount = aggregate?.pendingCount ?? 0
        HStack(spacing: 10) {
            Button(action: onBack) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.85))
                    InlineKeyCap(text: "⌘[")
                }
                .padding(.horizontal, 6)
                .frame(height: 26)
                .background(Color.white.opacity(0.07))
                .cornerRadius(6)
            }
            .buttonStyle(.desktopHover)
            .keyboardShortcut("[", modifiers: .command)
            .help("library_back_to_library".localized + " (⌘[)")

            Text(session)
                .font(.headline)
                .foregroundColor(.white)
                .lineLimit(1)

            if let date = aggregate?.sessionDate {
                Text(date.formatted(date: .abbreviated, time: .omitted))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Text("library_goal_count".localized(aggregate?.clipCount ?? 0))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)

            Text("library_player_count".localized(viewModel.playerStats.count))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)

            Button("library_pending_count".localized(pendingCount)) { clipFilter = .pending }
                .buttonStyle(.desktopHover)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(pendingCount > 0 ? Color.brandOrange : Color.secondary)

            Spacer()

            Button(action: { showShortcutTips = true }) {
                HStack(spacing: 5) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 11, weight: .medium))
                    Text("library_tips_title".localized)
                        .font(.system(size: 11, weight: .medium))
                    InlineKeyCap(text: "0–9", tone: .accent)
                    InlineKeyCap(text: "?")
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(Color.white.opacity(0.06))
                .cornerRadius(6)
            }
            .buttonStyle(.desktopHover)
            .help("library_tips_title".localized + " (?)")

            Menu {
                Button("library_export_single".localized) { requestExport(.single) }
                Button("library_export_merged".localized) { requestExport(.merged) }
                Button("library_export_per_player".localized) { requestExport(.perPlayer) }
            } label: {
                Label("library_export_button".localized(exportableCount), systemImage: "square.and.arrow.up")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(exportableCount == 0 || viewModel.isGroupingPlayers || isExporting)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.16))
    }

    // MARK: - 导出流程（Task 10）

    /// 先算出计划并弹确认框，用户确认后才选择目录。
    private func requestExport(_ mode: ExportMode) {
        guard let session else { return }
        let all = viewModel.clips.filter { $0.sessionName == session }
        let plan = ExportPlanner.plan(clips: all, mode: mode, sessionName: session)
        guard !plan.files.isEmpty else {
            exportError = "library_export_no_clips".localized
            return
        }
        let missing = all.filter {
            $0.selectionStatus == .keep && !FileManager.default.fileExists(atPath: $0.videoURL.path)
        }
        pendingExport = PendingExport(
            plan: plan,
            pendingCount: all.filter { $0.selectionStatus == .pending }.count,
            excludedCount: all.filter { $0.selectionStatus == .excluded }.count,
            missingClips: missing
        )
    }

    private func chooseExportDirectory(for request: PendingExport) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = "library_export_session".localized
        panel.prompt = "library_export_panel_prompt".localized
        panel.begin { response in
            guard response == .OK, let directory = panel.url else { return }
            let outputFolder = directory.appendingPathComponent(request.plan.sessionName, isDirectory: true)
            let initialState = ExportModalState(
                sessionName: request.plan.sessionName,
                totalFiles: max(1, request.plan.files.count),
                currentFileName: request.plan.files.first?.name ?? ""
            )
            isExporting = true
            exportModal = initialState

            exportTask = Task { @MainActor in
                defer {
                    isExporting = false
                    exportTask = nil
                }
                do {
                    let result = try await ClipManager.shared.export(
                        plan: request.plan,
                        to: directory,
                        onDetail: { detail in
                            Task { @MainActor in
                                guard isExporting,
                                      var state = exportModal,
                                      case .running = state.phase,
                                      !state.isCancelling else { return }
                                state.currentFileIndex = detail.currentFileIndex
                                state.currentFileName = detail.currentFileName
                                state.progress = max(state.progress, min(max(detail.fraction, 0), 1))
                                state.estimatedRemainingSeconds = detail.estimatedRemainingSeconds
                                state.bytesWritten = max(state.bytesWritten, detail.bytesWritten)
                                exportModal = state
                            }
                        },
                        onProgress: { _ in }
                    )
                    exportModal?.progress = 1.0
                    exportModal?.isCancelling = false
                    exportModal?.phase = .done(result: result, outputFolder: outputFolder)
                    NSWorkspace.shared.activateFileViewerSelecting([outputFolder])
                } catch is CancellationError {
                    exportModal = nil
                } catch {
                    if Task.isCancelled {
                        exportModal = nil
                    } else {
                        exportModal?.isCancelling = false
                        exportModal?.phase = .failed(error.localizedDescription)
                    }
                }
            }
        }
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
        .buttonStyle(.desktopHover)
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
            .buttonStyle(.desktopHover)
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
                Text("library_people_empty_title".localized)
                    .font(.title3.bold())
                    .foregroundColor(.white)
                Text("library_people_empty_message".localized)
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
                             ? "library_grouping_other_running".localized(
                                viewModel.groupingDoneCount,
                                viewModel.groupingTotalCount
                             )
                             : "library_grouping_start".localized)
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
                .buttonStyle(.desktopHover)
                .disabled(viewModel.isGroupingPlayers || viewModel.selectedSession == nil)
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
            Text(localization.t("results_people_count", viewModel.playerStats.count))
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
                        Text("library_people_go_review".localized(viewModel.sessionNeedsReviewCount))
                    }
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Color.yellow)
                    .clipShape(Capsule())
                }
                .buttonStyle(.desktopHover)
            }

            Spacer()

            if isMergePeopleMode {
                Text("library_people_merge_hint".localized(selectedMergeGroupIds.count))
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)

                Button(action: {
                    let ordered = viewModel.playerStats
                        .map(\.groupId)
                        .filter { selectedMergeGroupIds.contains($0) }
                    if let target = ordered.first, ordered.count >= 2 {
                        mergeGroups(ordered, into: target)
                    }
                    selectedMergeGroupIds.removeAll()
                    isMergePeopleMode = false
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.merge")
                        Text("library_people_merge_selected".localized(selectedMergeGroupIds.count))
                    }
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(selectedMergeGroupIds.count >= 2 ? Color.neonGreen : Color.white.opacity(0.15))
                    .clipShape(Capsule())
                }
                .buttonStyle(.desktopHover)
                .disabled(selectedMergeGroupIds.count < 2)

                Button("cancel".localized) {
                    selectedMergeGroupIds.removeAll()
                    isMergePeopleMode = false
                }
                .buttonStyle(.desktopHover)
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
                .buttonStyle(.desktopHover)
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
                .buttonStyle(.desktopHover)
                .disabled(viewModel.isGroupingPlayers || viewModel.selectedSession == nil)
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
                if let path = stat.avatarPath, let img = AvatarImageCache.image(atPath: path) {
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
                    Text("library_pending_count".localized(stat.needsReviewCount))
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
                    Text("library_card_goals".localized(stat.count))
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
                        .buttonStyle(.desktopHover)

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
                        .buttonStyle(.desktopHover)
                        // spec：非空球员组不可删除
                        .disabled(stat.count > 0)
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
            mergeGroups([sourceGroupId, stat.groupId], into: stat.groupId)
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
        guard let idx = visibleClips.firstIndex(where: { $0.id == clip.id }) else { return nil }
        return "\(idx + 1) / \(visibleClips.count)"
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
                            assignClip(
                                clip,
                                groupId: target.groupId,
                                groupName: target.displayName,
                                avatarPath: target.avatarPath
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
                        assignClip(clip, groupId: newId, groupName: newId)
                    }
                    if clip.playerGroupId != nil {
                        Button("library_clear_player_assignment".localized, role: .destructive) {
                            clearAssignment(for: clip)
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
                // 识别中禁止通过标题栏菜单改归属，避免压入撤销快照
                .disabled(viewModel.isGroupingCurrentScope)
            }

            Spacer()

            // 排除 / 恢复当前进球按钮（同步快捷键 X）
            let isExcluded = clip.selectionStatus == .excluded
            Button(action: { toggleExclude() }) {
                HStack(spacing: 4) {
                    Image(systemName: isExcluded ? "arrow.uturn.backward" : "xmark.circle")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(isExcluded ? "library_restore_short".localized : "library_exclude_short".localized)
                        .font(.system(size: 11, weight: .medium))
                    InlineKeyCap(text: "X", tone: isExcluded ? .accent : .subtle)
                }
                .foregroundColor(isExcluded ? .brandOrange : .white.opacity(0.8))
                .padding(.horizontal, 7)
                .frame(height: 24)
                .background(isExcluded ? Color.brandOrange.opacity(0.14) : Color.white.opacity(0.07))
                .cornerRadius(5)
            }
            .buttonStyle(.desktopHover)
            .help("library_tips_exclude".localized + " (X)")

            // 极简翻页与序号（合并进标题栏，释放底部视频高度）
            HStack(spacing: 4) {
                Button(action: { stepClip(offset: -1) }) {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.white.opacity(0.8))
                        InlineKeyCap(text: "↑")
                    }
                    .padding(.horizontal, 5)
                    .frame(height: 24)
                    .background(Color.white.opacity(0.07))
                    .cornerRadius(5)
                }
                .buttonStyle(.desktopHover)
                .help("library_prev_clip".localized + " (↑)")

                if let counter = activeClipIndexLabel(for: clip) {
                    Text(counter)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 4)
                }

                Button(action: { stepClip(offset: 1) }) {
                    HStack(spacing: 3) {
                        InlineKeyCap(text: "↓")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.white.opacity(0.8))
                    }
                    .padding(.horizontal, 5)
                    .frame(height: 24)
                    .background(Color.white.opacity(0.07))
                    .cornerRadius(5)
                }
                .buttonStyle(.desktopHover)
                .help("library_next_clip".localized + " (↓)")
            }

            Button(action: {
                NSWorkspace.shared.open(clip.videoURL)
            }) {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.desktopHover)
        }
    }

    private func theaterPlayerPane(totalWidth: CGFloat) -> some View {
        let inspectorWidth = totalWidth < 1280 ? 320 : min(420, max(280, totalWidth * 0.36))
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
                                .buttonStyle(.desktopHover)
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
                        .buttonStyle(.desktopHover)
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
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Divider().background(Color.white.opacity(0.07))

            if inspectorTab == .groups {
                ZStack(alignment: .bottom) {
                    ScrollView(.vertical, showsIndicators: true) {
                        groupsInspectorContent(for: clip)
                            .padding(.bottom, 48)
                    }

                    if !viewModel.isGroupingCurrentScope && viewModel.selectedSession != nil {
                        Button(action: { showAddPlayer = true }) {
                            HStack(spacing: 5) {
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Color.brandOrange)
                                Text("library_add_player".localized)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.92))
                                InlineKeyCap(text: "N")
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(Color(red: 0.14, green: 0.14, blue: 0.16).opacity(0.94))
                            .clipShape(Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
                        }
                        .buttonStyle(.desktopHover)
                        .help("library_add_player".localized + " (N)")
                        .padding(.bottom, 10)
                    }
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
    private func groupsInspectorContent(for clip: HighlightClip) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sourceMissingWarning
            groupQuickFilterRow(for: clip)
            groupingErrorBanner

            if viewModel.isGroupingCurrentScope {
                BasketballBounceProgressView(
                    doneCount: viewModel.groupingDoneCount,
                    totalCount: viewModel.groupingTotalCount,
                    scopeTitle: nil,
                    isCompact: true
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            } else {
                ReviewPlayerSidebar(
                    stats: viewModel.playerStats,
                    selectedGroupId: viewModel.selectedPlayerGroupId,
                    canAdd: viewModel.selectedSession != nil,
                    onSelect: { groupId in
                        viewModel.selectedPlayerGroupId = groupId
                        // 切换球员筛选后 activeClip 可能已不在可见集合，立即落到该组第一球
                        selectInitialClipIfNeeded()
                    },
                    onAssign: { assign(to: $0) },
                    onMerge: { source, target in
                        mergeGroups([source.groupId, target.groupId], into: target.groupId)
                        // 合并后源分组已不存在，筛选切到目标球员，避免停在空列表
                        if viewModel.selectedPlayerGroupId == source.groupId {
                            viewModel.selectedPlayerGroupId = target.groupId
                            selectInitialClipIfNeeded()
                        }
                    },
                    onAdd: { showAddPlayer = true },
                    onShowTips: { showShortcutTips = true },
                    onRename: { stat in
                        renamePlayerDraft = stat.displayName
                        renamingPlayerGroupId = stat.groupId
                    },
                    onChangeAvatar: { stat in
                        avatarPickerGroupId = stat.groupId
                    },
                    onDelete: { stat in
                        deletingPlayerGroup = stat
                    }
                )
            }
        }
        .padding(10)
    }

    @ViewBuilder
    private var groupingErrorBanner: some View {
        if let err = viewModel.visibleGroupingErrorMessage {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.brandRed)
                Text(err)
                    .font(.system(size: 10.5))
                    .foregroundColor(.brandRed)
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
        .buttonStyle(.desktopHover)
    }

    /// 仅保留必要的源视频缺失提示；片段信息/证据已由顶部标题与胶片条呈现。
    @ViewBuilder
    private var sourceMissingWarning: some View {
        if activeSourceMissing {
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9))
                Text("library_source_missing".localized)
                    .font(.system(size: 10))
            }
            .foregroundStyle(Color.brandOrange)
        }
    }

    private var activeSourceMissing: Bool {
        isActiveSourceMissing
    }

    @ViewBuilder
    private func groupQuickFilterRow(for clip: HighlightClip) -> some View {
        HStack(spacing: 6) {
            allGroupFilterChip
            if viewModel.sessionNeedsReviewCount > 0 {
                reviewGroupFilterChip
            }
            Spacer(minLength: 4)
            regroupShootersButton
        }
    }

    private var hasGroupedCurrentSession: Bool {
        if !viewModel.playerStats.isEmpty { return true }
        guard let session = viewModel.selectedSession else { return false }
        return ClipManager.shared.groupingMeta(for: session).lastGroupedAt != nil
    }

    private var regroupShootersButton: some View {
        let hasGrouped = hasGroupedCurrentSession
        let buttonTitle = hasGrouped
            ? (localization.isChinese ? "重新分组" : "Regroup")
            : (localization.isChinese ? "进球分组" : "Group Scorers")
        return Button(action: {
            if !hasGrouped {
                viewModel.runPlayerGroupingForCurrentScope()
            } else {
                showRegroupConfirm = true
            }
        }) {
            HStack(spacing: 4) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.brandOrange)
                Text(buttonTitle)
                    .font(.system(size: 11, weight: .medium))
                InlineKeyCap(text: "⌘R", tone: .accent)
            }
        }
        .buttonStyle(.app(.tinted, size: .compact))
        .keyboardShortcut("r", modifiers: .command)
        .disabled(viewModel.isGroupingPlayers || viewModel.selectedSession == nil)
        .help("\(buttonTitle) (⌘R)")
    }

    /// 全部/球员待确认 是二选一的筛选：选中项实心高亮，未选中项只留描边。
    private var allGroupFilterChip: some View {
        let isActive = viewModel.selectedPlayerGroupId == nil && !viewModel.showNeedsReviewOnly
        return Button(action: {
            viewModel.selectedPlayerGroupId = nil
            viewModel.showNeedsReviewOnly = false
            selectInitialClipIfNeeded()
        }) {
            Text(localization.t("results_group_all"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(isActive ? .white : .secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(isActive ? Color.brandOrange : Color.clear)
                .clipShape(Capsule())
                .overlay(
                    Capsule().stroke(
                        isActive ? Color.brandOrange : Color.white.opacity(0.12),
                        lineWidth: 1
                    )
                )
        }
        .buttonStyle(.desktopHover)
    }

    private var reviewGroupFilterChip: some View {
        let isActive = viewModel.showNeedsReviewOnly
        return Button(action: {
            viewModel.selectedPlayerGroupId = nil
            viewModel.showNeedsReviewOnly.toggle()
            selectInitialClipIfNeeded()
        }) {
            Text(localization.t("results_group_review", viewModel.sessionNeedsReviewCount))
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(isActive ? .black : .yellow.opacity(0.9))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(isActive ? Color.yellow : Color.clear)
                .clipShape(Capsule())
                .overlay(
                    Capsule().stroke(
                        isActive ? Color.clear : Color.yellow.opacity(0.35),
                        lineWidth: 1
                    )
                )
        }
        .buttonStyle(.desktopHover)
    }

    // MARK: - 底部自适应缩略图网格

    private func clipFilmstripPane(gridHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button(action: toggleSelectAll) {
                    HStack(spacing: 5) {
                        Text(allFilteredSelected ? localization.t("results_deselect_all") : localization.t("results_select_all"))
                        InlineKeyCap(text: "⌘A")
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(6)
                }
                .buttonStyle(.desktopHover)
                .keyboardShortcut("a", modifiers: .command)

                if !selectedClipIDs.isEmpty && !viewModel.playerStats.isEmpty {
                    Menu {
                        ForEach(viewModel.playerStats) { target in
                            Button("\(target.displayName) (\(target.count))") {
                                assignClips(
                                    selectedClipsForAssignment,
                                    groupId: target.groupId,
                                    groupName: target.displayName,
                                    avatarPath: target.avatarPath
                                )
                                selectedClipIDs.removeAll()
                            }
                        }
                        Divider()
                        Button(localization.t("results_group_new")) {
                            let newId = "Player_\(viewModel.playerStats.count + 1)"
                            assignClips(selectedClipsForAssignment, groupId: newId, groupName: newId)
                            selectedClipIDs.removeAll()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "person.badge.plus")
                            Text(localization.t("results_group_batch_assign", selectedClipsForAssignment.count))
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
                            InlineKeyCap(text: "⌘⌫")
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.brandRed)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.brandRed.opacity(0.14))
                        .cornerRadius(6)
                    }
                    .buttonStyle(.desktopHover)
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
                .buttonStyle(.desktopHover)

                Button(action: {
                    player.pause()
                    showMergeSheet = true
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: "film.stack.fill")
                        Text(selectedClipsForMerge.isEmpty
                             ? localization.t("results_merge_all", mergeCandidates.count)
                             : localization.t("results_merge_selected", selectedClipsForMerge.count))
                        InlineKeyCap(text: "⌘E", tone: .onGradient)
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
                .buttonStyle(.desktopHover)
                .keyboardShortcut("e", modifiers: .command)
                .disabled(mergeCandidates.isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.top, 9)
            .padding(.bottom, 2)

            ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                if visibleClips.isEmpty {
                    Button("library_empty_filter".localized) { clipFilter = .all }
                        .buttonStyle(.desktopHover)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.brandOrange)
                        .frame(maxWidth: .infinity, minHeight: 72)
                } else {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 156, maximum: 196), spacing: 10)],
                        spacing: 10
                    ) {
                        ForEach(visibleClips) { clip in
                            HighlightClipCard(
                                clip: clip,
                                isActive: activeClip?.id == clip.id,
                                isSelected: selectedClipIDs.contains(clip.id),
                                isCompact: true,
                                hasAnySelection: !selectedClipIDs.isEmpty,
                                hidePlayerBadge: viewModel.selectedPlayerGroupId != nil,
                                onPlay: { selectAndPlay(clip, scrollToClip: true) },
                                onToggleSelect: { toggleSelection(clip) },
                                onDelete: { deleteAndAdvance(clip) }
                            )
                            .id(clip.id)
                            .nativeContextMenu { clipContextMenuEntries(for: clip) }
                            .onAppear {
                                // 只对进入可视区的卡片按需加载；滚出可视区不补请求。
                                if clip.thumbnail == nil {
                                    ClipManager.shared.requestThumbnail(for: clip)
                                }
                                if clip.duration == 0 {
                                    ClipManager.shared.requestDuration(for: clip)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                }
            }
            .frame(height: gridHeight)
            .background(Color.black.opacity(0.12))
            .onChange(of: clipScrollRequest) { _, request in
                guard let request else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(request.id, anchor: .center)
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
        .buttonStyle(.desktopHover)
    }
    
    // MARK: - 交互逻辑
    
    private var allFilteredSelected: Bool {
        !visibleClips.isEmpty && visibleClips.allSatisfy { selectedClipIDs.contains($0.id) }
    }

    private func toggleSelectAll() {
        if allFilteredSelected {
            for clip in visibleClips { selectedClipIDs.remove(clip.id) }
        } else {
            for clip in visibleClips { selectedClipIDs.insert(clip.id) }
        }
    }
    
    private func toggleSelection(_ clip: HighlightClip) {
        if selectedClipIDs.contains(clip.id) {
            selectedClipIDs.remove(clip.id)
        } else {
            selectedClipIDs.insert(clip.id)
        }
    }

    private func refreshRetrimAvailability() async {
        guard let clip = activeClip,
              let sourcePath = clip.sourceVideoURL?.path else {
            canRetrimActiveClip = false
            isActiveSourceMissing = false
            return
        }
        let exists = await Task.detached(priority: .userInitiated) {
            FileManager.default.fileExists(atPath: sourcePath)
        }.value
        guard !Task.isCancelled else { return }
        canRetrimActiveClip = exists && clip.goalTimestamp != nil
        isActiveSourceMissing = !exists
    }

    /// 从精彩库首层进入时应用指定场次；同一次进入只应用一次，旧入口（session == nil）为 no-op。
    private func applyEntrySessionIfNeeded() {
        guard let session, appliedEntrySession != session else { return }
        appliedEntrySession = session
        viewModel.selectedSession = session
        // 进球人分组由用户在右侧栏手动点击「进球分组」触发，进入场次时不自动执行
        // 审核台只用 theater 布局；人物墙是旧入口，进入场次时强制关掉
        viewModel.isPeopleWallActive = false
    }

    private func selectInitialClipIfNeeded() {
        guard !visibleClips.isEmpty else {
            activeClip = nil
            player.pause()
            return
        }
        if let current = activeClip,
           let refreshed = visibleClips.first(where: { $0.id == current.id }) {
            if refreshed != current {
                activeClip = refreshed
            }
            return
        }
        selectAndPlay(visibleClips[0], autoPlay: false)
    }

    private func selectAndPlay(_ clip: HighlightClip, autoPlay: Bool = true, scrollToClip: Bool = false) {
        activeClip = clip
        if scrollToClip {
            clipScrollToken &+= 1
            clipScrollRequest = ClipScrollRequest(id: clip.id, token: clipScrollToken)
        }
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
                .buttonStyle(.desktopHover)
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
            .buttonStyle(.desktopHover)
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
            .buttonStyle(.desktopHover)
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
              let idx = visibleClips.firstIndex(where: { $0.id == current.id }) else {
            return
        }
        let nextIdx = idx + offset
        if nextIdx >= 0 && nextIdx < visibleClips.count {
            selectAndPlay(visibleClips[nextIdx], scrollToClip: true)
        }
    }

    // MARK: - 审核台键盘、撤销与播放偏好

    /// 输入框聚焦时让出快捷键，避免重命名/新建球员时数字键触发分配。
    private func handleKey(_ action: () -> Void) -> KeyPress.Result {
        guard !isTextInputFocused, !showAddPlayer, !showNewTagSheet else { return .ignored }
        action()
        return .handled
    }

    // MARK: - 片段卡片右键菜单（分配球员 + 跨视频全局标签）

    private func contextActionTargets(for clip: HighlightClip) -> [HighlightClip] {
        if selectedClipIDs.contains(clip.id) && selectedClipIDs.count > 1 {
            let selected = visibleClips.filter { selectedClipIDs.contains($0.id) }
            if !selected.isEmpty { return selected }
        }
        return [clip]
    }

    private func clipContextMenuEntries(for clip: HighlightClip) -> [ClipContextMenuEntry] {
        let targets = contextActionTargets(for: clip)
        let batchSuffix = targets.count > 1 ? "library_batch_suffix".localized(targets.count) : ""
        let headerTitle = targets.count > 1 ? "library_selected_clips_count".localized(targets.count) : clip.title
        let accentNS = NSColor(Color.brandOrange)

        var playerItems: [ClipContextMenuEntry] = []
        if viewModel.playerStats.isEmpty {
            playerItems.append(.item("library_no_players_yet".localized, enabled: false) {})
        } else {
            for (index, stat) in viewModel.playerStats.enumerated() {
                let isAllAssigned = targets.allSatisfy { $0.playerGroupId == stat.groupId }
                let displayNum = stat.slot ?? index
                playerItems.append(.item(
                    stat.displayName,
                    subtitle: "library_player_goal_count".localized(stat.count),
                    icon: .billiardBall(displayNum),
                    checked: isAllAssigned,
                    enabled: !viewModel.isGroupingCurrentScope
                ) {
                    assignClips(
                        targets,
                        groupId: stat.groupId,
                        groupName: stat.displayName,
                        avatarPath: stat.avatarPath
                    )
                })
            }
        }
        playerItems.append(.separator)
        playerItems.append(.item(
            "library_add_player".localized,
            icon: .symbol("person.badge.plus", color: accentNS)
        ) {
            showAddPlayer = true
        })
        if targets.contains(where: { $0.playerGroupId != nil }) {
            playerItems.append(.item(
                "library_clear_player_assignment".localized,
                icon: .symbol("person.fill.xmark"),
                enabled: !viewModel.isGroupingCurrentScope
            ) {
                guard !viewModel.isGroupingCurrentScope else { return }
                undoStack.push(.batchAssignment(before: targets.map { snapshot(of: $0, slot: currentSlot(for: $0)) }))
                ClipManager.shared.assignPlayerGroup(for: targets, groupId: nil, groupName: nil, source: .auto)
            })
        }

        var tagItems: [ClipContextMenuEntry] = tagStore.tags.map { tag in
            let isAllTagged = targets.allSatisfy { $0.tags.contains(tag) }
            let dotColor = NSColor(GlobalTagStore.color(for: tag))
            return .item(tag, icon: .colorDot(dotColor), checked: isAllTagged) {
                ClipManager.shared.toggleTag(tag, for: targets)
            }
        }
        tagItems.append(.separator)
        tagItems.append(.item(
            "library_new_global_tag_menu".localized,
            icon: .symbol("plus.circle.fill", color: accentNS)
        ) {
            tagTargetClips = targets
            newTagDraft = ""
            showNewTagSheet = true
        })

        return [
            .header(headerTitle),
            .submenu("library_assign_to_player_menu".localized(batchSuffix), icon: .symbol("person.2.fill", color: accentNS), children: playerItems),
            .submenu("library_add_tag_menu".localized(batchSuffix), icon: .symbol("tag.fill", color: accentNS), children: tagItems),
            .separator,
            .item(
                clip.selectionStatus == .excluded ? "library_restore_clip".localized : "library_exclude_clip".localized,
                icon: .symbol(clip.selectionStatus == .excluded ? "arrow.uturn.backward.circle" : "eye.slash")
            ) {
                if activeClip?.id != clip.id {
                    selectAndPlay(clip, scrollToClip: true)
                }
                toggleExclude()
            },
            .item("merge_reveal_finder".localized, icon: .symbol("folder")) {
                NSWorkspace.shared.activateFileViewerSelecting([clip.videoURL])
            },
            .separator,
            .item("library_delete_clip".localized, icon: .symbol("trash"), destructive: true) {
                deleteAndAdvance(clip)
            }
        ]
    }

    private var newGlobalTagSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("library_new_global_tag_title".localized, systemImage: "tag.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
                Text("library_new_global_tag_scope".localized)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }

            TextField("library_new_global_tag_placeholder".localized, text: $newTagDraft)
                .textFieldStyle(.roundedBorder)
                .onSubmit { commitNewGlobalTag() }

            if !tagStore.tags.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("library_existing_global_tags".localized)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(tagStore.tags, id: \.self) { tag in
                                let tagColor = GlobalTagStore.color(for: tag)
                                Button {
                                    ClipManager.shared.addTag(tag, for: tagTargetClips)
                                    showNewTagSheet = false
                                } label: {
                                    Text(tag)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(tagColor)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(tagColor.opacity(0.14))
                                        .clipShape(Capsule())
                                        .overlay(
                                            Capsule().stroke(tagColor.opacity(0.35), lineWidth: 1)
                                        )
                                }
                                .buttonStyle(.desktopHover)
                            }
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Button("cancel".localized) {
                    showNewTagSheet = false
                }
                .buttonStyle(.app(.secondary, size: .compact))

                Button("library_create_and_apply".localized) {
                    commitNewGlobalTag()
                }
                .buttonStyle(.app(.primary, size: .compact))
                .disabled(newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 360)
        .background(Color.panelBg)
    }

    private func commitNewGlobalTag() {
        guard let created = tagStore.addTag(newTagDraft) else { return }
        ClipManager.shared.addTag(created, for: tagTargetClips)
        newTagDraft = ""
        showNewTagSheet = false
    }

    private func togglePlayback() {
        if player.timeControlStatus == .playing {
            player.pause()
        } else {
            player.play()
        }
    }

    private func seek(by seconds: Double) {
        guard let item = player.currentItem else { return }
        let durationSeconds = item.duration.seconds
        let maxSeconds = durationSeconds.isFinite ? durationSeconds : player.currentTime().seconds + max(0, seconds)
        let targetSeconds = min(max(player.currentTime().seconds + seconds, 0), maxSeconds)
        let target = CMTime(seconds: targetSeconds, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func snapshot(of clip: HighlightClip, slot: Int?) -> AssignmentSnapshot {
        AssignmentSnapshot(
            clipId: clip.id,
            groupId: clip.playerGroupId,
            groupName: clip.playerGroupName,
            avatarPath: clip.playerAvatarPath,
            needsReview: clip.playerNeedsReview,
            slot: slot,
            source: clip.playerAssignmentSource
        )
    }

    private func currentSlot(for clip: HighlightClip) -> Int? {
        viewModel.playerStats.first { $0.groupId == clip.playerGroupId }?.slot
    }

    private func assignToSlot(_ number: Int) {
        guard (0...9).contains(number),
              let stat = viewModel.playerStats.first(where: { $0.slot == number }) else { return }
        assign(to: stat.groupId)
    }

    private func assign(to groupId: String) {
        // 识别中禁用数字键/侧栏分配，避免与识别结果写回竞争
        guard !viewModel.isGroupingCurrentScope,
              let clip = activeClip,
              let stat = viewModel.playerStats.first(where: { $0.groupId == groupId }) else { return }
        assignClip(
            clip,
            groupId: stat.groupId,
            groupName: stat.displayName,
            avatarPath: stat.avatarPath
        )
    }

    private func clearAssignment() {
        // 识别中禁用清除键（-），避免压入与识别结果冲突的撤销快照
        guard !viewModel.isGroupingCurrentScope, let clip = activeClip else { return }
        clearAssignment(for: clip)
    }

    private func clearAssignment(for clip: HighlightClip) {
        guard !viewModel.isGroupingCurrentScope, clip.playerGroupId != nil else { return }
        undoStack.push(.assignment(before: snapshot(of: clip, slot: currentSlot(for: clip))))
        ClipManager.shared.assignPlayerGroup(
            for: clip,
            groupId: nil,
            groupName: nil,
            avatarPath: nil,
            source: .auto
        )
    }

    /// 单条分配统一入口：先压入快照再写回，鼠标菜单/按键/侧栏都走这里。
    private func assignClip(
        _ clip: HighlightClip,
        groupId: String,
        groupName: String,
        avatarPath: String? = nil
    ) {
        guard !viewModel.isGroupingCurrentScope else { return }
        undoStack.push(.assignment(before: snapshot(of: clip, slot: currentSlot(for: clip))))
        ClipManager.shared.assignPlayerGroup(
            for: clip,
            groupId: groupId,
            groupName: groupName,
            avatarPath: avatarPath,
            source: .manual
        )
    }

    /// 批量分配统一入口：一次压入全部快照，撤销时逐条还原。
    private func assignClips(
        _ clips: [HighlightClip],
        groupId: String,
        groupName: String,
        avatarPath: String? = nil
    ) {
        guard !viewModel.isGroupingCurrentScope, !clips.isEmpty else { return }
        undoStack.push(.batchAssignment(before: clips.map { snapshot(of: $0, slot: currentSlot(for: $0)) }))
        ClipManager.shared.assignPlayerGroup(
            for: clips,
            groupId: groupId,
            groupName: groupName,
            avatarPath: avatarPath,
            source: .manual
        )
    }

    private func mergeIntoTargetSlot(_ number: Int) {
        defer { mergeSourceGroupId = nil }
        guard !viewModel.isGroupingCurrentScope,
              let source = mergeSourceGroupId,
              let target = viewModel.playerStats.first(where: { $0.slot == number }),
              target.groupId != source else { return }
        mergeGroups([source, target.groupId], into: target.groupId)
        if viewModel.selectedPlayerGroupId == source {
            viewModel.selectedPlayerGroupId = target.groupId
            selectInitialClipIfNeeded()
        }
    }

    /// 合并入口统一在此存快照；记录的场次必须与实际合并使用的场次是同一个表达式。
    private func mergeGroups(_ groupIds: [String], into target: String) {
        if let mergeSession = viewModel.selectedSession {
            let affected = viewModel.clips.filter {
                $0.sessionName == mergeSession && groupIds.contains($0.playerGroupId ?? "")
            }
            let meta = ClipManager.shared.groupingMeta(for: mergeSession)
            let slots = meta.slots
            let removedManual = meta.manualGroups.filter {
                groupIds.contains($0.groupId) && $0.groupId != target
            }
            undoStack.push(.merge(
                session: mergeSession,
                snapshot: affected.map { snapshot(of: $0, slot: slots[$0.playerGroupId ?? ""]) },
                removedManualGroups: removedManual,
                previousSlots: slots
            ))
        }
        ClipManager.shared.mergeMultiplePlayerGroups(
            inSession: viewModel.selectedSession,
            groupIds: groupIds,
            into: target
        )
    }

    private func toggleExclude() {
        guard let clip = activeClip else { return }
        let from = clip.selectionStatus
        let to: ClipSelectionStatus
        if from == .excluded {
            to = clip.selectionStatusBeforeExclusion
                ?? (clip.verdict == .ambiguous ? .pending : .keep)
        } else {
            to = .excluded
        }
        let beforeExclusion = to == .excluded ? from : nil
        undoStack.push(.selection(
            clipId: clip.id,
            from: from,
            to: to,
            beforeExclusion: beforeExclusion
        ))
        ClipManager.shared.setSelectionStatus(to, for: clip, before: beforeExclusion)
    }

    private func confirmPending() {
        guard let clip = activeClip else { return }
        if clip.selectionStatus == .pending {
            undoStack.push(.selection(clipId: clip.id, from: .pending, to: .keep, beforeExclusion: nil))
            ClipManager.shared.setSelectionStatus(.keep, for: clip, before: nil)
        } else if !viewModel.isGroupingCurrentScope, clip.playerNeedsReview, clip.playerGroupId != nil {
            undoStack.push(.assignment(before: snapshot(of: clip, slot: currentSlot(for: clip))))
            ClipManager.shared.confirmPlayerGroup(for: clip)
            stepClip(offset: 1)
        }
    }

    /// 优先取片段自身场次，旧入口全量场次下也能定位到正确场次。
    private func clipSession(for clipId: UUID) -> String? {
        ClipManager.shared.clips.first(where: { $0.id == clipId })?.sessionName
            ?? session
            ?? viewModel.selectedSession
    }

    private func undoLastAction() {
        // 识别进行中禁止撤销，避免与识别写回竞争或消费旧快照
        guard !viewModel.isGroupingCurrentScope, let action = undoStack.undo() else { return }
        // 只有「仅改动 SessionGroupingMeta」的操作需要显式刷新派生状态；
        // 改了 clips 的操作会自动发布，此时同步刷新反而会用旧 clips 重建并污染槽位。
        var needsDerivedRefresh = false
        switch action {
        case .selection(let id, let from, _, let beforeExclusion):
            guard let clip = viewModel.clips.first(where: { $0.id == id }) else { return }
            ClipManager.shared.setSelectionStatus(from, for: clip, before: beforeExclusion)
        case .assignment(let before):
            guard let undoSession = clipSession(for: before.clipId) else { return }
            ClipManager.shared.restoreAssignment(before, inSession: undoSession)
            // 撤销分配后回收新自动组残留的槽位（手动组不清理）
            ClipManager.shared.pruneEmptyAutoSlots(inSession: undoSession)
        case .batchAssignment(let before):
            guard let undoSession = before.compactMap({ clipSession(for: $0.clipId) }).first else { return }
            for snapshot in before {
                ClipManager.shared.restoreAssignment(snapshot, inSession: undoSession)
            }
            // 整批还原完成后只清理一次，避免先还原的片段槽位被提前回收
            ClipManager.shared.pruneEmptyAutoSlots(inSession: undoSession)
        case .merge(let mergeSession, let snapshot, let removedManualGroups, let previousSlots):
            needsDerivedRefresh = snapshot.isEmpty
            ClipManager.shared.restoreMerge(
                snapshot: snapshot,
                removedManualGroups: removedManualGroups,
                previousSlots: previousSlots,
                inSession: mergeSession
            )
        case .addPlayer(let addSession, let groupId, let previousAssignment):
            // 只删手动组，不把组内片段标成待确认；创建时若分配过片段，整条还原
            needsDerivedRefresh = previousAssignment == nil
            ClipManager.shared.removeManualPlayerGroup(inSession: addSession, groupId: groupId)
            if let previousAssignment {
                ClipManager.shared.restoreAssignment(previousAssignment, inSession: addSession)
            }
        case .deletePlayer(let deleteSession, let group, let before):
            needsDerivedRefresh = true
            if let group {
                ClipManager.shared.restoreManualPlayer(inSession: deleteSession, group: group)
            }
            for snapshot in before {
                ClipManager.shared.restoreAssignment(snapshot, inSession: deleteSession)
            }
        }
        if needsDerivedRefresh {
            viewModel.refreshGroupingDerivedState()
        }
        undoToast = "library_undo_done".localized
    }

    private func restoreLastClipIfPossible() {
        guard activeClip == nil,
              let raw = UserDefaults.standard.string(forKey: lastClipKey) else { return }
        // 旧版本保存的是 UUID，匹配不到时自然回退到默认首条
        let clip = visibleClips.first {
            $0.videoURL.standardizedFileURL.path == raw
        }
        guard let clip else { return }
        selectAndPlay(clip, autoPlay: false)
    }

    private func createManualPlayer(name: String, avatarURL: URL?, assignCurrent: Bool) {
        guard let session = viewModel.selectedSession else { return }
        let clip = assignCurrent ? activeClip : nil
        let previousAssignment = clip.map { snapshot(of: $0, slot: currentSlot(for: $0)) }
        guard let group = ClipManager.shared.createManualPlayer(
            inSession: session,
            name: name,
            avatarSourceURL: avatarURL,
            assignClip: clip
        ) else { return }
        undoStack.push(.addPlayer(session: session, groupId: group.groupId, previousAssignment: previousAssignment))
        // 未分配片段时只有 meta 变化，需要显式刷新；分配了片段则等 clips 发布后自动重建
        if clip == nil {
            viewModel.refreshGroupingDerivedState()
        }
    }

    private func deleteAndAdvance(_ clip: HighlightClip) {
        let list = visibleClips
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
            selectAndPlay(next, autoPlay: true, scrollToClip: true)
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
                selectAndPlay(next, autoPlay: true, scrollToClip: true)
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
                         ? "library_grouping_loading_model".localized
                         : "library_grouping_progress".localized(doneCount, totalCount))
                        .font(.system(size: isCompact ? 11.5 : 13.5, weight: .semibold))
                        .foregroundColor(.white)

                    if doneCount > 0 {
                        Text(percentText)
                            .font(.system(size: isCompact ? 11 : 12.5, weight: .bold, design: .monospaced))
                            .foregroundColor(.brandOrange)
                    }
                }

                if !isCompact {
                    Text(scopeTitle.map { "library_grouping_scope_running".localized($0) }
                         ?? "library_grouping_offline_running".localized)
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
                    // 勾选圈与删除按钮常驻视图树，只用透明度/命中开关切换，
                    // 避免滚动经过卡片时反复增删子视图造成布局抖动。
                    HStack {
                        Button(action: onToggleSelect) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(isSelected ? .neonGreen : .white.opacity(0.85))
                                .padding(3)
                                .background(Color.black.opacity(0.45))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.desktopHover)
                        .opacity(isHovering || isSelected || hasAnySelection ? 1 : 0)
                        .allowsHitTesting(isHovering || isSelected || hasAnySelection)

                        Spacer()

                        Button(action: onDelete) {
                            Image(systemName: "trash.fill")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(.white)
                                .padding(5)
                                .background(Color.brandRed.opacity(0.85))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.desktopHover)
                        .opacity(isHovering ? 1 : 0)
                        .allowsHitTesting(isHovering)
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
                .overlay(alignment: .bottomTrailing) {
                    if clip.selectionStatus == .pending {
                        Text("library_clip_pending".localized)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.brandOrange.opacity(0.18))
                            .foregroundStyle(Color.brandOrange)
                            .clipShape(Capsule())
                            .padding(5)
                    } else if clip.selectionStatus == .excluded {
                        Text("library_clip_excluded".localized)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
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

                if !clip.tags.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(Array(clip.tags.prefix(3)), id: \.self) { tag in
                            let tagColor = GlobalTagStore.color(for: tag)
                            Text(tag)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(tagColor)
                                .lineLimit(1)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(tagColor.opacity(0.14))
                                .clipShape(Capsule())
                        }
                        if clip.tags.count > 3 {
                            Text("+\(clip.tags.count - 3)")
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    }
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
        .opacity(clip.selectionStatus == .excluded ? 0.55 : 1)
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
                    .buttonStyle(.desktopHover)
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
                            .buttonStyle(.desktopHover)
                            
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
                            .buttonStyle(.desktopHover)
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
                .buttonStyle(.desktopHover)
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
                    .buttonStyle(.desktopHover)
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

// MARK: - 场次导出进度弹框

private struct SessionExportProgressModal: View {
    enum Phase {
        case running
        case done(result: ClipManager.ExportResult, outputFolder: URL)
        case failed(String)
    }

    let sessionName: String
    let totalFiles: Int
    let startedAt: Date
    let currentFileIndex: Int
    let currentFileName: String
    let progress: Double
    let estimatedRemainingSeconds: TimeInterval?
    let bytesWritten: Int64
    let isCancelling: Bool
    let phase: Phase
    let onCancel: () -> Void
    let onRevealInFinder: (URL) -> Void
    let onClose: () -> Void

    private var clampedProgress: Double {
        min(max(progress, 0), 1)
    }

    private var titleText: String {
        switch phase {
        case .running:
            return "library_exporting_title".localized
        case .done:
            return "library_export_done_title".localized
        case .failed:
            return "library_export_failed_title".localized
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.brandOrange)
                VStack(alignment: .leading, spacing: 1) {
                    Text(titleText)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                    if !sessionName.isEmpty {
                        Text(sessionName)
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if case .running = phase {
                    EmptyView()
                } else {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.secondary)
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.06))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.desktopHover)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)

            Divider().background(Color.white.opacity(0.08))

            VStack(spacing: 14) {
                switch phase {
                case .running:
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.brandOrange)
                            Text(statusText)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.white.opacity(0.92))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                        }

                        ProgressView(value: clampedProgress, total: 1.0)
                            .tint(.brandOrange)

                        HStack {
                            Text("\(min(currentFileIndex + 1, totalFiles)) / \(totalFiles)")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                            Spacer()
                            Text("\(Int((clampedProgress * 100).rounded()))%")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.brandOrange)
                                .monospacedDigit()
                        }

                        TimelineView(.periodic(from: startedAt, by: 1.0)) { context in
                            let elapsed = max(0, context.date.timeIntervalSince(startedAt))
                            HStack(spacing: 8) {
                                Text(timeSummaryText(elapsed: elapsed))
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                                    .monospacedDigit()
                                Spacer()
                                if bytesWritten > 0 {
                                    Text("library_export_written".localized(Self.formatBytes(bytesWritten)))
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                        .monospacedDigit()
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)

                case let .done(result, outputFolder):
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 40))
                            .foregroundColor(.neonGreen)
                        Text(result.summary)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                        Text(outputFolder.path)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)

                case let .failed(message):
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 36))
                            .foregroundColor(.brandRed)
                        Text(message)
                            .font(.system(size: 13))
                            .foregroundColor(.white.opacity(0.9))
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
            }
            .padding(22)

            HStack(spacing: 12) {
                switch phase {
                case .running:
                    Button(action: onCancel) {
                        Text(isCancelling ? "library_export_cancelling".localized : "cancel".localized)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(Color.white.opacity(0.08))
                            .cornerRadius(9)
                    }
                    .buttonStyle(.desktopHover)
                    .disabled(isCancelling)

                case let .done(_, outputFolder):
                    Button(action: onClose) {
                        Text("done".localized)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(Color.white.opacity(0.08))
                            .cornerRadius(9)
                    }
                    .buttonStyle(.desktopHover)

                    Button(action: { onRevealInFinder(outputFolder) }) {
                        Label("merge_reveal_finder".localized, systemImage: "folder.fill")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(Color.brandOrange)
                            .cornerRadius(9)
                    }
                    .buttonStyle(.desktopHover)

                case .failed:
                    Button(action: onClose) {
                        Text("ok".localized)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(Color.white.opacity(0.08))
                            .cornerRadius(9)
                    }
                    .buttonStyle(.desktopHover)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .background(Color.black.opacity(0.25))
        }
        .frame(width: 440)
        .background(Color.darkBg)
        .cornerRadius(16)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.55), radius: 24)
    }

    private var statusText: String {
        if isCancelling {
            return "library_export_cancelling".localized
        }
        guard !currentFileName.isEmpty else {
            return "library_exporting_preparing".localized
        }
        return "library_exporting_file".localized(
            min(currentFileIndex + 1, totalFiles),
            totalFiles,
            currentFileName
        )
    }

    private func timeSummaryText(elapsed: TimeInterval) -> String {
        let elapsedPart = "library_export_elapsed".localized(Self.formatDuration(elapsed))
        if let eta = estimatedRemainingSeconds, eta.isFinite {
            let etaPart = "library_export_eta".localized(Self.formatDuration(eta))
            return "\(elapsedPart) · \(etaPart)"
        }
        return "\(elapsedPart) · \("library_export_eta_calc".localized)"
    }

    private static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    private static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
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
