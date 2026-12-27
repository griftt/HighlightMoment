#if os(iOS)
//
//  ClipReviewView.swift
//  HighlightMoment
//
//  非一级页 · Step 4 全屏沉浸审片播放器（主题橙烟熏玻璃影院 HUD）：
//  左上圆形玻璃返回键 `<` + 居中烟熏玻璃序号/时间/球员胶囊 + 右上倍速胶囊、
//  顶部烟熏玻璃撤销 Toast、底部发光主题橙进度条 + 3 键浮层（剔除/恢复 · 纯白胶囊「极速转发」 · 存相册）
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
    @State private var localDemoStatuses: [UUID: ClipSelectionStatus] = [:]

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
    @State private var fallbackPosterImage: UIImage?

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
        if clipsOverride != nil, let local = localDemoStatuses[clip.id] {
            return local
        }
        return clip.selectionStatus
    }

    var body: some View {
        let _ = localization.currentLanguage

        ZStack {
            // 纯黑影院舞台 + 极克制右上主题橙微光
            IOSObsidianAmbientCanvas(glowIntensity: 0.36)

            videoStage
                .gesture(
                    DragGesture(minimumDistance: 36, coordinateSpace: .local)
                        .onEnded { value in
                            guard abs(value.translation.width) > abs(value.translation.height) * 1.2 else { return }
                            if value.translation.width < -48 {
                                stepClip(delta: 1)
                            } else if value.translation.width > 48 {
                                stepClip(delta: -1)
                            }
                        }
                )

            VStack(spacing: 0) {
                topHUDBar

                if let toastMessage {
                    undoToastView(message: toastMessage)
                        .padding(.top, 10)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                Spacer(minLength: 0)

                if let clip = currentClip {
                    bottomHUDBar(for: clip)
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
        }
        .onDisappear {
            toastDismissTask?.cancel()
            teardownPlayerObservers()
            player.pause()
        }
        .onChange(of: currentClip?.id) { _, _ in
            loadCurrentClipIntoPlayer(autoPlay: isPlaying)
        }
    }

    // MARK: - Full-Bleed Cinema Video Stage

    private var videoStage: some View {
        ZStack {
            if let fallbackPosterImage, !isPlaying {
                Image(uiImage: fallbackPosterImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            IOSAspectVideoPlayerLayerView(player: player)
                .aspectRatio(videoAspectRatio, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Button {
                togglePlayPause()
            } label: {
                ZStack {
                    Color.clear
                    if !isPlaying {
                        Image(systemName: "play.fill")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 64, height: 64)
                            .background {
                                Circle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                                Circle().fill(Color.white.opacity(0.10))
                            }
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                Text(isPlaying ? IOSLocalization.t("ios_analysis_pause") : IOSLocalization.t("ios_analysis_resume"))
            )
        }
        .ignoresSafeArea()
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

    // MARK: - Bottom Smoked-Glass HUD (Scrubber + 3 Actions with Pure White Pill Share)

    private func bottomHUDBar(for clip: IOSClipItem) -> some View {
        let total = max(0.1, clipDuration > 0 ? clipDuration : clip.duration)
        let sliderBinding = Binding<TimeInterval>(
            get: { min(currentTime, total) },
            set: { newValue in
                currentTime = newValue
                let target = CMTime(seconds: newValue, preferredTimescale: 600)
                player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
            }
        )
        let isExcluded = currentClipStatus == .excluded
        let isSaved = savedClipIDs.contains(clip.id)

        return IOSSmokedGlassCard(cornerRadius: 24, padding: 14) {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Button { stepClip(delta: -1) } label: {
                        Image(systemName: "backward.end.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                    .disabled(currentIndex <= 0)
                    .opacity(currentIndex <= 0 ? 0.35 : 1)

                    Text(formatTimestamp(currentTime))
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(IOSDesign.textSecondary)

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
                    .tint(IOSDesign.themeOrange)

                    Text(formatTimestamp(total))
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(IOSDesign.textTertiary)

                    Button { stepClip(delta: 1) } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                    .disabled(currentIndex >= reviewClips.count - 1)
                    .opacity(currentIndex >= reviewClips.count - 1 ? 0.35 : 1)
                }

                // 3 键底部操作栏：剔除/恢复 · 纯白胶囊「极速转发」 · 存相册
                HStack(spacing: 9) {
                    Button {
                        toggleKeepDiscard(for: clip)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isExcluded ? "arrow.uturn.backward" : "trash")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text(IOSLocalization.t(isExcluded ? "ios_review_toggle_keep" : "ios_review_toggle_discard"))
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(
                        .iosAction(
                            isExcluded ? .tinted(Color(uiColor: .systemGreen)) : .destructive,
                            compact: true,
                            expandsHorizontally: true
                        )
                    )

                    Button {
                        triggerInstantShare(for: clip)
                    } label: {
                        HStack(spacing: 5) {
                            if isPreparingShare {
                                ProgressView()
                                    .tint(Color(red: 11 / 255, green: 10 / 255, blue: 10 / 255))
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 13.5, weight: .bold))
                            }
                            Text(IOSLocalization.t("ios_review_quick_share"))
                                .font(.system(size: 13.5, weight: .bold))
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.iosAction(.primary, compact: true, expandsHorizontally: true))
                    .disabled(isPreparingShare)

                    Button {
                        saveClipToPhotos(clip)
                    } label: {
                        HStack(spacing: 5) {
                            if isSavingToPhotos {
                                ProgressView().tint(.white).controlSize(.small)
                            } else {
                                Image(systemName: isSaved ? "checkmark.circle.fill" : "arrow.down.to.line")
                                    .font(.system(size: 13.5, weight: .semibold))
                            }
                            Text(IOSLocalization.t(isSaved ? "ios_review_saved_badge" : "ios_review_save_photos"))
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(
                        .iosAction(
                            isSaved ? .tinted(Color(uiColor: .systemGreen)) : .secondary,
                            compact: true,
                            expandsHorizontally: true
                        )
                    )
                    .disabled(isSavingToPhotos)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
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

    private func stepClip(delta: Int) {
        let targetIndex = currentIndex + delta
        guard reviewClips.indices.contains(targetIndex) else { return }
        IOSHaptics.light()
        withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
            selectedClipId = reviewClips[targetIndex].id
        }
    }

    private func toggleKeepDiscard(for clip: IOSClipItem) {
        let nextStatus: ClipSelectionStatus = (currentClipStatus == .excluded) ? .keep : .excluded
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
        }
    }

    private func performUndo() {
        guard let restoredId = store.undo(inSession: sessionName) else { return }
        IOSHaptics.light()
        selectedClipId = restoredId
        withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
            toastMessage = nil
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
            fallbackPosterImage = nil
            return
        }

        fallbackPosterImage = IOSThumbnailCache.image(forRelativePath: clip.relativeVideoPath)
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
