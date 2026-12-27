#if os(iOS)
//
//  StudioImportSheetView.swift
//  HighlightMoment
//
//  分析参数配置弹窗：场次命名、多段排序/裁剪、同场合并、180°翻转实时预览与 Fixed/Dynamic 机位切换
//  严格遵循 V1 约束：无手动框选篮筐，无 BYOK / 云端模型选择
//

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit
import VideoAnalysisSDK

struct StudioImportSheetView: View {
    @Binding var draft: IOSStudioImportDraft
    let initialPreviewFrame: UIImage?
    let onStart: (IOSStudioImportDraft) -> Void
    let onCancel: () -> Void

    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var localization = LocalizationManager.shared
    @ObservedObject private var importService = IOSPhotoLibraryImportService.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var previewFrame: UIImage?
    @State private var isLoadingPreview = false
    @State private var loadedPreviewSegmentID: UUID?
    @State private var draggingSegmentID: UUID?

    @State private var showAddPhotosPicker = false
    @State private var showAddFileImporter = false
    @State private var extraPhotoItems: [PhotosPickerItem] = []

    @Namespace private var cameraModeNamespace

    var body: some View {
        let _ = localization.currentLanguage
        let palette = theme.palette
        let isDark = colorScheme == .dark

        NavigationStack {
            ZStack {
                IOSGlassBackground()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        sessionNameCard(palette: palette, isDark: isDark)
                        orientationPreviewCard(palette: palette, isDark: isDark)
                        cameraModeCard(palette: palette, isDark: isDark)
                        segmentsSection(palette: palette, isDark: isDark)

                        if draft.segments.count > 1 {
                            mergeSameGameCard(palette: palette)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 100)
                }
            }
            .navigationTitle(IOSLocalization.t("ios_import_sheet_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        IOSHaptics.light()
                        onCancel()
                    } label: {
                        Text(IOSLocalization.t("ios_common_cancel"))
                            .frame(minWidth: 44, minHeight: 44)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                startAnalysisBar(isDark: isDark)
            }
            .photosPicker(
                isPresented: $showAddPhotosPicker,
                selection: $extraPhotoItems,
                matching: .videos,
                preferredItemEncoding: .current
            )
            .fileImporter(
                isPresented: $showAddFileImporter,
                allowedContentTypes: [.movie, .video],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result, !urls.isEmpty {
                    appendFromFiles(urls)
                }
            }
            .onChange(of: extraPhotoItems) { _, newItems in
                guard !newItems.isEmpty else { return }
                let captured = newItems
                extraPhotoItems = []
                appendFromPhotos(captured)
            }
            .task(id: draft.segments.first?.id) {
                await loadPreviewForFirstSegment()
            }
        }
    }

    // MARK: - Session Name

    private func sessionNameCard(palette: ThemePalette, isDark: Bool) -> some View {
        IOSGlassCard(cornerRadius: 18, padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text(IOSLocalization.t("ios_library_rename_title"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Image(systemName: "tag.fill")
                        .font(.subheadline)
                        .foregroundStyle(palette.accent)
                        .accessibilityHidden(true)

                    TextField(
                        IOSLocalization.t("ios_library_rename_placeholder"),
                        text: $draft.sessionName
                    )
                    .font(.body.weight(.medium))
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)

                    if !draft.sessionName.isEmpty {
                        Button {
                            draft.sessionName = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(Text(IOSLocalization.t("ios_common_cancel")))
                    }
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 46)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.04))
                )
            }
        }
    }

    // MARK: - 180° Orientation Preview

    private func orientationPreviewCard(palette: ThemePalette, isDark: Bool) -> some View {
        IOSGlassCard(cornerRadius: 20, padding: 16, isHighlighted: draft.rotate180) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(IOSLocalization.t("ios_import_rotate_preview_label"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    Spacer()

                    if draft.rotate180 {
                        IOSGlassBadge(
                            IOSLocalization.t("ios_import_rotate_badge_on"),
                            systemImage: "rotate.right.fill",
                            tint: palette.accent
                        )
                        .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                    }
                }

                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isDark ? Color.black.opacity(0.55) : Color.black.opacity(0.82))

                    if let frame = previewFrame ?? initialPreviewFrame {
                        Image(uiImage: frame)
                            .resizable()
                            .scaledToFit()
                            .rotationEffect(.degrees(draft.rotate180 ? 180 : 0))
                            .animation(
                                IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion),
                                value: draft.rotate180
                            )
                            .padding(4)
                    } else if isLoadingPreview {
                        ProgressView()
                            .tint(.white)
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "video.fill")
                                .font(.title2)
                                .foregroundStyle(.white.opacity(0.6))
                            Text(draft.segments.first?.fileName ?? "")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.6))
                                .lineLimit(1)
                        }
                        .rotationEffect(.degrees(draft.rotate180 ? 180 : 0))
                        .animation(
                            IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion),
                            value: draft.rotate180
                        )
                    }
                }
                .frame(height: 176)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                )

                Toggle(isOn: Binding(
                    get: { draft.rotate180 },
                    set: { newValue in
                        IOSHaptics.light()
                        withAnimation(IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion)) {
                            draft.rotate180 = newValue
                        }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(IOSLocalization.t("ios_import_rotate_180"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(IOSLocalization.t("ios_import_rotate_180_desc"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(palette.accent)
            }
        }
    }

    // MARK: - Camera Mode Selector

    private func cameraModeCard(palette: ThemePalette, isDark: Bool) -> some View {
        IOSGlassCard(cornerRadius: 20, padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text(IOSLocalization.t("ios_import_camera_mode"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                HStack(spacing: 6) {
                    cameraModeOption(
                        mode: .fixed,
                        title: IOSLocalization.t("ios_import_camera_fixed"),
                        icon: "lock.rectangle.on.rectangle",
                        palette: palette,
                        isDark: isDark
                    )
                    cameraModeOption(
                        mode: .dynamic,
                        title: IOSLocalization.t("ios_import_camera_dynamic"),
                        icon: "camera.metering.multisegment",
                        palette: palette,
                        isDark: isDark
                    )
                }
                .padding(4)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.05))
                )

                Text(
                    IOSLocalization.t(
                        draft.cameraMode == .fixed
                            ? "ios_import_camera_fixed_desc"
                            : "ios_import_camera_dynamic_desc"
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func cameraModeOption(
        mode: CameraMode,
        title: String,
        icon: String,
        palette: ThemePalette,
        isDark: Bool
    ) -> some View {
        let isSelected = draft.cameraMode == mode
        return Button {
            guard draft.cameraMode != mode else { return }
            IOSHaptics.light()
            withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                draft.cameraMode = mode
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.subheadline.weight(isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(isSelected ? (isDark ? .white : palette.accentDeep) : .secondary)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(
                            isDark
                                ? palette.accent.opacity(0.28)
                                : Color.white.opacity(0.92)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(palette.accent.opacity(0.45), lineWidth: 1)
                        )
                        .matchedGeometryEffect(id: "cameraModePill", in: cameraModeNamespace)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    // MARK: - Multi-Segment List & Trim Sliders

    private func segmentsSection(palette: ThemePalette, isDark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(IOSLocalization.t("ios_import_segments_header"))
                    .font(.headline)
                    .foregroundStyle(.primary)

                IOSGlassBadge(
                    IOSLocalization.t("ios_import_segment_count", draft.segments.count),
                    tint: palette.accent
                )
                .monospacedDigit()

                Spacer()

                Menu {
                    Button {
                        showAddPhotosPicker = true
                    } label: {
                        Label(IOSLocalization.t("ios_studio_import_photos"), systemImage: "photo.on.rectangle")
                    }

                    Button {
                        showAddFileImporter = true
                    } label: {
                        Label(IOSLocalization.t("ios_studio_import_files"), systemImage: "folder")
                    }
                } label: {
                    Label(IOSLocalization.t("ios_import_add_more"), systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(importService.isImporting)
            }

            if importService.isImporting {
                IOSGlassCard(cornerRadius: 16, padding: 12) {
                    HStack(spacing: 10) {
                        ProgressView(value: importService.overallProgress)
                            .tint(palette.accent)
                        Text(importService.statusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            ForEach(Array(draft.segments.enumerated()), id: \.element.id) { index, segment in
                segmentCard(segment: segment, index: index, palette: palette, isDark: isDark)
                    .onDrag {
                        draggingSegmentID = segment.id
                        return NSItemProvider(object: segment.id.uuidString as NSString)
                    }
                    .onDrop(
                        of: [.text],
                        delegate: SegmentReorderDropDelegate(
                            targetSegmentID: segment.id,
                            segments: $draft.segments,
                            draggingID: $draggingSegmentID,
                            reduceMotion: reduceMotion
                        )
                    )
            }
        }
    }

    private func segmentCard(
        segment: IOSVideoSegment,
        index: Int,
        palette: ThemePalette,
        isDark: Bool
    ) -> some View {
        IOSGlassCard(cornerRadius: 18, padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "line.3.horizontal")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)

                    Text("\(index + 1).")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.accent)
                        .monospacedDigit()

                    VStack(alignment: .leading, spacing: 2) {
                        Text(segment.fileName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Text(
                            IOSLocalization.t(
                                "ios_import_trim_summary",
                                formatTime(segment.effectiveStartTime),
                                formatTime(segment.effectiveEndTime)
                            )
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    }

                    Spacer(minLength: 4)

                    IOSGlassBadge(
                        formatTime(segment.effectiveDuration),
                        systemImage: "clock",
                        tint: isDark ? .white.opacity(0.85) : palette.accentDeep
                    )
                    .monospacedDigit()
                }

                // 滑块容器保证 >= 44pt 触控热区，符合 Apple HIG
                VStack(alignment: .leading, spacing: 4) {
                    Text(IOSLocalization.t("ios_import_trim_range"))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)

                    DualThumbTimeRangeSlider(
                        startValue: startBinding(for: segment.id),
                        endValue: endBinding(for: segment.id),
                        totalDuration: max(1.0, segment.duration),
                        minSpan: min(3.0, max(0.5, segment.duration)),
                        onScrub: { _, _ in }
                    )
                    .frame(height: 48)
                    .padding(.horizontal, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isDark ? Color.black.opacity(0.28) : Color.black.opacity(0.14))
                    )
                }

                HStack(spacing: 8) {
                    Button {
                        moveSegment(from: index, to: index - 1)
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.iosGlass(.secondary, compact: true))
                    .disabled(index == 0)
                    .accessibilityLabel(Text(IOSLocalization.t("ios_import_move_up")))

                    Button {
                        moveSegment(from: index, to: index + 1)
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.iosGlass(.secondary, compact: true))
                    .disabled(index >= draft.segments.count - 1)
                    .accessibilityLabel(Text(IOSLocalization.t("ios_import_move_down")))

                    Spacer()

                    if draft.segments.count > 1 {
                        Button {
                            removeSegment(id: segment.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.iosGlass(.destructive, compact: true))
                        .accessibilityLabel(Text(IOSLocalization.t("ios_import_remove_segment")))
                    }
                }
            }
        }
    }

    // MARK: - Merge Same Game

    private func mergeSameGameCard(palette: ThemePalette) -> some View {
        IOSGlassCard(cornerRadius: 18, padding: 14) {
            Toggle(isOn: Binding(
                get: { draft.mergeAsSameGame },
                set: { newValue in
                    IOSHaptics.light()
                    draft.mergeAsSameGame = newValue
                }
            )) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(IOSLocalization.t("ios_import_merge_same_game"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(IOSLocalization.t("ios_import_merge_same_game_desc"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(palette.accent)
        }
    }

    // MARK: - Sticky Bottom CTA

    private func startAnalysisBar(isDark: Bool) -> some View {
        VStack(spacing: 0) {
            Divider().opacity(isDark ? 0.18 : 0.10)
            Button {
                IOSHaptics.medium()
                onStart(draft)
            } label: {
                Label(
                    IOSLocalization.t("ios_import_start_analysis"),
                    systemImage: "sparkles"
                )
            }
            .buttonStyle(.iosGlass(.primary, expandsHorizontally: true))
            .disabled(draft.segments.isEmpty || importService.isImporting)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .background(.ultraThinMaterial)
    }

    // MARK: - Bindings & Helpers

    private func startBinding(for id: UUID) -> Binding<Double> {
        Binding(
            get: {
                draft.segments.first(where: { $0.id == id })?.startTime ?? 0
            },
            set: { newValue in
                guard let idx = draft.segments.firstIndex(where: { $0.id == id }) else { return }
                draft.segments[idx].startTime = newValue
            }
        )
    }

    private func endBinding(for id: UUID) -> Binding<Double> {
        Binding(
            get: {
                draft.segments.first(where: { $0.id == id })?.endTime ?? 0
            },
            set: { newValue in
                guard let idx = draft.segments.firstIndex(where: { $0.id == id }) else { return }
                draft.segments[idx].endTime = newValue
            }
        )
    }

    private func moveSegment(from sourceIndex: Int, to destinationIndex: Int) {
        guard draft.segments.indices.contains(sourceIndex),
              draft.segments.indices.contains(destinationIndex),
              sourceIndex != destinationIndex else { return }
        IOSHaptics.light()
        withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
            let item = draft.segments.remove(at: sourceIndex)
            draft.segments.insert(item, at: destinationIndex)
        }
    }

    private func removeSegment(id: UUID) {
        guard draft.segments.count > 1 else { return }
        IOSHaptics.light()
        withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
            draft.segments.removeAll { $0.id == id }
        }
    }

    private func loadPreviewForFirstSegment() async {
        guard let first = draft.segments.first else {
            previewFrame = nil
            loadedPreviewSegmentID = nil
            return
        }
        if loadedPreviewSegmentID == first.id, previewFrame != nil {
            return
        }
        if loadedPreviewSegmentID == nil, let initialPreviewFrame {
            previewFrame = initialPreviewFrame
            loadedPreviewSegmentID = first.id
            return
        }

        isLoadingPreview = true
        let image = await IOSPreviewFrameGenerator.generateThumbnail(for: first.resolvedURL)
        isLoadingPreview = false
        if draft.segments.first?.id == first.id {
            previewFrame = image
            loadedPreviewSegmentID = first.id
        }
    }

    private func appendFromPhotos(_ items: [PhotosPickerItem]) {
        Task {
            if let added = try? await importService.importPhotosPickerItems(items), !added.isEmpty {
                withAnimation(IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion)) {
                    draft.segments.append(contentsOf: added)
                }
            }
        }
    }

    private func appendFromFiles(_ urls: [URL]) {
        Task {
            if let added = try? await importService.importFileURLs(urls), !added.isEmpty {
                withAnimation(IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion)) {
                    draft.segments.append(contentsOf: added)
                }
            }
        }
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds.rounded()))
        let mins = clamped / 60
        let secs = clamped % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}

private struct SegmentReorderDropDelegate: DropDelegate {
    let targetSegmentID: UUID
    @Binding var segments: [IOSVideoSegment]
    @Binding var draggingID: UUID?
    let reduceMotion: Bool

    func dropEntered(info: DropInfo) {
        guard let draggingID,
              draggingID != targetSegmentID,
              let fromIndex = segments.firstIndex(where: { $0.id == draggingID }),
              let toIndex = segments.firstIndex(where: { $0.id == targetSegmentID }) else {
            return
        }
        withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
            let moved = segments.remove(at: fromIndex)
            segments.insert(moved, at: toIndex)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }
}
#endif
