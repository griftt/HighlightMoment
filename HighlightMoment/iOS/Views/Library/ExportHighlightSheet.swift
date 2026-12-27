#if os(iOS)
//
//  ExportHighlightSheet.swift
//  HighlightMoment
//
//  非一级页 · Step 5 导出与分享完成（主题橙烟熏玻璃）：
//  确认态与完成态左上角均配圆形玻璃返回键 `<`、电影感封面 + 原比例高清徽标、
//  烟熏玻璃导出参数明细、纯白胶囊「开始导出并存相册」、完成态橙环勾选与一键分享球友面板
//

import SwiftUI
import AVFoundation
import UIKit

struct ExportHighlightSheet: View {
    let sessionName: String
    let selectedClip: IOSClipItem?
    let demoClipsOverride: [IOSClipItem]?
    let demoPlayersOverride: [IOSPlayerGroup]?
    let onNavigateToHighlights: (() -> Void)?

    @ObservedObject private var store = IOSLibraryStore.shared
    @ObservedObject private var exportService = IOSPhotoLibraryExportService.shared
    @ObservedObject private var localization = LocalizationManager.shared

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var scope: IOSExportScope
    @State private var selectedPlayerGroupId: String?
    @State private var preparedURL: URL?
    @State private var preparedSignature: String?
    @State private var isSavingToPhotos: Bool = false
    @State private var savedToPhotos: Bool = false
    @State private var statusBanner: StatusBanner?
    @State private var sharePayload: IOSSharePayload?

    private struct StatusBanner: Equatable {
        enum Kind { case success, warning, error }
        let kind: Kind
        let message: String
    }

    init(
        sessionName: String,
        selectedClip: IOSClipItem?,
        initialScope: IOSExportScope? = nil,
        initialPlayerGroupId: String? = nil,
        demoClipsOverride: [IOSClipItem]? = nil,
        demoPlayersOverride: [IOSPlayerGroup]? = nil,
        onNavigateToHighlights: (() -> Void)? = nil
    ) {
        self.sessionName = sessionName
        self.selectedClip = selectedClip
        self.demoClipsOverride = demoClipsOverride
        self.demoPlayersOverride = demoPlayersOverride
        self.onNavigateToHighlights = onNavigateToHighlights
        let resolvedScope = initialScope ?? (selectedClip != nil ? .singleClip : .fullGame)
        self._scope = State(initialValue: resolvedScope)
        self._selectedPlayerGroupId = State(initialValue: initialPlayerGroupId ?? selectedClip?.playerGroupId)
    }

    private var players: [IOSPlayerGroup] {
        if let demoPlayersOverride { return demoPlayersOverride }
        return store.players(inSession: sessionName)
    }

    private var effectivePlayerGroupId: String? {
        if let selectedPlayerGroupId,
           players.contains(where: { $0.groupId == selectedPlayerGroupId }) {
            return selectedPlayerGroupId
        }
        return players.first?.groupId
    }

    private var availableScopes: [IOSExportScope] {
        var list: [IOSExportScope] = []
        if selectedClip != nil { list.append(.singleClip) }
        list.append(.fullGame)
        if !players.isEmpty { list.append(.perPlayer) }
        return list
    }

    private var targetClips: [IOSClipItem] {
        if let demoClipsOverride {
            return IOSExportPlanner.makePlan(
                clips: demoClipsOverride,
                scope: scope,
                sessionName: sessionName,
                selectedClip: selectedClip,
                playerGroupId: effectivePlayerGroupId,
                requestedAspectMode: .original
            ).clips
        }
        return exportService.clips(
            for: scope,
            sessionName: sessionName,
            selectedClip: selectedClip,
            playerGroupId: effectivePlayerGroupId,
            in: store
        )
    }

    private var totalDuration: TimeInterval {
        targetClips.reduce(0) { $0 + $1.duration }
    }

    private var currentSignature: String {
        let ids = targetClips.map(\.id.uuidString).joined(separator: ",")
        return "\(scope.rawValue)|\(effectivePlayerGroupId ?? "")|\(ids)"
    }

    private var isPreparedForCurrentSelection: Bool {
        preparedURL != nil && preparedSignature == currentSignature
    }

    private var isBusy: Bool {
        exportService.isExporting || isSavingToPhotos
    }

    var body: some View {
        let _ = localization.currentLanguage

        ZStack(alignment: .bottom) {
            IOSObsidianAmbientCanvas(glowIntensity: 0.80)

            VStack(spacing: 0) {
                topNavBar

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 16) {
                        if isPreparedForCurrentSelection {
                            completionStateContent
                        } else {
                            confirmStateContent
                        }

                        if exportService.isExporting || isSavingToPhotos {
                            progressCard
                        }

                        if let statusBanner {
                            bannerCard(statusBanner)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 118)
                }
            }

            bottomActionBar
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(isBusy)
        .sheet(item: $sharePayload) { payload in
            IOSShareSheet(items: payload.items)
                .presentationDetents([.medium, .large])
        }
        .onAppear {
            if selectedPlayerGroupId == nil {
                selectedPlayerGroupId = selectedClip?.playerGroupId ?? players.first?.groupId
            }
        }
        .onChange(of: currentSignature) { _, newSignature in
            if preparedSignature != newSignature {
                preparedURL = nil
                preparedSignature = nil
                savedToPhotos = false
            }
            statusBanner = nil
        }
    }

    // MARK: - Top Navigation Bar (Always Has Left Circular Glass Back Button <)

    private var topNavBar: some View {
        HStack {
            IOSGlassCircleButton(
                systemImage: "chevron.left",
                accessibilityLabel: IOSLocalization.t("ios_common_close")
            ) {
                if !isBusy { dismiss() }
            }
            .opacity(isBusy ? 0.4 : 1)
            .disabled(isBusy)

            Spacer()

            Text(IOSLocalization.t("ios_export_title"))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(IOSDesign.textPrimary)

            Spacer()

            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    // MARK: - Confirm State

    private var confirmStateContent: some View {
        VStack(spacing: 14) {
            // 电影感封面卡 + 原比例高清角标
            let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
            ZStack(alignment: .bottomLeading) {
                ExportCoverPreview(clip: targetClips.first)
                LinearGradient(
                    colors: [.clear, IOSDesign.obsidianBg.opacity(0.88)],
                    startPoint: .center,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text(IOSLocalization.t("ios_v3_export_badge_hd"))
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(IOSDesign.themeOrangeSoftText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(IOSDesign.themeOrange.opacity(0.24), in: Capsule(style: .continuous))
                        .overlay(Capsule(style: .continuous).strokeBorder(IOSDesign.glassBorderHighlight, lineWidth: 0.75))

                    Text(sessionName)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .padding(14)
            }
            .aspectRatio(16.0 / 9.5, contentMode: .fit)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.16), lineWidth: 1))

            // 导出范围选择
            if availableScopes.count > 1 || scope == .perPlayer {
                IOSSmokedGlassCard(cornerRadius: 18, padding: 14) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(IOSLocalization.t("ios_export_scope_label"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(IOSDesign.textSecondary)

                        if availableScopes.count > 1 {
                            Picker(
                                IOSLocalization.t("ios_export_scope_label"),
                                selection: Binding(
                                    get: { scope },
                                    set: { newScope in
                                        guard !isBusy, scope != newScope else { return }
                                        IOSHaptics.light()
                                        scope = newScope
                                    }
                                )
                            ) {
                                ForEach(availableScopes) { item in
                                    Text(IOSLocalization.t(item.titleKey)).tag(item)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .disabled(isBusy)
                        }

                        if scope == .perPlayer && !players.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(players) { player in
                                        let selected = effectivePlayerGroupId == player.groupId
                                        Button {
                                            guard !isBusy else { return }
                                            IOSHaptics.light()
                                            selectedPlayerGroupId = player.groupId
                                        } label: {
                                            Text("\(player.displayName) · \(player.clipCount)")
                                                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                                .monospacedDigit()
                                                .foregroundStyle(selected ? .white : IOSDesign.textSecondary)
                                                .padding(.horizontal, 12)
                                                .frame(height: 32)
                                                .background(
                                                    selected ? IOSDesign.themeOrange.opacity(0.24) : IOSDesign.glassFill,
                                                    in: Capsule(style: .continuous)
                                                )
                                                .overlay(
                                                    Capsule(style: .continuous)
                                                        .strokeBorder(selected ? IOSDesign.glassBorderHighlight : IOSDesign.glassBorder, lineWidth: 1)
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // 烟熏玻璃规格明细卡
            IOSSmokedGlassCard(cornerRadius: 18, padding: 0) {
                VStack(spacing: 0) {
                    specRow(
                        label: IOSLocalization.t("ios_export_scope_label"),
                        value: targetClips.isEmpty
                            ? IOSLocalization.t("ios_export_no_clips")
                            : IOSLocalization.t("ios_export_summary", targetClips.count, formattedDuration(totalDuration)),
                        isError: targetClips.isEmpty
                    )
                    Divider().background(IOSDesign.hairline).padding(.leading, 15)
                    specRow(
                        label: IOSLocalization.t("ios_export_aspect_badge"),
                        value: IOSLocalization.t("ios_v3_export_badge_hd"),
                        isHighlighted: true
                    )
                }
            }

            Text(IOSLocalization.t("ios_export_aspect_desc"))
                .font(.system(size: 12))
                .foregroundStyle(IOSDesign.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
    }

    private func specRow(
        label: String,
        value: String,
        isHighlighted: Bool = false,
        isError: Bool = false
    ) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13.5))
                .foregroundStyle(IOSDesign.textSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 13.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(
                    isError ? Color(red: 1.0, green: 0.42, blue: 0.39) :
                    (isHighlighted ? IOSDesign.themeOrangeWarm : IOSDesign.textPrimary)
                )
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
    }

    // MARK: - Completion & Viral Share State

    private var completionStateContent: some View {
        VStack(spacing: 16) {
            IOSSmokedGlassCard(cornerRadius: 20, padding: 24, highlighted: true) {
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .strokeBorder(IOSDesign.themeOrange, lineWidth: 2.5)
                            .frame(width: 60, height: 60)
                            .background(IOSDesign.themeOrange.opacity(0.18), in: Circle())
                            .shadow(color: IOSDesign.themeOrange.opacity(0.45), radius: 14)

                        Image(systemName: "checkmark")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.white)
                    }

                    Text(IOSLocalization.t(savedToPhotos ? "ios_v3_export_saved_title" : "ios_export_complete_title"))
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(IOSDesign.textPrimary)

                    Text(IOSLocalization.t("ios_export_summary", targetClips.count, formattedDuration(totalDuration)))
                        .font(.system(size: 13))
                        .monospacedDigit()
                        .foregroundStyle(IOSDesign.textSecondary)
                }
                .frame(maxWidth: .infinity)
            }

            if let preparedURL {
                IOSSmokedGlassCard(cornerRadius: 18, padding: 14) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(IOSLocalization.t("ios_export_share_friends"))
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(IOSDesign.textPrimary)

                        HStack(spacing: 10) {
                            shareTile(title: IOSLocalization.t("ios_v3_share_wechat"), icon: "message.fill", tint: Color(red: 0.06, green: 0.72, blue: 0.50), url: preparedURL)
                            shareTile(title: IOSLocalization.t("ios_v3_share_douyin"), icon: "music.note", tint: Color.white.opacity(0.24), url: preparedURL)
                            shareTile(title: IOSLocalization.t("ios_v3_share_airdrop"), icon: "airplayaudio", tint: Color(red: 0.23, green: 0.51, blue: 0.96), url: preparedURL)
                            shareTile(title: IOSLocalization.t("ios_v3_share_system"), icon: "square.and.arrow.up", tint: IOSDesign.themeOrange, url: preparedURL)
                        }
                    }
                }
            }
        }
    }

    private func shareTile(title: String, icon: String, tint: Color, url: URL) -> some View {
        Button {
            IOSHaptics.light()
            sharePayload = IOSSharePayload(items: [url])
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(tint.opacity(0.32), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
                    )
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(IOSDesign.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Progress & Status Cards

    private var progressCard: some View {
        let percent = Int((exportService.exportProgress * 100).rounded())
        return IOSSmokedGlassCard(cornerRadius: 16, padding: 14, highlighted: true) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(IOSLocalization.t("ios_export_preparing", percent))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(IOSDesign.textPrimary)
                    Spacer()
                    ProgressView().tint(IOSDesign.themeOrange).controlSize(.small)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous).fill(Color.white.opacity(0.14))
                        Capsule(style: .continuous)
                            .fill(LinearGradient(colors: [IOSDesign.themeOrange, IOSDesign.themeOrangeSoftText], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(8, geo.size.width * min(max(exportService.exportProgress, 0.05), 1.0)))
                            .shadow(color: IOSDesign.themeOrange.opacity(0.5), radius: 6)
                    }
                }
                .frame(height: 5)
            }
        }
    }

    private func bannerCard(_ banner: StatusBanner) -> some View {
        let tint: Color
        let icon: String
        switch banner.kind {
        case .success: tint = Color(uiColor: .systemGreen); icon = "checkmark.circle.fill"
        case .warning: tint = IOSDesign.themeOrangeWarm; icon = "exclamationmark.triangle.fill"
        case .error: tint = Color(red: 1.0, green: 0.42, blue: 0.39); icon = "xmark.octagon.fill"
        }

        return IOSSmokedGlassCard(cornerRadius: 14, padding: 12) {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(tint)
                Text(banner.message)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(IOSDesign.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - Bottom Pure White Pill CTA

    private var bottomActionBar: some View {
        VStack(spacing: 10) {
            if isPreparedForCurrentSelection {
                Button {
                    IOSHaptics.light()
                    if let onNavigateToHighlights {
                        onNavigateToHighlights()
                    } else {
                        dismiss()
                    }
                } label: {
                    Text(IOSLocalization.t("ios_v3_export_back_to_games"))
                }
                .buttonStyle(.iosAction(.primary, expandsHorizontally: true))
            } else {
                Button {
                    Task { await runExportAndSave() }
                } label: {
                    Text(IOSLocalization.t("ios_v3_export_start_and_save"))
                }
                .buttonStyle(.iosAction(.primary, expandsHorizontally: true))
                .disabled(targetClips.isEmpty || isBusy)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 16)
        .background(
            LinearGradient(
                stops: [
                    .init(color: IOSDesign.obsidianBg.opacity(0), location: 0.0),
                    .init(color: IOSDesign.obsidianBg.opacity(0.92), location: 0.36),
                    .init(color: IOSDesign.obsidianBg, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }

    // MARK: - Export Actions

    @discardableResult
    private func prepareExportIfNeeded() async -> URL? {
        if isPreparedForCurrentSelection, let preparedURL,
           FileManager.default.fileExists(atPath: preparedURL.path) {
            return preparedURL
        }

        let signature = currentSignature
        let clipsSnapshot = targetClips
        guard !clipsSnapshot.isEmpty else {
            statusBanner = StatusBanner(kind: .error, message: IOSLocalization.t("ios_export_no_clips"))
            return nil
        }

        statusBanner = nil
        do {
            let url = try await exportService.prepareExportURL(
                clips: clipsSnapshot,
                fileNamePrefix: exportFilePrefix()
            )
            withAnimation(IOSMotion.adaptive(IOSMotion.bouncy, reduceMotion: reduceMotion)) {
                preparedURL = url
                preparedSignature = signature
            }
            IOSHaptics.success()
            return url
        } catch {
            IOSHaptics.warning()
            withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                statusBanner = StatusBanner(kind: .error, message: error.localizedDescription)
            }
            return nil
        }
    }

    private func runExportAndSave() async {
        guard !isBusy else { return }
        guard await prepareExportIfNeeded() != nil else { return }
        await saveToPhotos()
    }

    private func saveToPhotos() async {
        guard !isBusy else { return }
        isSavingToPhotos = true
        defer { isSavingToPhotos = false }
        guard let url = await prepareExportIfNeeded() else { return }
        do {
            try await exportService.saveToPhotoLibrary(url: url)
            IOSHaptics.success()
            withAnimation(IOSMotion.adaptive(IOSMotion.bouncy, reduceMotion: reduceMotion)) {
                savedToPhotos = true
                statusBanner = StatusBanner(kind: .success, message: IOSLocalization.t("ios_export_photos_success"))
            }
        } catch let exportError as IOSExportError {
            IOSHaptics.warning()
            let kind: StatusBanner.Kind = exportError == .photoLibraryPermissionDenied ? .warning : .error
            statusBanner = StatusBanner(kind: kind, message: exportError.localizedDescription)
        } catch {
            IOSHaptics.warning()
            statusBanner = StatusBanner(kind: .error, message: error.localizedDescription)
        }
    }

    private func exportFilePrefix() -> String {
        switch scope {
        case .singleClip:
            if let clip = targetClips.first { return "\(sessionName)_Goal\(clip.clipNumber)" }
            return sessionName
        case .fullGame:
            return "\(sessionName)_Highlights"
        case .perPlayer:
            if let player = players.first(where: { $0.groupId == effectivePlayerGroupId }) {
                return "\(sessionName)_\(player.displayName)"
            }
            return sessionName
        }
    }

    private func formattedDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct ExportCoverPreview: View {
    let clip: IOSClipItem?
    @State private var image: UIImage?

    var body: some View {
        Color(red: 20.0 / 255.0, green: 14.0 / 255.0, blue: 10.0 / 255.0)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    IOSHoopBrandMark(size: 52).opacity(0.6)
                }
            }
            .clipped()
            .task(id: clip?.relativeVideoPath) {
            guard let clip else { return }
            if let cached = IOSThumbnailCache.image(forRelativePath: clip.relativeVideoPath) {
                image = cached
                return
            }
            let url = clip.videoURL
            let generated = await Task.detached(priority: .utility) { () -> UIImage? in
                guard FileManager.default.fileExists(atPath: url.path) else { return nil }
                let asset = AVURLAsset(url: url)
                let gen = AVAssetImageGenerator(asset: asset)
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 720, height: 420)
                if let r = try? await gen.image(at: CMTime(seconds: 0.4, preferredTimescale: 600)) { return UIImage(cgImage: r.image) }
                if let f = try? await gen.image(at: .zero) { return UIImage(cgImage: f.image) }
                return nil
            }.value
            if let generated { IOSThumbnailCache.setImage(generated, forRelativePath: clip.relativeVideoPath) }
            if !Task.isCancelled { image = generated }
        }
    }
}
#endif
