#if os(iOS)
//
//  ClipReviewView.swift
//  HighlightMoment
//
//  非一级页 · Step 4 抖音式全屏沉浸审片播放器（主题橙烟熏玻璃影院 HUD）：
//  竖向分页滑动切换上下球（单 AVPlayer 仅绑定当前激活片段，邻页仅渲染轻量缩略图）、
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

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedClipId: UUID?
    @State private var hasInitializedSelection: Bool = false
    @State private var shouldAutoPlayOnNextSelection: Bool = false
    @State private var localDemoStatuses: [UUID: ClipSelectionStatus] = [:]

    // Single shared AVPlayer bound ONLY to the active clip for strict memory hygiene
    @State private var player: AVPlayer = AVPlayer()
    @State private var isPlaying: Bool = false
    @State private var playbackRate: Float = 1.0
    @State private var currentTime: TimeInterval = 0
    @State private var clipDuration: TimeInterval = 0
    @State private var isScrubbing: Bool = false
    @State private var videoAspectRatio: CGFloat = 16.0 / 9.0
    @State private var timeObserverToken: Any?
    @State private var endObserver: NSObjectProtocol?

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
        _selectedClipId = State(initialValue: initialClipId ?? clipsOverride?.first?.id)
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

            // 抖音式竖滑全屏分页舞台
            verticalPagedVideoStage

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
            if selectedClipId == nil {
                selectedClipId = initialClipId ?? reviewClips.first?.id
            }
            installPlayerObservers()
            loadCurrentClipIntoPlayer(autoPlay: false)
            hasInitializedSelection = true
        }
        .onDisappear {
            toastDismissTask?.cancel()
            teardownPlayerObservers()
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
        .onChange(of: selectedClipId) { oldValue, newValue in
            guard oldValue != newValue else { return }
            let forceAutoPlay = shouldAutoPlayOnNextSelection
            shouldAutoPlayOnNextSelection = false
            if hasInitializedSelection && !forceAutoPlay {
                IOSHaptics.light()
            }
            loadCurrentClipIntoPlayer(autoPlay: forceAutoPlay || isPlaying)
        }
    }

    // MARK: - Douyin-Style Vertical Paged Video Stage (Single Shared AVPlayer)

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
        .ignoresSafeArea()
    }

    private func clipPageView(for clip: IOSClipItem) -> some View {
        let isActive = clip.id == currentClip?.id

        return ZStack {
            // 始终以轻量海报图兜底；非当前页不创建任何 AVPlayer，控制端侧内存峰值
            IOSClipStagePosterView(clip: clip)
                .opacity((isActive && isPlaying && player.currentItem != nil) ? 0 : 1)

            if isActive {
                IOSAspectVideoPlayerLayerView(player: player)
                    .aspectRatio(videoAspectRatio, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .opacity(player.currentItem == nil ? 0 : 1)
            }

            if isActive && !isPlaying {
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
            Text(isPlaying ? IOSLocalization.t("ios_analysis_pause") : IOSLocalization.t("ios_analysis_resume"))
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
                    playbackRate = rate
                    if isPlaying { player.playImmediately(atRate: rate) }
                } label: {
                    HStack {
                        Text(formatRate(rate))
                        if abs(playbackRate - rate) < 0.01 {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            Text(formatRate(playbackRate))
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
        let total = max(0.1, clipDuration > 0 ? clipDuration : clip.duration)
        let clampedCurrent = min(max(0, currentTime), total)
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
                let trackHeight: CGFloat = isScrubbing ? 5 : 3
                let thumbSize: CGFloat = isScrubbing ? 13 : 8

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
                        .shadow(color: IOSDesign.themeOrange.opacity(0.55), radius: isScrubbing ? 6 : 3, x: 0, y: 0)
                        .offset(x: max(0, min(width - thumbSize, fillWidth - thumbSize / 2)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !isScrubbing {
                                isScrubbing = true
                            }
                            let ratio = min(max(0, value.location.x / width), 1)
                            let targetSeconds = Double(ratio) * total
                            currentTime = targetSeconds
                            let target = CMTime(seconds: targetSeconds, preferredTimescale: 600)
                            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
                        }
                        .onEnded { value in
                            let ratio = min(max(0, value.location.x / width), 1)
                            let targetSeconds = Double(ratio) * total
                            currentTime = targetSeconds
                            let target = CMTime(seconds: targetSeconds, preferredTimescale: 600)
                            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
                            isScrubbing = false
                            if isPlaying {
                                player.playImmediately(atRate: playbackRate)
                            }
                        }
                )
            }
            .frame(height: 32)
            .animation(IOSMotion.adaptive(IOSMotion.microPress, reduceMotion: reduceMotion), value: isScrubbing)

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

    // MARK: - Actions & AVPlayer

    private func toggleKeepDiscard(for clip: IOSClipItem) {
        let nextStatus: ClipSelectionStatus = (selectionStatus(for: clip) == .excluded) ? .keep : .excluded
        if clipsOverride != nil {
            localDemoStatuses[clip.id] = nextStatus
        } else {
            store.setSelectionStatus(nextStatus, for: clip.id, inSession: sessionName)
        }
        if nextStatus == .keep {
            IOSHaptics.success()
            showToast(IOSLocalization.t("ios_review_toast_kept"), showsUndo: clipsOverride == nil)
        } else {
            IOSHaptics.medium()
            showToast(IOSLocalization.t("ios_review_toast_discarded"), showsUndo: clipsOverride == nil)

            if let nextTargetId = IOSClipReviewNavigationPlanner.nextClipIdAfterDiscard(
                clips: reviewClips,
                discardedClipId: clip.id,
                statusResolver: { selectionStatus(for: $0) }
            ), nextTargetId != selectedClipId {
                shouldAutoPlayOnNextSelection = true
                withAnimation(IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion)) {
                    selectedClipId = nextTargetId
                }
            }
        }
    }

    private func performUndo() {
        guard let restoredId = store.undo(inSession: sessionName) else { return }
        IOSHaptics.light()
        if selectedClipId != restoredId {
            shouldAutoPlayOnNextSelection = true
            withAnimation(IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion)) {
                selectedClipId = restoredId
                toastMessage = nil
            }
        } else {
            withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                toastMessage = nil
            }
            if player.currentItem == nil {
                loadCurrentClipIntoPlayer(autoPlay: true)
            } else if !isPlaying {
                if clipDuration > 0 && currentTime >= clipDuration - 0.08 {
                    player.seek(to: .zero)
                    currentTime = 0
                }
                player.playImmediately(atRate: playbackRate)
                isPlaying = true
            }
        }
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

    private func installPlayerObservers() {
        guard timeObserverToken == nil else { return }
        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [self] time in
            guard !isScrubbing else { return }
            let seconds = time.seconds
            if seconds.isFinite && seconds >= 0 { currentTime = seconds }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { notification in
            guard let endedItem = notification.object as? AVPlayerItem,
                  endedItem === player.currentItem else { return }
            isPlaying = false
            player.pause()
            player.seek(to: .zero)
            currentTime = 0
        }
    }

    private func teardownPlayerObservers() {
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
            timeObserverToken = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
    }

    private func loadCurrentClipIntoPlayer(autoPlay: Bool) {
        guard let clip = currentClip else {
            player.pause()
            player.replaceCurrentItem(with: nil)
            isPlaying = false
            currentTime = 0
            clipDuration = 0
            return
        }

        currentTime = 0
        clipDuration = clip.duration

        let url = clip.videoURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            player.pause()
            player.replaceCurrentItem(with: nil)
            isPlaying = false
            return
        }

        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)

        if autoPlay {
            player.playImmediately(atRate: playbackRate)
            isPlaying = true
        } else {
            player.pause()
            isPlaying = false
        }

        Task {
            await resolveVideoGeometry(for: asset, expectedClipId: clip.id)
        }
    }

    private func resolveVideoGeometry(for asset: AVAsset, expectedClipId: UUID) async {
        guard let videoTrack = try? await asset.loadTracks(withMediaType: .video).first else { return }
        let naturalSize = (try? await videoTrack.load(.naturalSize)) ?? CGSize(width: 1920, height: 1080)
        let preferredTransform = (try? await videoTrack.load(.preferredTransform)) ?? .identity
        let duration = (try? await asset.load(.duration)) ?? .zero

        let transformed = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        let uprightWidth = abs(transformed.width)
        let uprightHeight = abs(transformed.height)
        let ratio = (uprightWidth > 1 && uprightHeight > 1) ? (uprightWidth / uprightHeight) : (16.0 / 9.0)

        await MainActor.run {
            guard currentClip?.id == expectedClipId else { return }
            videoAspectRatio = min(max(ratio, 0.5), 2.4)
            if duration.seconds.isFinite && duration.seconds > 0 { clipDuration = duration.seconds }
        }
    }

    private func togglePlayPause() {
        guard currentClip != nil else { return }
        IOSHaptics.light()
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if clipDuration > 0 && currentTime >= clipDuration - 0.08 {
                player.seek(to: .zero)
                currentTime = 0
            }
            player.playImmediately(atRate: playbackRate)
            isPlaying = true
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

// MARK: - Pure Review Navigation Helper (Post-Discard Auto-Advance)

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
        if uiView.playerLayer.player !== player { uiView.playerLayer.player = player }
        uiView.playerLayer.videoGravity = .resizeAspect
    }

    final class PlayerContainerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
#endif
