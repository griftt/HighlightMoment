#if os(iOS)
//
//  ClipReviewView.swift
//  HighlightMoment
//
//  非一级页 · Step 4 抖音式全屏沉浸审片播放器（主题橙烟熏玻璃影院 HUD）：
//  竖向分页滑动切换上下球（单一持久化 AVPlayer + 单一 AVPlayerLayer 叠加在分页舞台上方，
//  彻底消除 ForEach 切页或列表收缩时的 AVPlayerLayer 争抢冻结；邻页仅渲染轻量海报图）、
//  左上圆形玻璃返回键 `<` + 居中烟熏玻璃序号/时间/球员胶囊 + 右上倍速胶囊、
//  顶部烟熏玻璃撤销 Toast、右下拇指区半透明磨砂竖排 2 字动作条（剔除/恢复 · 转发 · 保存）、
//  底部极简透明细进度条。
//

import SwiftUI
import AVFoundation
import UIKit

struct ClipReviewView: View {
    let sessionName: String
    let clipsOverride: [IOSClipItem]?
    let initialClipId: UUID?
    let playersOverride: [IOSPlayerGroup]?
    let filteredClipIds: [UUID]?

    @ObservedObject private var store = IOSLibraryStore.shared
    @ObservedObject private var exportService = IOSPhotoLibraryExportService.shared
    @ObservedObject private var localization = LocalizationManager.shared
    @StateObject private var playerController = IOSClipReviewPlayerController()

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedClipId: UUID?
    @State private var stateMachine = IOSClipReviewStateMachine()
    @State private var hasInitializedSelection: Bool = false
    @State private var isScrollingPages: Bool = false
    @State private var localDemoStatuses: [UUID: ClipSelectionStatus] = [:]

    // Instant share & save state
    @State private var isPreparingShare: Bool = false
    @State private var sharePayload: IOSSharePayload?
    @State private var isSavingToPhotos: Bool = false
    @State private var savedClipIDs: Set<UUID> = []
    @State private var toastMessage: String?
    @State private var toastShowsUndo: Bool = false
    @State private var toastDismissTask: Task<Void, Never>?

    private let playbackRates: [Float] = [0.5, 1.0, 1.5, 2.0]

    init(
        sessionName: String,
        clipsOverride: [IOSClipItem]? = nil,
        initialClipId: UUID? = nil,
        playersOverride: [IOSPlayerGroup]? = nil,
        filteredClipIds: [UUID]? = nil
    ) {
        self.sessionName = sessionName
        self.clipsOverride = clipsOverride
        self.initialClipId = initialClipId
        self.playersOverride = playersOverride
        self.filteredClipIds = filteredClipIds
        let initial = initialClipId ?? clipsOverride?.first?.id
        _selectedClipId = State(initialValue: initial)
        _stateMachine = State(initialValue: IOSClipReviewStateMachine(selectedClipId: initial))
    }

    private var reviewClips: [IOSClipItem] {
        if let clipsOverride { return clipsOverride }
        let all = store.clips(inSession: sessionName, filter: .all, playerGroupId: nil)
        if let filteredClipIds {
            let idSet = Set(filteredClipIds)
            let matched = all.filter { idSet.contains($0.id) }
            if !matched.isEmpty { return matched }
        }
        return all
    }

    private var reviewClipIDs: [UUID] {
        reviewClips.map(\.id)
    }

    private var currentIndex: Int {
        guard let selectedClipId,
              let idx = reviewClips.firstIndex(where: { $0.id == selectedClipId }) else {
            return 0
        }
        return idx
    }

    private var currentClip: IOSClipItem? {
        guard reviewClips.indices.contains(currentIndex) else { return reviewClips.first }
        return reviewClips[currentIndex]
    }

    private var currentClipStatus: ClipSelectionStatus {
        guard let clip = currentClip else { return .keep }
        return selectionStatus(for: clip)
    }

    private func selectionStatus(for clip: IOSClipItem) -> ClipSelectionStatus {
        if clipsOverride != nil, let local = localDemoStatuses[clip.id] {
            return local
        }
        return clip.selectionStatus
    }

    var body: some View {
        let _ = localization.currentLanguage

        ZStack {
            // 纯黑影院舞台 + 极克制右上主题橙微光
            IOSObsidianAmbientCanvas(glowIntensity: 0.30)

            // 抖音式竖滑全屏分页舞台（各页仅渲染轻量海报与交互层，零 AVPlayerLayer 争抢）
            verticalPagedVideoStage

            // 单一持久化 AVPlayerLayer：仅在分页静止且当前片段已绑定视频时可见，彻底规避切页拆装冻结
            IOSAspectVideoPlayerLayerView(player: playerController.player)
                .aspectRatio(playerController.videoAspectRatio, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
                .opacity((!isScrollingPages && playerController.hasActiveItem) ? 1 : 0)
                .allowsHitTesting(false)

            // 暂停态中央玻璃播放按钮（置于视频层之上，不阻挡竖滑）
            if currentClip != nil && !isScrollingPages && !playerController.isPlaying {
                Image(systemName: "play.fill")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(x: 1.5)
                    .frame(width: 62, height: 62)
                    .background {
                        Circle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                        Circle().fill(Color.white.opacity(0.11))
                    }
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.38), radius: 14, x: 0, y: 6)
                    .allowsHitTesting(false)
            }

            // 顶部 & 底部极轻渐变护底，保证亮场地视频上的文字/图标清晰可读（无厚重卡片）
            edgeLegibilityScrims

            // 悬浮 HUD 层：顶部返回/信息/倍速 + 右下竖排半透明 2 字动作条 + 底部极简细进度条
            VStack(spacing: 0) {
                topHUDBar

                if let toastMessage {
                    undoToastView(message: toastMessage)
                        .padding(.top, 10)
                        .transition(.move(edge: .top).combined(with: .opacity))
                } else if currentClipStatus == .excluded {
                    discardedStatusBadge
                        .padding(.top, 10)
                        .transition(.opacity)
                }

                Spacer(minLength: 0)

                if let clip = currentClip {
                    HStack(alignment: .bottom, spacing: 0) {
                        Spacer(minLength: 0)
                        rightActionRail(for: clip)
                    }
                    .padding(.trailing, 14)
                    .padding(.bottom, 18)

                    minimalBottomScrubber(for: clip)
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(item: $sharePayload) { payload in
            IOSShareSheet(items: payload.items)
                .presentationDetents([.medium, .large])
        }
        .onAppear {
            let clips = reviewClips
            let targetInitial = selectedClipId ?? initialClipId ?? clips.first?.id
            let directive = stateMachine.select(clipId: targetInitial, in: clips)
            selectedClipId = directive.targetClipId
            applyPlaybackDirective(directive, in: clips)
            hasInitializedSelection = true
        }
        .onDisappear {
            toastDismissTask?.cancel()
            playerController.teardown()
        }
        .onChange(of: selectedClipId) { oldValue, newValue in
            guard oldValue != newValue else { return }
            let clips = reviewClips
            // 忽略 ForEach 列表收缩时 ScrollView 瞬态回写的 nil，保持状态机指向有效片段
            guard let newValue else {
                let directive = stateMachine.reconcile(clips: clips)
                if selectedClipId != directive.targetClipId {
                    selectedClipId = directive.targetClipId
                }
                applyPlaybackDirective(directive, in: clips)
                return
            }

            // 若由 discard/undo 已提前更新 stateMachine，则无需重复触发触感与重载
            let wasAlreadyTargeted = (stateMachine.selectedClipId == newValue && stateMachine.loadedClipId == newValue)
            let directive = stateMachine.select(clipId: newValue, in: clips)
            if directive.targetClipId != selectedClipId {
                selectedClipId = directive.targetClipId
            }
            if hasInitializedSelection && !wasAlreadyTargeted {
                IOSHaptics.light()
            }
            applyPlaybackDirective(directive, in: clips)
        }
        .onChange(of: reviewClipIDs) { _, _ in
            // 当剔除导致底层 clips 数组实时收缩（如 103 -> 97）或撤销恢复增长时，
            // 强制将 selectedClipId 与 AVPlayer 同步到有效片段，绝不残留旧 item 或卡死。
            let clips = reviewClips
            let directive = stateMachine.reconcile(clips: clips)
            if selectedClipId != directive.targetClipId {
                selectedClipId = directive.targetClipId
            }
            applyPlaybackDirective(directive, in: clips)
        }
    }

    // MARK: - Douyin-Style Vertical Paged Video Stage (Posters Only; Zero Per-Page AVPlayer)

    private var verticalPagedVideoStage: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(reviewClips) { clip in
                    clipPageView(for: clip)
                        .containerRelativeFrame([.horizontal, .vertical])
                        .id(clip.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $selectedClipId)
        .onScrollPhaseChange { _, newPhase in
            let scrolling = (newPhase != .idle)
            if isScrollingPages != scrolling {
                isScrollingPages = scrolling
            }
        }
        .ignoresSafeArea()
    }

    private func clipPageView(for clip: IOSClipItem) -> some View {
        let isActive = clip.id == currentClip?.id

        return ZStack {
            // 始终以轻量海报图作为无闪黑底图与滑动过渡画面，零 AVPlayer 内存开销
            IOSClipStagePosterView(clip: clip)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            guard isActive else { return }
            togglePlayPause()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(
            Text(playerController.isPlaying ? IOSLocalization.t("ios_analysis_pause") : IOSLocalization.t("ios_analysis_resume"))
        )
    }

    // MARK: - Subtle Edge Scrims (Legibility Without Boxed HUD)

    private var edgeLegibilityScrims: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [Color.black.opacity(0.50), Color.clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 112)

            Spacer(minLength: 0)

            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.56)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 132)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: - Floating Top HUD (Left Circular Back < + Center Info Pill + Speed Pill)

    private var topHUDBar: some View {
        HStack(spacing: 8) {
            IOSGlassCircleButton(
                systemImage: "chevron.left",
                accessibilityLabel: IOSLocalization.t("ios_common_close")
            ) {
                dismiss()
            }

            if let clip = currentClip {
                HStack(spacing: 7) {
                    Text("\(currentIndex + 1) / \(max(1, reviewClips.count))")
                        .font(.system(size: 12.5, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)

                    Text("·")
                        .foregroundStyle(.white.opacity(0.5))

                    Text(formatTimestamp(clip.goalTimestamp))
                        .font(.system(size: 12.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(IOSDesign.textSecondary)

                    if let playerName = clip.displayPlayerName {
                        Text("·")
                            .foregroundStyle(.white.opacity(0.5))
                        Text(playerName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(IOSDesign.themeOrangeWarm)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background {
                    Capsule(style: .continuous).fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                    Capsule(style: .continuous).fill(Color.white.opacity(0.08))
                }
                .overlay(Capsule(style: .continuous).strokeBorder(IOSDesign.glassBorder, lineWidth: 1))
            }

            Spacer(minLength: 4)

            speedPillButton
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    private var speedPillButton: some View {
        Menu {
            ForEach(playbackRates, id: \.self) { rate in
                Button {
                    IOSHaptics.light()
                    playerController.setPlaybackRate(rate)
                } label: {
                    HStack {
                        Text(formatRate(rate))
                        if abs(playerController.playbackRate - rate) < 0.01 {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            Text(formatRate(playerController.playbackRate))
                .font(.system(size: 12, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .frame(minWidth: 44, minHeight: 36)
                .background {
                    Capsule(style: .continuous).fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                    Capsule(style: .continuous).fill(Color.white.opacity(0.08))
                }
                .overlay(Capsule(style: .continuous).strokeBorder(IOSDesign.glassBorder, lineWidth: 1))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(IOSLocalization.t("ios_review_speed_label")))
    }

    private var discardedStatusBadge: some View {
        HStack(spacing: 5) {
            Image(systemName: "trash.slash.fill")
                .font(.system(size: 10.5, weight: .semibold))
            Text(IOSLocalization.t("ios_workspace_clip_excluded"))
                .font(.system(size: 11.5, weight: .semibold))
        }
        .foregroundStyle(Color(red: 1.0, green: 0.56, blue: 0.52))
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background {
            Capsule(style: .continuous).fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
            Capsule(style: .continuous).fill(Color(red: 1.0, green: 0.27, blue: 0.23).opacity(0.18))
        }
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color(red: 1.0, green: 0.42, blue: 0.38).opacity(0.45), lineWidth: 1)
        )
    }

    // MARK: - Right-Side Vertical Translucent 2-Char Action Rail

    private func rightActionRail(for clip: IOSClipItem) -> some View {
        let isExcluded = currentClipStatus == .excluded
        let isSaved = savedClipIDs.contains(clip.id)

        return VStack(spacing: 16) {
            // 1. 剔除 / 恢复
            railActionButton(
                systemImage: isExcluded ? "arrow.uturn.backward" : "trash",
                label: IOSLocalization.t(isExcluded ? "ios_review_rail_restore" : "ios_review_rail_discard"),
                iconColor: isExcluded ? Color(red: 1.0, green: 0.62, blue: 0.58) : .white,
                tintFill: isExcluded ? Color(red: 1.0, green: 0.27, blue: 0.23).opacity(0.24) : .clear,
                borderColor: isExcluded
                    ? Color(red: 1.0, green: 0.44, blue: 0.40).opacity(0.54)
                    : Color.white.opacity(0.22),
                isBusy: false
            ) {
                toggleKeepDiscard(for: clip)
            }

            // 2. 转发 (1-tap instant native Share Sheet, warm orange glass tint/border)
            railActionButton(
                systemImage: "square.and.arrow.up",
                label: IOSLocalization.t("ios_review_rail_share"),
                iconColor: IOSDesign.themeOrangeSoftText,
                tintFill: IOSDesign.themeOrange.opacity(0.22),
                borderColor: IOSDesign.themeOrangeWarm.opacity(0.56),
                isBusy: isPreparingShare
            ) {
                triggerInstantShare(for: clip)
            }
            .disabled(isPreparingShare)

            // 3. 保存 (1-tap Save to Photo Library)
            railActionButton(
                systemImage: isSaved ? "checkmark" : "arrow.down.to.line",
                label: IOSLocalization.t(isSaved ? "ios_review_rail_saved" : "ios_review_rail_save"),
                iconColor: isSaved ? Color(red: 0.54, green: 0.94, blue: 0.66) : .white,
                tintFill: isSaved ? Color(uiColor: .systemGreen).opacity(0.22) : .clear,
                borderColor: isSaved
                    ? Color(uiColor: .systemGreen).opacity(0.50)
                    : Color.white.opacity(0.22),
                isBusy: isSavingToPhotos
            ) {
                saveClipToPhotos(clip)
            }
            .disabled(isSavingToPhotos)
        }
    }

    private func railActionButton(
        systemImage: String,
        label: String,
        iconColor: Color,
        tintFill: Color,
        borderColor: Color,
        isBusy: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    Circle()
                        .fill(.ultraThinMaterial)
                        .environment(\.colorScheme, .dark)
                    Circle()
                        .fill(Color.white.opacity(0.12))
                    if tintFill != .clear {
                        Circle()
                            .fill(tintFill)
                    }

                    if isBusy {
                        ProgressView()
                            .tint(.white)
                            .controlSize(.small)
                    } else {
                        Image(systemName: systemImage)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(iconColor)
                            .shadow(color: Color.black.opacity(0.35), radius: 2, x: 0, y: 1)
                    }
                }
                .frame(width: 46, height: 46)
                .overlay(Circle().strokeBorder(borderColor, lineWidth: 1))
                .shadow(color: Color.black.opacity(0.32), radius: 8, x: 0, y: 4)

                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(1)
                    .shadow(color: Color.black.opacity(0.80), radius: 3, x: 0, y: 1)
            }
            .frame(minWidth: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(IOSRailPressButtonStyle())
        .accessibilityLabel(Text(label))
    }

    // MARK: - Ultra-Slim Minimal Bottom Video Scrubber

    private func minimalBottomScrubber(for clip: IOSClipItem) -> some View {
        let total = max(0.1, playerController.clipDuration > 0 ? playerController.clipDuration : clip.duration)
        let clampedCurrent = min(max(0, playerController.currentTime), total)
        let progress = CGFloat(clampedCurrent / total)

        return HStack(spacing: 10) {
            Text(formatTimestamp(clampedCurrent))
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.88))
                .shadow(color: Color.black.opacity(0.75), radius: 2, x: 0, y: 1)

            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let fillWidth = max(0, min(width, width * progress))
                let trackHeight: CGFloat = playerController.isScrubbing ? 5 : 3
                let thumbSize: CGFloat = playerController.isScrubbing ? 13 : 8

                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.24))
                        .frame(height: trackHeight)

                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [IOSDesign.themeOrange, IOSDesign.themeOrangeWarm],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: fillWidth, height: trackHeight)

                    Circle()
                        .fill(Color.white)
                        .frame(width: thumbSize, height: thumbSize)
                        .shadow(
                            color: IOSDesign.themeOrange.opacity(0.55),
                            radius: playerController.isScrubbing ? 6 : 3,
                            x: 0,
                            y: 0
                        )
                        .offset(x: max(0, min(width - thumbSize, fillWidth - thumbSize / 2)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let ratio = min(max(0, value.location.x / width), 1)
                            playerController.scrub(to: Double(ratio) * total)
                        }
                        .onEnded { value in
                            let ratio = min(max(0, value.location.x / width), 1)
                            playerController.finishScrub(at: Double(ratio) * total)
                        }
                )
            }
            .frame(height: 32)
            .animation(
                IOSMotion.adaptive(IOSMotion.microPress, reduceMotion: reduceMotion),
                value: playerController.isScrubbing
            )

            Text(formatTimestamp(total))
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.62))
                .shadow(color: Color.black.opacity(0.75), radius: 2, x: 0, y: 1)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func undoToastView(message: String) -> some View {
        HStack(spacing: 12) {
            Text(message)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)

            if toastShowsUndo {
                Button(IOSLocalization.t("ios_review_action_undo")) {
                    performUndo()
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(IOSDesign.themeOrangeWarm)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background {
            Capsule(style: .continuous).fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
            Capsule(style: .continuous).fill(IOSDesign.obsidianBg.opacity(0.80))
        }
        .overlay(Capsule(style: .continuous).strokeBorder(IOSDesign.glassBorderHighlight, lineWidth: 1))
    }

    // MARK: - Actions & Playback Coordination

    private func applyPlaybackDirective(_ directive: IOSClipReviewPlaybackDirective, in clips: [IOSClipItem]) {
        guard let targetId = directive.targetClipId,
              let targetClip = clips.first(where: { $0.id == targetId }) else {
            playerController.clear()
            return
        }

        if directive.shouldReloadPlayer || playerController.loadedClipId != targetClip.id {
            playerController.load(clip: targetClip, autoPlay: directive.shouldAutoPlay)
        } else if directive.shouldAutoPlay {
            playerController.ensurePlaying()
        }
    }

    private func toggleKeepDiscard(for clip: IOSClipItem) {
        let nextStatus: ClipSelectionStatus = (selectionStatus(for: clip) == .excluded) ? .keep : .excluded

        if nextStatus == .keep {
            if clipsOverride != nil {
                localDemoStatuses[clip.id] = .keep
            } else {
                store.setSelectionStatus(.keep, for: clip.id, inSession: sessionName)
            }
            IOSHaptics.success()
            showToast(IOSLocalization.t("ios_review_toast_kept"), showsUndo: clipsOverride == nil)
            return
        }

        // 先基于变更前快照计算下一球目标，再提交 store 变更，避免父视图 filteredClipIds 同步收缩导致目标丢失
        let clipsBeforeMutation = reviewClips
        let directive = stateMachine.handleDiscard(
            discardedClipId: clip.id,
            clipsBeforeMutation: clipsBeforeMutation,
            statusResolver: { item in
                item.id == clip.id ? .excluded : selectionStatus(for: item)
            }
        )

        if clipsOverride != nil {
            localDemoStatuses[clip.id] = .excluded
        } else {
            store.setSelectionStatus(.excluded, for: clip.id, inSession: sessionName)
        }

        IOSHaptics.medium()
        showToast(IOSLocalization.t("ios_review_toast_discarded"), showsUndo: clipsOverride == nil)

        if let nextTargetId = directive.targetClipId, nextTargetId != clip.id {
            // 若父视图未收缩列表（如 demo 或“显示已剔除”），平滑滚动至下一页；
            // 若父视图同步收缩移除当前页，直接切换锚点并立即载入播放，避免 UIScrollView 动画与内容高度收缩冲突。
            if clipsOverride != nil || filteredClipIds == nil {
                withAnimation(IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion)) {
                    selectedClipId = nextTargetId
                }
            } else {
                selectedClipId = nextTargetId
            }
            applyPlaybackDirective(directive, in: clipsBeforeMutation)
        }
    }

    private func performUndo() {
        guard let restoredId = store.undo(inSession: sessionName) else { return }
        IOSHaptics.light()

        let directive = stateMachine.handleUndo(restoredClipId: restoredId)
        withAnimation(IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion)) {
            selectedClipId = restoredId
            toastMessage = nil
        }

        // 从完整场次中立即找到被恢复的片段并直接开始播放，不依赖父视图重绘时序
        let allClips = store.clips(inSession: sessionName, filter: .all, playerGroupId: nil)
        applyPlaybackDirective(directive, in: allClips)
    }

    private func togglePlayPause() {
        guard currentClip != nil else { return }
        IOSHaptics.light()
        let nowPlaying = playerController.togglePlayPause()
        stateMachine.isDesiredPlaying = nowPlaying
    }

    private func triggerInstantShare(for clip: IOSClipItem) {
        guard !isPreparingShare else { return }
        IOSHaptics.light()

        let resolution = IOSSingleClipShareResolver.resolve(clip: clip)
        if let directURL = resolution.shareURL {
            sharePayload = IOSSharePayload(items: [directURL])
            return
        }

        isPreparingShare = true
        Task {
            defer { isPreparingShare = false }
            do {
                let url = try await exportService.prepareSingleClipForInstantShare(clip)
                sharePayload = IOSSharePayload(items: [url])
            } catch {
                IOSHaptics.warning()
                showToast(error.localizedDescription, showsUndo: false)
            }
        }
    }

    private func saveClipToPhotos(_ clip: IOSClipItem) {
        guard !isSavingToPhotos else { return }
        IOSHaptics.light()
        isSavingToPhotos = true
        Task {
            defer { isSavingToPhotos = false }
            do {
                let url = try await exportService.prepareSingleClipForInstantShare(clip)
                try await exportService.saveToPhotoLibrary(url: url)
                IOSHaptics.success()
                _ = withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                    savedClipIDs.insert(clip.id)
                }
                showToast(IOSLocalization.t("ios_export_photos_success"), showsUndo: false)
            } catch {
                IOSHaptics.warning()
                showToast(error.localizedDescription, showsUndo: false)
            }
        }
    }

    private func showToast(_ message: String, showsUndo: Bool) {
        toastDismissTask?.cancel()
        withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
            toastMessage = message
            toastShowsUndo = showsUndo
        }
        toastDismissTask = Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                    toastMessage = nil
                }
            }
        }
    }

    private func formatTimestamp(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func formatRate(_ rate: Float) -> String {
        if abs(rate - 1.0) < 0.01 { return "1x" }
        if abs(rate - 2.0) < 0.01 { return "2x" }
        return String(format: "%.1fx", rate)
    }
}

// MARK: - Single-Player Controller (No Dual AVPlayerLayer Contention, KVO Ready-to-Play & Per-Item Loop)

@MainActor
private final class IOSClipReviewPlayerController: ObservableObject {
    let player: AVPlayer

    @Published private(set) var loadedClipId: UUID?
    @Published private(set) var hasActiveItem: Bool = false
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var playbackRate: Float = 1.0
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var clipDuration: TimeInterval = 0
    @Published private(set) var isScrubbing: Bool = false
    @Published private(set) var videoAspectRatio: CGFloat = 16.0 / 9.0

    private var desiredPlaying: Bool = false
    private var loadGeneration: UInt64 = 0
    private var timeObserverToken: Any?
    private var timeControlObserver: NSKeyValueObservation?
    private var itemStatusObserver: NSKeyValueObservation?
    private var endOfItemObserver: NSObjectProtocol?
    private var geometryTask: Task<Void, Never>?

    init() {
        let avPlayer = AVPlayer()
        avPlayer.automaticallyWaitsToMinimizeStalling = false
        avPlayer.actionAtItemEnd = .none
        self.player = avPlayer
        installPlayerObservers()
    }

    deinit {
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
        }
        if let endOfItemObserver {
            NotificationCenter.default.removeObserver(endOfItemObserver)
        }
        itemStatusObserver?.invalidate()
        timeControlObserver?.invalidate()
        geometryTask?.cancel()
    }

    func load(clip: IOSClipItem, autoPlay: Bool) {
        if loadedClipId == clip.id && player.currentItem != nil {
            if autoPlay {
                ensurePlaying()
            }
            return
        }

        loadGeneration &+= 1
        let generation = loadGeneration
        geometryTask?.cancel()
        clearItemObservers()

        player.pause()
        loadedClipId = clip.id
        currentTime = 0
        clipDuration = clip.duration
        isScrubbing = false
        desiredPlaying = autoPlay

        let url = clip.videoURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            player.replaceCurrentItem(with: nil)
            hasActiveItem = false
            desiredPlaying = false
            isPlaying = false
            return
        }

        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)

        // 严格绑定到当前新 AVPlayerItem，避免旧 item 通知残留
        endOfItemObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self, weak item] _ in
            Task { @MainActor [weak self, weak item] in
                guard let self, let item, item === self.player.currentItem else { return }
                self.handleItemDidPlayToEnd(item: item)
            }
        }

        // 在本地视频 item 进入 .readyToPlay 时补触发播放，彻底消除快速切换时的首帧停滞
        itemStatusObserver = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
            Task { @MainActor [weak self, weak observedItem] in
                guard let self,
                      let observedItem,
                      observedItem === self.player.currentItem else { return }
                switch observedItem.status {
                case .readyToPlay:
                    let dur = observedItem.duration.seconds
                    if dur.isFinite && dur > 0 {
                        self.clipDuration = dur
                    }
                    if self.desiredPlaying && !self.isScrubbing && self.player.timeControlStatus != .playing {
                        self.player.playImmediately(atRate: self.playbackRate)
                        self.isPlaying = true
                    }
                case .failed:
                    self.desiredPlaying = false
                    self.isPlaying = false
                default:
                    break
                }
            }
        }

        player.replaceCurrentItem(with: item)
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        hasActiveItem = true

        if autoPlay {
            player.playImmediately(atRate: playbackRate)
            isPlaying = true
        } else {
            player.pause()
            isPlaying = false
        }

        geometryTask = Task { [weak self] in
            await self?.resolveVideoGeometry(for: asset, expectedGeneration: generation)
        }
    }

    func ensurePlaying() {
        guard player.currentItem != nil else { return }
        desiredPlaying = true
        if clipDuration > 0 && currentTime >= clipDuration - 0.08 {
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            currentTime = 0
        }
        player.playImmediately(atRate: playbackRate)
        isPlaying = true
    }

    @discardableResult
    func togglePlayPause() -> Bool {
        guard player.currentItem != nil else {
            desiredPlaying = false
            isPlaying = false
            return false
        }
        if desiredPlaying || isPlaying {
            desiredPlaying = false
            player.pause()
            isPlaying = false
            return false
        } else {
            ensurePlaying()
            return true
        }
    }

    func setPlaybackRate(_ rate: Float) {
        playbackRate = rate
        if desiredPlaying && !isScrubbing && player.currentItem != nil {
            player.playImmediately(atRate: rate)
        }
    }

    func scrub(to seconds: TimeInterval) {
        if !isScrubbing {
            isScrubbing = true
        }
        currentTime = seconds
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func finishScrub(at seconds: TimeInterval) {
        currentTime = seconds
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isScrubbing = false
                if self.desiredPlaying && self.player.currentItem != nil {
                    self.player.playImmediately(atRate: self.playbackRate)
                    self.isPlaying = true
                }
            }
        }
    }

    func clear() {
        loadGeneration &+= 1
        geometryTask?.cancel()
        clearItemObservers()
        player.pause()
        player.replaceCurrentItem(with: nil)
        loadedClipId = nil
        hasActiveItem = false
        desiredPlaying = false
        isPlaying = false
        currentTime = 0
        clipDuration = 0
        isScrubbing = false
    }

    func teardown() {
        clear()
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
            timeObserverToken = nil
        }
        timeControlObserver?.invalidate()
        timeControlObserver = nil
    }

    private func installPlayerObservers() {
        guard timeObserverToken == nil else { return }
        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, !self.isScrubbing else { return }
                let seconds = time.seconds
                if seconds.isFinite && seconds >= 0 {
                    self.currentTime = seconds
                }
            }
        }

        timeControlObserver = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] avPlayer, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch avPlayer.timeControlStatus {
                case .playing:
                    self.isPlaying = true
                case .waitingToPlayAtSpecifiedRate:
                    self.isPlaying = self.desiredPlaying
                case .paused:
                    // 仅在 item 已 ready 且非拖条过渡时同步为暂停，避免切页首帧误闪暂停态
                    if !self.desiredPlaying || self.player.currentItem == nil {
                        self.isPlaying = false
                    }
                @unknown default:
                    break
                }
            }
        }
    }

    private func clearItemObservers() {
        itemStatusObserver?.invalidate()
        itemStatusObserver = nil
        if let endOfItemObserver {
            NotificationCenter.default.removeObserver(endOfItemObserver)
            self.endOfItemObserver = nil
        }
    }

    private func handleItemDidPlayToEnd(item: AVPlayerItem) {
        guard item === player.currentItem else { return }
        currentTime = 0
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak item] _ in
            Task { @MainActor [weak self, weak item] in
                guard let self, let item, item === self.player.currentItem else { return }
                if self.desiredPlaying && !self.isScrubbing {
                    self.player.playImmediately(atRate: self.playbackRate)
                    self.isPlaying = true
                } else {
                    self.player.pause()
                    self.isPlaying = false
                }
            }
        }
    }

    private func resolveVideoGeometry(for asset: AVAsset, expectedGeneration: UInt64) async {
        guard let videoTrack = try? await asset.loadTracks(withMediaType: .video).first else { return }
        let naturalSize = (try? await videoTrack.load(.naturalSize)) ?? CGSize(width: 1920, height: 1080)
        let preferredTransform = (try? await videoTrack.load(.preferredTransform)) ?? .identity
        let duration = (try? await asset.load(.duration)) ?? .zero

        let transformed = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        let uprightWidth = abs(transformed.width)
        let uprightHeight = abs(transformed.height)
        let ratio = (uprightWidth > 1 && uprightHeight > 1) ? (uprightWidth / uprightHeight) : (16.0 / 9.0)

        guard expectedGeneration == loadGeneration else { return }
        videoAspectRatio = min(max(ratio, 0.5), 2.4)
        if duration.seconds.isFinite && duration.seconds > 0 {
            clipDuration = duration.seconds
        }
    }
}

// MARK: - Pure Review State Machine & Navigation Helper (Post-Discard Auto-Advance)

struct IOSClipReviewPlaybackDirective: Equatable {
    let targetClipId: UUID?
    let shouldReloadPlayer: Bool
    let shouldAutoPlay: Bool
}

struct IOSClipReviewStateMachine: Equatable {
    var selectedClipId: UUID?
    var loadedClipId: UUID?
    var isDesiredPlaying: Bool = false

    /// Reconciles active selection and player load state against the latest `clips` array
    /// (including immediate array shrinkage after discard or re-insertion after undo).
    mutating func reconcile(clips: [IOSClipItem]) -> IOSClipReviewPlaybackDirective {
        guard !clips.isEmpty else {
            let hadLoaded = (loadedClipId != nil)
            selectedClipId = nil
            loadedClipId = nil
            isDesiredPlaying = false
            return IOSClipReviewPlaybackDirective(
                targetClipId: nil,
                shouldReloadPlayer: hadLoaded,
                shouldAutoPlay: false
            )
        }

        let resolvedId: UUID
        if let selectedClipId, clips.contains(where: { $0.id == selectedClipId }) {
            resolvedId = selectedClipId
        } else {
            resolvedId = clips[0].id
            self.selectedClipId = resolvedId
        }

        let needsReload = (loadedClipId != resolvedId)
        if needsReload {
            loadedClipId = resolvedId
        }
        return IOSClipReviewPlaybackDirective(
            targetClipId: resolvedId,
            shouldReloadPlayer: needsReload,
            shouldAutoPlay: isDesiredPlaying
        )
    }

    mutating func select(clipId: UUID?, in clips: [IOSClipItem]) -> IOSClipReviewPlaybackDirective {
        selectedClipId = clipId
        return reconcile(clips: clips)
    }

    mutating func handleDiscard(
        discardedClipId: UUID,
        clipsBeforeMutation: [IOSClipItem],
        statusResolver: (IOSClipItem) -> ClipSelectionStatus = { $0.selectionStatus }
    ) -> IOSClipReviewPlaybackDirective {
        guard let nextId = IOSClipReviewNavigationPlanner.nextClipIdAfterDiscard(
            clips: clipsBeforeMutation,
            discardedClipId: discardedClipId,
            statusResolver: statusResolver
        ), nextId != discardedClipId else {
            return IOSClipReviewPlaybackDirective(
                targetClipId: selectedClipId,
                shouldReloadPlayer: false,
                shouldAutoPlay: false
            )
        }

        selectedClipId = nextId
        isDesiredPlaying = true
        let needsReload = (loadedClipId != nextId)
        loadedClipId = nextId
        return IOSClipReviewPlaybackDirective(
            targetClipId: nextId,
            shouldReloadPlayer: needsReload,
            shouldAutoPlay: true
        )
    }

    mutating func handleUndo(restoredClipId: UUID) -> IOSClipReviewPlaybackDirective {
        selectedClipId = restoredClipId
        isDesiredPlaying = true
        let needsReload = (loadedClipId != restoredClipId)
        loadedClipId = restoredClipId
        return IOSClipReviewPlaybackDirective(
            targetClipId: restoredClipId,
            shouldReloadPlayer: needsReload,
            shouldAutoPlay: true
        )
    }
}

enum IOSClipReviewNavigationPlanner {
    /// Computes the target clip ID to auto-advance to after discarding `discardedClipId`.
    /// 1. Prefer the first non-discarded clip after the current index.
    /// 2. If all following clips are already discarded, fall back to the immediate next index.
    /// 3. If the discarded clip is the last clip, fall back cleanly to the nearest previous
    ///    non-discarded clip (or the immediate previous clip if all prior clips are discarded).
    /// 4. Return `nil` when there is only 1 clip or the ID is not found.
    static func nextClipIdAfterDiscard(
        clips: [IOSClipItem],
        discardedClipId: UUID,
        statusResolver: (IOSClipItem) -> ClipSelectionStatus = { $0.selectionStatus }
    ) -> UUID? {
        guard clips.count > 1,
              let currentIndex = clips.firstIndex(where: { $0.id == discardedClipId }) else {
            return nil
        }

        if currentIndex + 1 < clips.count {
            if let nextAvailable = clips[(currentIndex + 1)...].first(where: { statusResolver($0) != .excluded }) {
                return nextAvailable.id
            }
            return clips[currentIndex + 1].id
        }

        if currentIndex > 0 {
            if let previousAvailable = clips[..<currentIndex].last(where: { statusResolver($0) != .excluded }) {
                return previousAvailable.id
            }
            return clips[currentIndex - 1].id
        }

        return nil
    }
}

// MARK: - Lightweight Per-Page Poster View (Zero AVPlayer Overhead for Adjacent Clips)

private struct IOSClipStagePosterView: View {
    let clip: IOSClipItem
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image = image ?? IOSThumbnailCache.image(forRelativePath: clip.relativeVideoPath) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Color.clear
            }
        }
        .task(id: clip.relativeVideoPath) {
            if let cached = IOSThumbnailCache.image(forRelativePath: clip.relativeVideoPath) {
                image = cached
                return
            }
            let url = clip.videoURL
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            let loaded: UIImage? = await Task.detached(priority: .utility) {
                let asset = AVURLAsset(url: url)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 960, height: 960)
                let time = CMTime(seconds: 0.35, preferredTimescale: 600)
                guard let cgImage = try? generator.copyCGImage(at: time, actualTime: nil) else {
                    return nil
                }
                return UIImage(cgImage: cgImage)
            }.value
            if let loaded {
                IOSThumbnailCache.setImage(loaded, forRelativePath: clip.relativeVideoPath)
                image = loaded
            }
        }
    }
}

private struct IOSRailPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .opacity(configuration.isPressed ? 0.84 : 1.0)
            .animation(.snappy(duration: 0.16, extraBounce: 0.0), value: configuration.isPressed)
    }
}

private struct IOSAspectVideoPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.backgroundColor = .clear
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        uiView.playerLayer.videoGravity = .resizeAspect
    }

    static func dismantleUIView(_ uiView: PlayerContainerView, coordinator: ()) {
        uiView.playerLayer.player = nil
    }

    final class PlayerContainerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
#endif
