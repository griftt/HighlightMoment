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
    @StateObject private var viewModel = ResultsViewModel()
    
    @State private var selectedSession: String? = nil
    @State private var activeClip: HighlightClip? = nil
    @State private var selectedClipIDs: Set<UUID> = []
    @State private var player: AVPlayer = AVPlayer()
    @State private var showMergeSheet: Bool = false
    @State private var showBatchDeleteConfirm: Bool = false
    @State private var isWideLayout: Bool = true
    @State private var playerPaneWidth: CGFloat = 400
    @State private var retrimLeadSeconds: Double = 4.0
    @State private var retrimTrailSeconds: Double = 2.0
    @State private var isRetrimming: Bool = false
    @State private var showRetrimDoneToast: Bool = false
    @State private var retrimErrorText: String? = nil
    
    private var sessionStats: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for clip in viewModel.clips {
            if counts[clip.sessionName] == nil {
                order.append(clip.sessionName)
            }
            counts[clip.sessionName, default: 0] += 1
        }
        return order.map { ($0, counts[$0] ?? 0) }
    }
    
    private var filteredClips: [HighlightClip] {
        guard let session = selectedSession else { return viewModel.clips }
        return viewModel.clips.filter { $0.sessionName == session }
    }
    
    private var selectedClipsForMerge: [HighlightClip] {
        filteredClips.filter { selectedClipIDs.contains($0.id) }
    }

    /// 批量删除作用于「所有已勾选切片」，不受当前场次筛选限制
    private var selectedClipsForDeletion: [HighlightClip] {
        viewModel.clips.filter { selectedClipIDs.contains($0.id) }
    }
    
    var body: some View {
        ZStack {
            if viewModel.clips.isEmpty {
                emptyView
            } else {
                VStack(spacing: 0) {
                    toolbarSection
                    
                    Divider().background(Color.white.opacity(0.08))
                    
                    // 分屏筛片工作区：左内嵌播放器（快速看片/删废片），右切片网格
                    // 使用 onGeometryChange 替代 GeometryReader 条件重建，避免 macOS 15 缩放窗口时触发 ScrollView 约束重入崩溃
                    HStack(spacing: 0) {
                        if isWideLayout {
                            screeningPlayerPane
                                .frame(width: playerPaneWidth)

                            Divider().background(Color.white.opacity(0.08))
                        }

                        clipGridPane
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.width
                    } action: { newWidth in
                        let shouldShowPlayer = newWidth >= 760
                        let nextPlayerWidth = min(max(newWidth * 0.44, 340), 480)
                        if isWideLayout != shouldShowPlayer {
                            isWideLayout = shouldShowPlayer
                            if !shouldShowPlayer {
                                player.pause()
                            }
                        }
                        if abs(playerPaneWidth - nextPlayerWidth) > 1 {
                            playerPaneWidth = nextPlayerWidth
                        }
                    }
                }
            }
            
            if showMergeSheet {
                Color.black.opacity(0.55)
                    .ignoresSafeArea()
                
                MergeClipsSheet(
                    clips: selectedClipsForMerge.isEmpty ? filteredClips : selectedClipsForMerge,
                    sessionLabel: selectedSession,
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
        .onAppear {
            viewModel.loadClips()
            selectInitialClipIfNeeded()
        }
        .onChange(of: viewModel.clips) { _ in
            selectInitialClipIfNeeded()
        }
        .onDisappear {
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
    }

    // MARK: - 顶部工具栏（场次筛选 + 勾选与一键合并）

    private var toolbarSection: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                // 场次筛选胶囊
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        sessionPill(title: localization.t("results_all_sessions", viewModel.clips.count), isSelected: selectedSession == nil) {
                            selectedSession = nil
                            selectInitialClipIfNeeded()
                        }
                        ForEach(sessionStats, id: \.name) { stat in
                            sessionPill(title: "\(stat.name) (\(stat.count))", isSelected: selectedSession == stat.name) {
                                selectedSession = stat.name
                                selectInitialClipIfNeeded()
                            }
                        }
                    }
                }
                
                Spacer(minLength: 8)
                
                // 全选/取消全选
                Button(action: toggleSelectAll) {
                    Text(allFilteredSelected ? localization.t("results_deselect_all") : localization.t("results_select_all"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.85))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.08))
                        .cornerRadius(7)
                }
                .buttonStyle(.plain)

                // 批量删除所选
                if !selectedClipIDs.isEmpty {
                    Button(action: { showBatchDeleteConfirm = true }) {
                        HStack(spacing: 5) {
                            Image(systemName: "trash.fill")
                            Text(localization.t("results_delete_selected", selectedClipIDs.count))
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.brandRed)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.brandRed.opacity(0.18))
                        .cornerRadius(7)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(Color.brandRed.opacity(0.45), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.delete, modifiers: [.command])
                    .help(localization.t("results_delete_selected_help"))
                }

                // 一键合并集锦按钮
                Button(action: {
                    player.pause()
                    showMergeSheet = true
                }) {
                    HStack(spacing: 6) {
                        Image(systemName: "film.stack.fill")
                        Text(selectedClipsForMerge.isEmpty
                             ? localization.t("results_merge_all", filteredClips.count)
                             : localization.t("results_merge_selected", selectedClipsForMerge.count))
                    }
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        LinearGradient(colors: [.brandOrange, .brandRed], startPoint: .leading, endPoint: .trailing)
                    )
                    .cornerRadius(7)
                }
                .buttonStyle(.plain)
                .disabled(filteredClips.isEmpty)
                
                // 打开文件夹
                Button(action: { ClipManager.shared.openClipsDirectory() }) {
                    HStack(spacing: 5) {
                        Image(systemName: "folder.fill")
                        Text(localization.t("results_open_folder"))
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.85))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(7)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
    
    // MARK: - 左侧内嵌快速筛片播放器
    
    private var screeningPlayerPane: some View {
        VStack(spacing: 14) {
            if let clip = activeClip {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(clip.title)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text("\(clip.sessionName) · \(String(format: "%.1fs", clip.duration))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(action: {
                        NSWorkspace.shared.open(clip.videoURL)
                    }) {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 14))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(localization.t("results_open_external"))
                }
                
                MacVideoPlayerView(player: player)
                    .aspectRatio(16/9, contentMode: .fit)
                    .cornerRadius(12)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.white.opacity(0.12), lineWidth: 1)
                    )
                
                // 快捷筛片操作栏（上一球 / 保留勾选 / 删废片 / 下一球）
                HStack(spacing: 10) {
                    Button(action: { stepClip(offset: -1) }) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 36, height: 36)
                            .background(Color.white.opacity(0.08))
                            .foregroundColor(.white)
                            .cornerRadius(9)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .help(localization.t("results_prev_clip"))
                    
                    let isChecked = selectedClipIDs.contains(clip.id)
                    Button(action: { toggleSelection(clip) }) {
                        HStack(spacing: 6) {
                            Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                            Text(isChecked ? localization.t("results_kept") : localization.t("results_keep_clip"))
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(isChecked ? Color.neonGreen.opacity(0.22) : Color.white.opacity(0.08))
                        .foregroundColor(isChecked ? .neonGreen : .white)
                        .cornerRadius(9)
                        .overlay(
                            RoundedRectangle(cornerRadius: 9)
                                .stroke(isChecked ? Color.neonGreen.opacity(0.55) : Color.white.opacity(0.12), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    
                    Button(action: { deleteAndAdvance(clip) }) {
                        HStack(spacing: 6) {
                            Image(systemName: "trash.fill")
                            Text(localization.t("results_delete_clip"))
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(Color.brandRed.opacity(0.2))
                        .foregroundColor(.brandRed)
                        .cornerRadius(9)
                        .overlay(
                            RoundedRectangle(cornerRadius: 9)
                                .stroke(Color.brandRed.opacity(0.45), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    
                    Button(action: { stepClip(offset: 1) }) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 36, height: 36)
                            .background(Color.white.opacity(0.08))
                            .foregroundColor(.white)
                            .cornerRadius(9)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .help(localization.t("results_next_clip"))
                }
                
                Text(localization.t("results_screening_hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if clip.canRetrimFromSource {
                    retrimPanel(for: clip)
                }

                Spacer()
            } else {
                Spacer()
                Text(localization.t("results_select_to_preview"))
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                Spacer()
            }
        }
        .padding(18)
        .background(Color.black.opacity(0.18))
    }
    
    // MARK: - 右侧切片网格
    
    private var clipGridPane: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 195), spacing: 16)], spacing: 16) {
                ForEach(filteredClips) { clip in
                    HighlightClipCard(
                        clip: clip,
                        isActive: activeClip?.id == clip.id,
                        isSelected: selectedClipIDs.contains(clip.id),
                        onPlay: { selectAndPlay(clip) },
                        onToggleSelect: { toggleSelection(clip) },
                        onDelete: { deleteAndAdvance(clip) }
                    )
                }
            }
            .padding(20)
        }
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
    
    @ViewBuilder
    private func sessionPill(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: isSelected ? .bold : .medium))
                .foregroundColor(isSelected ? .white : .secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? Color.brandOrange.opacity(0.26) : Color.white.opacity(0.06))
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(isSelected ? Color.brandOrange : Color.white.opacity(0.1), lineWidth: 1)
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

// MARK: - 切片卡片（带勾选、激活态与快捷删除）

struct HighlightClipCard: View {
    @EnvironmentObject var localization: LocalizationManager
    let clip: HighlightClip
    let isActive: Bool
    let isSelected: Bool
    let onPlay: () -> Void
    let onToggleSelect: () -> Void
    let onDelete: () -> Void
    
    @State private var isHovering = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Rectangle()
                    .fill(LinearGradient(colors: [.gray.opacity(0.22), .gray.opacity(0.1)], startPoint: .top, endPoint: .bottom))
                    .aspectRatio(16/9, contentMode: .fit)
                
                if let thumbnail = clip.thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "play.circle.fill")
                        .font(.title)
                        .foregroundColor(.white.opacity(0.7))
                }
                
                // 左上勾选框 + 右上悬浮删除
                VStack {
                    HStack {
                        Button(action: onToggleSelect) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(isSelected ? .neonGreen : .white.opacity(0.85))
                                .padding(4)
                                .background(Color.black.opacity(0.45))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        
                        Spacer()
                        
                        if isHovering || isActive {
                            Button(action: onDelete) {
                                Image(systemName: "trash.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(6)
                                    .background(Color.brandRed.opacity(0.85))
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(8)
                    Spacer()
                }
            }
            .clipped()
            
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(clip.title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Spacer()
                    Text(String(format: "%.1fs", clip.duration))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(4)
                }
                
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
            .padding(10)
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
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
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
}
#endif
