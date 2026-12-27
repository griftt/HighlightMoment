#if os(iOS)
//
//  ClipReviewView.swift
//  HighlightMoment
//
//  iOS V1 片段审核播放器（竖屏/横屏自适应 · 原始比例 AVPlayer · 播放倍速 · 拖拽进度条 · 保留/排除/撤销/导出 · 球员筛选与缩略图条）
//

import SwiftUI
import AVFoundation
import UIKit

struct ClipReviewView: View {
    let sessionName: String

    @ObservedObject private var store = IOSLibraryStore.shared
    @ObservedObject private var groupingService = IOSPlayerGroupingService.shared
    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var localization = LocalizationManager.shared

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Namespace private var filterNamespace

    @State private var selectedFilter: IOSClipFilter = .all
    @State private var selectedPlayerGroupId: String?
    @State private var selectedClipId: UUID?

    @State private var showGroupingSheet: Bool = false
    @State private var showExportSheet: Bool = false

    // Playback state
    @State private var player: AVPlayer = AVPlayer()
    @State private var isPlaying: Bool = false
    @State private var playbackRate: Float = 1.0
    @State private var currentTime: TimeInterval = 0
    @State private var clipDuration: TimeInterval = 0
    @State private var isScrubbing: Bool = false
    @State private var videoAspectRatio: CGFloat = 16.0 / 9.0
    @State private var timeObserverToken: Any?
    @State private var endObserver: NSObjectProtocol?
    @State private var showLandscapeHUD: Bool = true

    private let playbackRates: [Float] = [0.5, 1.0, 1.5, 2.0]

    private var isLandscape: Bool {
        verticalSizeClass == .compact
    }

    private var allSessionClips: [IOSClipItem] {
        store.clips(inSession: sessionName, filter: .all, playerGroupId: nil)
    }

    private var visibleClips: [IOSClipItem] {
        store.clips(
            inSession: sessionName,
            filter: selectedFilter,
            playerGroupId: selectedPlayerGroupId
        )
    }

    private var currentClip: IOSClipItem? {
        if let selectedClipId,
           let match = visibleClips.first(where: { $0.id == selectedClipId }) {
            return match
        }
        return visibleClips.first
    }

    private var players: [IOSPlayerGroup] {
        store.players(inSession: sessionName)
    }

    private var canUndoInSession: Bool {
        let _ = store.undoRevision
        return store.canUndo(inSession: sessionName)
    }

    var body: some View {
        let _ = localization.currentLanguage
        let isDark = colorScheme == .dark
        let palette = theme.palette

        GeometryReader { proxy in
            ZStack {
                if isLandscape {
                    Color.black.ignoresSafeArea()
                    landscapeLayout(size: proxy.size, palette: palette)
                } else {
                    IOSGlassBackground()
                    portraitLayout(size: proxy.size, isDark: isDark, palette: palette)
                }
            }
        }
        .navigationTitle(sessionName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(isLandscape ? .hidden : .visible, for: .navigationBar)
        .toolbar {
            if !isLandscape {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        IOSHaptics.light()
                        showGroupingSheet = true
                    } label: {
                        Image(systemName: groupingService.isRunning ? "person.2.wave.2.fill" : "person.2.fill")
                            .font(.body.weight(.semibold))
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel(Text(IOSLocalization.t("ios_grouping_title")))
                }
            }
        }
        .sheet(isPresented: $showGroupingSheet) {
            ShooterGroupingView(
                sessionName: sessionName,
                currentClipId: currentClip?.id,
                selectedPlayerGroupId: $selectedPlayerGroupId
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showExportSheet) {
            ExportHighlightSheet(
                sessionName: sessionName,
                selectedClip: currentClip
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .onAppear {
            syncInitialSelection()
            installPlayerObservers()
            loadCurrentClipIntoPlayer(autoPlay: false)
        }
        .onDisappear {
            teardownPlayerObservers()
            player.pause()
        }
        .onChange(of: visibleClips.map(\.id)) { _, newIDs in
            if let currentId = selectedClipId, !newIDs.contains(currentId) {
                selectedClipId = newIDs.first
            } else if selectedClipId == nil {
                selectedClipId = newIDs.first
            }
        }
        .onChange(of: currentClip?.id) { _, _ in
            loadCurrentClipIntoPlayer(autoPlay: isPlaying)
        }
    }

    // MARK: - Portrait Layout

    private func portraitLayout(
        size: CGSize,
        isDark: Bool,
        palette: ThemePalette
    ) -> some View {
        let maxStageHeight = max(210, min(size.height * 0.37, 340))

        return VStack(spacing: 10) {
            // Video stage + playback bar
            if let clip = currentClip {
                VStack(spacing: 8) {
                    videoStage(for: clip, palette: palette)
                        .frame(maxWidth: .infinity, maxHeight: maxStageHeight)
                        .padding(.horizontal, 14)

                    playbackControlsBar(for: clip, isDark: isDark, palette: palette)
                        .padding(.horizontal, 14)
                }
            } else {
                emptyFilterState(isDark: isDark, palette: palette)
                    .frame(maxWidth: .infinity, maxHeight: maxStageHeight)
                    .padding(.horizontal, 14)
            }

            // Filter pills + quick player filter bar
            VStack(spacing: 8) {
                filterPillsBar(isDark: isDark, palette: palette)
                    .padding(.horizontal, 14)

                playerFilterStrip(isDark: isDark, palette: palette)
            }

            // Horizontal thumbnail strip
            thumbnailStrip(isDark: isDark, palette: palette)

            Spacer(minLength: 0)

            // Large touch-friendly action dock
            actionDock(isDark: isDark, palette: palette)
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
        }
        .padding(.top, 6)
    }

    // MARK: - Landscape Layout

    private func landscapeLayout(
        size: CGSize,
        palette: ThemePalette
    ) -> some View {
        ZStack {
            if let clip = currentClip {
                IOSAspectVideoPlayerLayerView(player: player)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        togglePlayPause()
                    }
                    .onLongPressGesture(minimumDuration: 0.25) {
                        withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                            showLandscapeHUD.toggle()
                        }
                    }

                if showLandscapeHUD {
                    VStack {
                        // Top translucent HUD
                        HStack(spacing: 12) {
                            Button {
                                dismiss()
                            } label: {
                                Image(systemName: "chevron.backward")
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 44, height: 44)
                                    .background(.ultraThinMaterial, in: Circle())
                            }

                            clipHeaderBadge(clip: clip, palette: palette)

                            Spacer()

                            speedPillButton(isDark: true, palette: palette)

                            Button {
                                IOSHaptics.light()
                                showGroupingSheet = true
                            } label: {
                                Image(systemName: "person.2.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 44, height: 44)
                                    .background(.ultraThinMaterial, in: Circle())
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 10)

                        Spacer()

                        // Bottom translucent HUD dock
                        IOSGlassCard(cornerRadius: 20, padding: 12) {
                            VStack(spacing: 8) {
                                playbackControlsBar(for: clip, isDark: true, palette: palette)
                                actionDock(isDark: true, palette: palette)
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.bottom, 10)
                    }
                    .transition(.opacity)
                }
            } else {
                emptyFilterState(isDark: true, palette: palette)
                    .padding(24)
            }
        }
    }

    // MARK: - Video Stage & Playback Controls

    private func videoStage(for clip: IOSClipItem, palette: ThemePalette) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

        return ZStack {
            Color.black

            IOSAspectVideoPlayerLayerView(player: player)
                .aspectRatio(videoAspectRatio, contentMode: .fit)

            // Center Play/Pause tap target
            Button {
                togglePlayPause()
            } label: {
                ZStack {
                    Color.clear
                    if !isPlaying {
                        Image(systemName: "play.fill")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 58, height: 58)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white.opacity(0.32), lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(isPlaying ? IOSLocalization.t("ios_analysis_pause") : IOSLocalization.t("ios_analysis_resume")))
        }
        .aspectRatio(videoAspectRatio, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
        )
        .overlay(alignment: .topLeading) {
            clipHeaderBadge(clip: clip, palette: palette)
                .padding(10)
        }
        .overlay(alignment: .topTrailing) {
            if let playerName = clip.displayPlayerName {
                HStack(spacing: 6) {
                    if let slot = playerSlot(for: clip.playerGroupId) {
                        BilliardBallBadge(number: slot, isSelected: true, diameter: 18)
                    }
                    Text(playerName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8)
                )
                .padding(10)
            }
        }
        .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
    }

    private func clipHeaderBadge(clip: IOSClipItem, palette: ThemePalette) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusColor(for: clip.selectionStatus))
                .frame(width: 8, height: 8)
            Text(clip.displayClipLabel)
                .font(.caption.weight(.bold))
                .monospacedDigit()
            Text("·")
                .opacity(0.65)
            Text(statusText(for: clip.selectionStatus))
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8)
        )
    }

    private func playbackControlsBar(
        for clip: IOSClipItem,
        isDark: Bool,
        palette: ThemePalette
    ) -> some View {
        let total = max(0.1, clipDuration > 0 ? clipDuration : clip.duration)
        let sliderBinding = Binding<TimeInterval>(
            get: { min(currentTime, total) },
            set: { newValue in
                currentTime = newValue
                let target = CMTime(seconds: newValue, preferredTimescale: 600)
                player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
            }
        )

        return HStack(spacing: 10) {
            Button {
                togglePlayPause()
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(isDark ? .white : .primary)
                    .frame(width: 44, height: 44)
                    .background(
                        Circle()
                            .fill(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06))
                    )
            }
            .buttonStyle(.plain)

            Text(formatTimestamp(currentTime))
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(isDark ? .white.opacity(0.88) : .secondary)

            Slider(
                value: sliderBinding,
                in: 0...total,
                onEditingChanged: { editing in
                    isScrubbing = editing
                    if !editing && isPlaying {
                        player.playImmediately(atRate: playbackRate)
                    }
                }
            )
            .tint(palette.accent)
            .frame(minHeight: 44)

            Text(formatTimestamp(total))
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(isDark ? .white.opacity(0.75) : .secondary)

            speedPillButton(isDark: isDark, palette: palette)
        }
    }

    private func speedPillButton(isDark: Bool, palette: ThemePalette) -> some View {
        Menu {
            ForEach(playbackRates, id: \.self) { rate in
                Button {
                    IOSHaptics.light()
                    playbackRate = rate
                    if isPlaying {
                        player.playImmediately(atRate: rate)
                    }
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
                .font(.caption.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(isDark ? .white : palette.accentDeep)
                .padding(.horizontal, 10)
                .frame(minWidth: 48, minHeight: 44)
                .background(
                    Capsule(style: .continuous)
                        .fill(palette.accent.opacity(isDark ? 0.24 : 0.14))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(palette.accentLight.opacity(0.38), lineWidth: 1)
                )
        }
        .accessibilityLabel(Text(IOSLocalization.t("ios_review_speed_label")))
    }

    // MARK: - Filters & Player Bar

    private func filterPillsBar(isDark: Bool, palette: ThemePalette) -> some View {
        HStack(spacing: 6) {
            ForEach(IOSClipFilter.allCases) { filter in
                let isSelected = selectedFilter == filter
                let count = countForFilter(filter)

                Button {
                    guard selectedFilter != filter else { return }
                    IOSHaptics.light()
                    withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                        selectedFilter = filter
                        selectedClipId = visibleClips.first?.id
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(IOSLocalization.t(filter.titleKey))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text("\(count)")
                            .monospacedDigit()
                            .opacity(0.78)
                    }
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(
                        isSelected
                            ? (isDark ? .white : palette.accentDeep)
                            : .secondary
                    )
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 6)
                    .background {
                        if isSelected {
                            Capsule(style: .continuous)
                                .fill(palette.accent.opacity(isDark ? 0.28 : 0.16))
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(palette.accentLight.opacity(0.45), lineWidth: 1)
                                )
                                .matchedGeometryEffect(id: "reviewFilterPill", in: filterNamespace)
                        }
                    }
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            Capsule(style: .continuous)
                .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.05))
        )
    }

    private func playerFilterStrip(isDark: Bool, palette: ThemePalette) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    IOSHaptics.light()
                    showGroupingSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: groupingService.isRunning ? "person.2.wave.2" : "sparkles")
                            .font(.caption.weight(.semibold))
                        Text(
                            players.isEmpty
                                ? IOSLocalization.t("ios_grouping_cta")
                                : IOSLocalization.t("ios_grouping_title")
                        )
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    }
                    .foregroundStyle(isDark ? .white : palette.accentDeep)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(
                        Capsule(style: .continuous)
                            .fill(palette.accent.opacity(isDark ? 0.24 : 0.14))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(palette.accentLight.opacity(0.40), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)

                if !players.isEmpty {
                    let allSelected = selectedPlayerGroupId == nil
                    Button {
                        IOSHaptics.light()
                        withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                            selectedPlayerGroupId = nil
                        }
                    } label: {
                        Text(IOSLocalization.t("ios_grouping_all_players"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(allSelected ? (isDark ? .white : palette.accentDeep) : .secondary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(
                                        allSelected
                                            ? palette.accent.opacity(isDark ? 0.22 : 0.14)
                                            : (isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.05))
                                    )
                            )
                    }
                    .buttonStyle(.plain)

                    ForEach(players) { player in
                        let selected = selectedPlayerGroupId == player.groupId
                        Button {
                            IOSHaptics.light()
                            withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                                selectedPlayerGroupId = selected ? nil : player.groupId
                            }
                        } label: {
                            HStack(spacing: 6) {
                                BilliardBallBadge(
                                    number: player.slot,
                                    isSelected: selected,
                                    diameter: 18
                                )
                                Text(player.displayName)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(isDark ? .white : .primary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 11)
                            .frame(minHeight: 44)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(
                                        selected
                                            ? palette.accent.opacity(isDark ? 0.28 : 0.16)
                                            : (isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.05))
                                    )
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(
                                        selected ? palette.accentLight.opacity(0.50) : Color.white.opacity(0.14),
                                        lineWidth: 1
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 14)
        }
    }

    // MARK: - Horizontal Thumbnail Strip

    private func thumbnailStrip(isDark: Bool, palette: ThemePalette) -> some View {
        ScrollViewReader { scrollProxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(visibleClips) { clip in
                        let isSelected = currentClip?.id == clip.id
                        Button {
                            IOSHaptics.light()
                            withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                                selectedClipId = clip.id
                            }
                        } label: {
                            ClipStripThumbnailCard(
                                clip: clip,
                                playerSlot: playerSlot(for: clip.playerGroupId),
                                statusColor: statusColor(for: clip.selectionStatus),
                                isSelected: isSelected,
                                accent: palette.accentLight
                            )
                        }
                        .buttonStyle(.plain)
                        .id(clip.id)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 2)
            }
            .frame(height: 66)
            .onChange(of: currentClip?.id) { _, targetId in
                guard let targetId else { return }
                withAnimation(IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion)) {
                    scrollProxy.scrollTo(targetId, anchor: .center)
                }
            }
        }
    }

    // MARK: - Action Dock (48pt+ buttons)

    private func actionDock(isDark: Bool, palette: ThemePalette) -> some View {
        HStack(spacing: 10) {
            Button {
                commitSelection(.excluded)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "xmark")
                        .font(.body.weight(.bold))
                    Text(IOSLocalization.t("ios_review_action_reject"))
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.iosGlass(.destructive, haptic: false))
            .disabled(currentClip == nil)

            Button {
                commitSelection(.keep)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.bold))
                    Text(IOSLocalization.t("ios_review_action_keep"))
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.iosGlass(.tinted(.neonGreen), haptic: false))
            .disabled(currentClip == nil)

            Button {
                performUndo()
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.body.weight(.semibold))
                    Text(IOSLocalization.t("ios_review_action_undo"))
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.iosGlass(.secondary, haptic: false))
            .disabled(!canUndoInSession)

            Button {
                IOSHaptics.light()
                showExportSheet = true
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.body.weight(.semibold))
                    Text(IOSLocalization.t("ios_review_action_export"))
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.iosGlass(.primary))
            .disabled(allSessionClips.isEmpty)
        }
    }

    private func emptyFilterState(isDark: Bool, palette: ThemePalette) -> some View {
        IOSGlassCard(cornerRadius: 20, padding: 20) {
            VStack(spacing: 14) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.largeTitle)
                    .foregroundStyle(palette.accentLight)
                Text(IOSLocalization.t("ios_review_empty_filter"))
                    .font(.subheadline)
                    .foregroundStyle(isDark ? .white : .primary)
                    .multilineTextAlignment(.center)
                Button(IOSLocalization.t("ios_review_clear_filter")) {
                    IOSHaptics.light()
                    withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                        selectedFilter = .all
                        selectedPlayerGroupId = nil
                        selectedClipId = store.clips(inSession: sessionName).first?.id
                    }
                }
                .buttonStyle(.iosGlass(.secondary, compact: true))
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Review Mutations & Undo

    private func commitSelection(_ newStatus: ClipSelectionStatus) {
        guard let clip = currentClip else { return }

        // 计算在当前过滤条件下的下一条候选片段（Reject / Keep 在 Keep / Pending 筛选下自动推进）
        let listBefore = visibleClips
        let currentIndex = listBefore.firstIndex(where: { $0.id == clip.id })
        let nextCandidateId: UUID?
        if selectedFilter != .all, let idx = currentIndex {
            if idx + 1 < listBefore.count {
                nextCandidateId = listBefore[idx + 1].id
            } else if idx - 1 >= 0 {
                nextCandidateId = listBefore[idx - 1].id
            } else {
                nextCandidateId = nil
            }
        } else {
            nextCandidateId = clip.id
        }

        if newStatus == .keep {
            IOSHaptics.success()
        } else {
            IOSHaptics.medium()
        }

        withAnimation(IOSMotion.adaptive(IOSMotion.bouncy, reduceMotion: reduceMotion)) {
            store.setSelectionStatus(newStatus, for: clip.id, inSession: sessionName)
            selectedClipId = nextCandidateId ?? visibleClips.first?.id
        }
    }

    private func performUndo() {
        guard canUndoInSession else { return }
        guard let restoredId = store.undo(inSession: sessionName) else { return }

        IOSHaptics.light()
        withAnimation(IOSMotion.adaptive(IOSMotion.bouncy, reduceMotion: reduceMotion)) {
            if !visibleClips.contains(where: { $0.id == restoredId }) {
                selectedFilter = .all
                selectedPlayerGroupId = nil
            }
            selectedClipId = restoredId
        }
    }

    // MARK: - AVPlayer Lifecycle

    private func syncInitialSelection() {
        if selectedClipId == nil {
            selectedClipId = visibleClips.first?.id
        }
    }

    private func installPlayerObservers() {
        guard timeObserverToken == nil else { return }
        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [self] time in
            guard !isScrubbing else { return }
            let seconds = time.seconds
            if seconds.isFinite && seconds >= 0 {
                currentTime = seconds
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { notification in
            guard let endedItem = notification.object as? AVPlayerItem,
                  endedItem === player.currentItem else {
                return
            }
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

        let url = clip.videoURL
        currentTime = 0
        clipDuration = clip.duration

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
        guard let videoTrack = try? await asset.loadTracks(withMediaType: .video).first else {
            return
        }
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
            if duration.seconds.isFinite && duration.seconds > 0 {
                clipDuration = duration.seconds
            }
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

    // MARK: - Helpers

    private func countForFilter(_ filter: IOSClipFilter) -> Int {
        store.clips(
            inSession: sessionName,
            filter: filter,
            playerGroupId: selectedPlayerGroupId
        ).count
    }

    private func playerSlot(for groupId: String?) -> Int? {
        guard let groupId else { return nil }
        return players.first(where: { $0.groupId == groupId })?.slot
    }

    private func statusColor(for status: ClipSelectionStatus) -> Color {
        switch status {
        case .keep: return .neonGreen
        case .pending: return .brandOrange
        case .excluded: return .brandRed
        }
    }

    private func statusText(for status: ClipSelectionStatus) -> String {
        switch status {
        case .keep: return IOSLocalization.t("ios_review_status_keep")
        case .pending: return IOSLocalization.t("ios_review_status_pending")
        case .excluded: return IOSLocalization.t("ios_review_status_excluded")
        }
    }

    private func formatTimestamp(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func formatRate(_ rate: Float) -> String {
        if abs(rate - 1.0) < 0.01 { return "1x" }
        if abs(rate - 2.0) < 0.01 { return "2x" }
        return String(format: "%.1fx", rate)
    }
}

// MARK: - Aspect-Preserving AVPlayerLayer Wrapper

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

    final class PlayerContainerView: UIView {
        override class var layerClass: AnyClass {
            AVPlayerLayer.self
        }

        var playerLayer: AVPlayerLayer {
            layer as! AVPlayerLayer
        }
    }
}

// MARK: - Horizontal Strip Thumbnail Card

private struct ClipStripThumbnailCard: View {
    let clip: IOSClipItem
    let playerSlot: Int?
    let statusColor: Color
    let isSelected: Bool
    let accent: Color

    @State private var thumbnail: UIImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        ZStack {
            Color.black.opacity(0.65)

            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "film")
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.5))
            }
        }
        .frame(width: 92, height: 56)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                isSelected ? accent : Color.white.opacity(0.22),
                lineWidth: isSelected ? 2.2 : 1
            )
        )
        .overlay(alignment: .topLeading) {
            HStack(spacing: 4) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 7, height: 7)
                Text("#\(clip.clipNumber)")
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.black.opacity(0.58), in: Capsule(style: .continuous))
            .padding(4)
        }
        .overlay(alignment: .bottomTrailing) {
            if let playerSlot {
                BilliardBallBadge(number: playerSlot, isSelected: isSelected, diameter: 18)
                    .padding(4)
            }
        }
        .opacity(clip.selectionStatus == .excluded && !isSelected ? 0.55 : 1.0)
        .scaleEffect(isSelected ? 1.03 : 1.0)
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
            generator.maximumSize = CGSize(width: 240, height: 240)
            let targetTime = CMTime(seconds: 0.35, preferredTimescale: 600)
            if let result = try? await generator.image(at: targetTime) {
                return UIImage(cgImage: result.image)
            }
            if let fallback = try? await generator.image(at: .zero) {
                return UIImage(cgImage: fallback.image)
            }
            return nil
        }.value

        if let loaded {
            IOSThumbnailCache.setImage(loaded, forRelativePath: clip.relativeVideoPath)
        }
        if !Task.isCancelled {
            thumbnail = loaded
        }
    }
}
#endif
