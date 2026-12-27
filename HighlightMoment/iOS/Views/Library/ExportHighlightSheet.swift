#if os(iOS)
//
//  ExportHighlightSheet.swift
//  HighlightMoment
//
//  iOS V1 集锦导出弹窗（单片段 / 整场 / 按球员 · 严格保持原始画幅比例 · 异步准备后启用 ShareLink & Save to Photos）
//

import SwiftUI

struct ExportHighlightSheet: View {
    let sessionName: String
    let selectedClip: IOSClipItem?

    @ObservedObject private var store = IOSLibraryStore.shared
    @ObservedObject private var exportService = IOSPhotoLibraryExportService.shared
    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var localization = LocalizationManager.shared

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var scopeNamespace

    @State private var scope: IOSExportScope
    @State private var selectedPlayerGroupId: String?
    @State private var preparedURL: URL?
    @State private var preparedSignature: String?
    @State private var isSavingToPhotos: Bool = false
    @State private var statusBanner: StatusBanner?

    private struct StatusBanner: Equatable {
        enum Kind {
            case success
            case warning
            case error
        }
        let kind: Kind
        let message: String
    }

    init(sessionName: String, selectedClip: IOSClipItem?) {
        self.sessionName = sessionName
        self.selectedClip = selectedClip
        self._scope = State(initialValue: selectedClip != nil ? .singleClip : .fullGame)
        self._selectedPlayerGroupId = State(initialValue: selectedClip?.playerGroupId)
    }

    private var players: [IOSPlayerGroup] {
        store.players(inSession: sessionName)
    }

    private var effectivePlayerGroupId: String? {
        if let selectedPlayerGroupId,
           players.contains(where: { $0.groupId == selectedPlayerGroupId }) {
            return selectedPlayerGroupId
        }
        return players.first?.groupId
    }

    private var targetClips: [IOSClipItem] {
        exportService.clips(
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
        let isDark = colorScheme == .dark
        let palette = theme.palette

        NavigationStack {
            ZStack {
                IOSGlassBackground()

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        scopeCard(isDark: isDark, palette: palette)
                        aspectRatioCard(isDark: isDark, palette: palette)
                        summaryCard(isDark: isDark, palette: palette)

                        if exportService.isExporting || isSavingToPhotos {
                            progressCard(isDark: isDark, palette: palette)
                        }

                        if let statusBanner {
                            bannerView(statusBanner, isDark: isDark)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }

                        actionButtons
                    }
                    .padding(18)
                }
            }
            .navigationTitle(IOSLocalization.t("ios_export_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(IOSLocalization.t("ios_common_close")) {
                        dismiss()
                    }
                    .disabled(isBusy)
                    .frame(minWidth: 44, minHeight: 44)
                }
            }
        }
        .interactiveDismissDisabled(isBusy)
        .onAppear {
            if selectedPlayerGroupId == nil {
                selectedPlayerGroupId = selectedClip?.playerGroupId ?? players.first?.groupId
            }
        }
        .onChange(of: currentSignature) { _, newSignature in
            if preparedSignature != newSignature {
                preparedURL = nil
                preparedSignature = nil
            }
            statusBanner = nil
        }
    }

    // MARK: - Scope Card

    private func scopeCard(isDark: Bool, palette: ThemePalette) -> some View {
        IOSGlassCard(cornerRadius: 20, padding: 16, isHighlighted: true) {
            VStack(alignment: .leading, spacing: 14) {
                Text(IOSLocalization.t("ios_export_scope_label"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isDark ? .white : .primary)

                HStack(spacing: 6) {
                    ForEach(IOSExportScope.allCases) { item in
                        let isDisabled = (item == .singleClip && selectedClip == nil)
                            || (item == .perPlayer && players.isEmpty)
                        let isSelected = scope == item

                        Button {
                            guard !isDisabled, !isBusy else { return }
                            IOSHaptics.light()
                            withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                                scope = item
                            }
                        } label: {
                            Text(IOSLocalization.t(item.titleKey))
                                .font(.caption.weight(isSelected ? .semibold : .medium))
                                .foregroundStyle(
                                    isSelected
                                        ? (isDark ? .white : palette.accentDeep)
                                        : .secondary
                                )
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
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
                                            .matchedGeometryEffect(id: "exportScopePill", in: scopeNamespace)
                                    }
                                }
                                .contentShape(Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(isDisabled || isBusy)
                        .opacity(isDisabled ? 0.42 : 1.0)
                    }
                }
                .padding(4)
                .background(
                    Capsule(style: .continuous)
                        .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.05))
                )

                if scope == .perPlayer && !players.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(IOSLocalization.t("ios_export_select_player"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(players) { player in
                                    let selected = effectivePlayerGroupId == player.groupId
                                    Button {
                                        guard !isBusy else { return }
                                        IOSHaptics.light()
                                        withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                                            selectedPlayerGroupId = player.groupId
                                        }
                                    } label: {
                                        HStack(spacing: 7) {
                                            BilliardBallBadge(
                                                number: player.slot,
                                                isSelected: selected,
                                                diameter: 20
                                            )
                                            Text(player.displayName)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(isDark ? .white : .primary)
                                                .lineLimit(1)
                                        }
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 44)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(
                                                    selected
                                                        ? palette.accent.opacity(isDark ? 0.28 : 0.16)
                                                        : (isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.05))
                                                )
                                        )
                                        .overlay(
                                            Capsule(style: .continuous)
                                                .strokeBorder(
                                                    selected ? palette.accentLight.opacity(0.55) : Color.white.opacity(0.14),
                                                    lineWidth: 1
                                                )
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(isBusy)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Original Aspect Ratio Card

    private func aspectRatioCard(isDark: Bool, palette: ThemePalette) -> some View {
        IOSGlassCard(cornerRadius: 20, padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                IOSGlassBadge(
                    IOSLocalization.t("ios_export_aspect_badge"),
                    systemImage: "aspectratio.fill",
                    tint: palette.accent
                )

                Text(IOSLocalization.t("ios_export_aspect_desc"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Summary & Progress

    private func summaryCard(isDark: Bool, palette: ThemePalette) -> some View {
        IOSGlassCard(cornerRadius: 20, padding: 16) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(palette.accent.opacity(isDark ? 0.18 : 0.12))
                        .frame(width: 44, height: 44)
                    Image(systemName: targetClips.isEmpty ? "film.slash" : "film.stack.fill")
                        .font(.title3)
                        .foregroundStyle(targetClips.isEmpty ? Color.brandRed : palette.accentLight)
                }

                VStack(alignment: .leading, spacing: 3) {
                    if targetClips.isEmpty {
                        Text(IOSLocalization.t("ios_export_no_clips"))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.brandRed)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(
                            IOSLocalization.t(
                                "ios_export_summary",
                                targetClips.count,
                                formattedDuration(totalDuration)
                            )
                        )
                        .font(.headline)
                        .monospacedDigit()
                        .foregroundStyle(isDark ? .white : .primary)

                        Text(sessionName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)
            }
        }
    }

    private func progressCard(isDark: Bool, palette: ThemePalette) -> some View {
        let percent = Int((exportService.exportProgress * 100).rounded())
        return IOSGlassCard(cornerRadius: 18, padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(IOSLocalization.t("ios_export_preparing", percent))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(isDark ? .white : .primary)
                    Spacer()
                    ProgressView()
                        .controlSize(.small)
                }

                ProgressView(value: exportService.exportProgress, total: 1.0)
                    .tint(palette.accent)
            }
        }
    }

    private func bannerView(_ banner: StatusBanner, isDark: Bool) -> some View {
        let tint: Color
        let icon: String
        switch banner.kind {
        case .success:
            tint = .neonGreen
            icon = "checkmark.circle.fill"
        case .warning:
            tint = .brandOrange
            icon = "exclamationmark.triangle.fill"
        case .error:
            tint = .brandRed
            icon = "xmark.octagon.fill"
        }

        return IOSGlassCard(cornerRadius: 16, padding: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(tint)
                Text(banner.message)
                    .font(.subheadline)
                    .foregroundStyle(isDark ? .white : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - Action Buttons

    private var actionButtons: some View {
        VStack(spacing: 12) {
            Button {
                Task {
                    await saveToPhotos()
                }
            } label: {
                Label(
                    IOSLocalization.t("ios_export_save_photos"),
                    systemImage: "photo.on.rectangle.angled"
                )
            }
            .buttonStyle(.iosGlass(.secondary, expandsHorizontally: true))
            .disabled(targetClips.isEmpty || isBusy)

            if isPreparedForCurrentSelection, let preparedURL {
                ShareLink(item: preparedURL) {
                    Label(
                        IOSLocalization.t("ios_export_share_now"),
                        systemImage: "square.and.arrow.up"
                    )
                }
                .buttonStyle(.iosGlass(.primary, expandsHorizontally: true))
            } else {
                Button {
                    Task {
                        _ = await prepareExportIfNeeded()
                    }
                } label: {
                    Label(
                        IOSLocalization.t("ios_export_prepare_share"),
                        systemImage: "square.and.arrow.up"
                    )
                }
                .buttonStyle(.iosGlass(.primary, expandsHorizontally: true))
                .disabled(targetClips.isEmpty || isBusy)
            }
        }
        .padding(.top, 4)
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
            statusBanner = StatusBanner(
                kind: .error,
                message: IOSLocalization.t("ios_export_no_clips")
            )
            return nil
        }

        statusBanner = nil
        do {
            let prefix = exportFilePrefix()
            let url = try await exportService.prepareExportURL(
                clips: clipsSnapshot,
                fileNamePrefix: prefix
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

    private func saveToPhotos() async {
        guard !isBusy else { return }
        isSavingToPhotos = true
        defer { isSavingToPhotos = false }

        guard let url = await prepareExportIfNeeded() else {
            return
        }

        do {
            try await exportService.saveToPhotoLibrary(url: url)
            IOSHaptics.success()
            withAnimation(IOSMotion.adaptive(IOSMotion.bouncy, reduceMotion: reduceMotion)) {
                statusBanner = StatusBanner(
                    kind: .success,
                    message: IOSLocalization.t("ios_export_photos_success")
                )
            }
        } catch let exportError as IOSExportError {
            IOSHaptics.warning()
            let kind: StatusBanner.Kind = exportError == .photoLibraryPermissionDenied ? .warning : .error
            withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                statusBanner = StatusBanner(kind: kind, message: exportError.localizedDescription)
            }
        } catch {
            IOSHaptics.warning()
            withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                statusBanner = StatusBanner(kind: .error, message: error.localizedDescription)
            }
        }
    }

    private func exportFilePrefix() -> String {
        switch scope {
        case .singleClip:
            if let clip = targetClips.first {
                return "\(sessionName)_Goal\(clip.clipNumber)"
            }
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
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }
}
#endif
