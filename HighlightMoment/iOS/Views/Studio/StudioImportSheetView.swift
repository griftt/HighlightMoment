#if os(iOS)
//
//  StudioImportSheetView.swift
//  HighlightMoment
//
//  非一级页 · Step 1 导入轻确认：左上圆形玻璃返回键 `<` + 右上「＋ 加片段」、
//  全幅首帧渐隐预览 + 一键「180° 翻转」、01/02 烟熏玻璃多段列表、可展开「本次识别参数」与纯白主胶囊「开始识别进球」
//  严格遵循 V1 约束：无手动框选篮筐，无 BYOK / 云端模型选择
//

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation
import UIKit
import VideoAnalysisSDK

struct StudioImportSheetView: View {
    @Binding var draft: IOSStudioImportDraft
    let initialPreviewFrame: UIImage?
    let onStart: (IOSStudioImportDraft) -> Void
    let onCancel: () -> Void

    @ObservedObject private var settings = SettingsService.shared
    @ObservedObject private var localization = LocalizationManager.shared
    @ObservedObject private var importService = IOSPhotoLibraryImportService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var previewFrame: UIImage?
    @State private var isLoadingPreview = false
    @State private var loadedPreviewSegmentID: UUID?
    @State private var draggingSegmentID: UUID?
    @State private var isPresetExpanded = false

    @State private var showAddPhotosPicker = false
    @State private var showAddFileImporter = false
    @State private var extraPhotoItems: [PhotosPickerItem] = []

    private var compactPresetSummary: String {
        let cameraTitle = draft.cameraMode == .dynamic
            ? IOSLocalization.t("ios_import_camera_dynamic")
            : IOSLocalization.t("ios_import_camera_fixed")
        let sensitivityTitle = settings.detectionSensitivity == DetectionSensitivity.balanced.rawValue
            ? IOSLocalization.t("settings_mode_balanced")
            : IOSLocalization.t("settings_mode_loose")
        let lead = String(format: "%.0fs", settings.clipLeadSeconds)
        let trail = String(format: "%.0fs", settings.clipTrailSeconds)
        return "\(cameraTitle) · \(sensitivityTitle) · -\(lead)/+\(trail)"
    }

    var body: some View {
        let _ = localization.currentLanguage

        ZStack(alignment: .bottom) {
            IOSObsidianAmbientCanvas(glowIntensity: 0.72)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    fullBleedPreviewHero

                    VStack(alignment: .leading, spacing: 14) {
                        sessionNameField
                        segmentsCard
                        presetExpandableCard

                        if draft.segments.count > 1 {
                            mergeSameGameCard
                        }
                    }
                    .padding(.horizontal, 18)
                }
                .padding(.bottom, 108)
            }
            .ignoresSafeArea(edges: .top)
            .scrollDismissesKeyboard(.interactively)

            bottomStartBar
        }
        .preferredColorScheme(.dark)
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

    // MARK: - Full-Bleed First-Frame Preview + Top Back / Add Clip + 180° Flip Pill

    private var fullBleedPreviewHero: some View {
        ZStack(alignment: .bottom) {
            Color(red: 16.0 / 255.0, green: 13.0 / 255.0, blue: 11.0 / 255.0)
                .overlay {
                    if let frame = previewFrame ?? initialPreviewFrame {
                        Image(uiImage: frame)
                            .resizable()
                            .scaledToFill()
                            .rotationEffect(.degrees(draft.rotate180 ? 180 : 0))
                            .animation(
                                IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion),
                                value: draft.rotate180
                            )
                    } else if isLoadingPreview {
                        ProgressView()
                            .tint(.white)
                    } else {
                        IOSHoopBrandMark(size: 56)
                            .opacity(0.6)
                            .rotationEffect(.degrees(draft.rotate180 ? 180 : 0))
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 256)
                .clipped()

            // 顶部暗渐隐 + 底部无缝融入 #080707
            LinearGradient(
                stops: [
                    .init(color: IOSDesign.obsidianBg.opacity(0.55), location: 0.0),
                    .init(color: IOSDesign.obsidianBg.opacity(0.10), location: 0.44),
                    .init(color: IOSDesign.obsidianBg, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            // 顶部导航：左上圆形玻璃返回键 < + 右上「＋ 加片段」
            VStack {
                HStack {
                    IOSGlassCircleButton(
                        systemImage: "chevron.left",
                        accessibilityLabel: IOSLocalization.t("ios_common_cancel")
                    ) {
                        onCancel()
                    }

                    Spacer()

                    Menu {
                        Button { showAddPhotosPicker = true } label: {
                            Label(IOSLocalization.t("ios_studio_import_photos"), systemImage: "photo.on.rectangle")
                        }
                        Button { showAddFileImporter = true } label: {
                            Label(IOSLocalization.t("ios_studio_import_files"), systemImage: "folder")
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .bold))
                            Text(IOSLocalization.t("ios_v3_import_add_clip"))
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background {
                            Capsule(style: .continuous).fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                            Capsule(style: .continuous).fill(Color.white.opacity(0.10))
                        }
                        .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.20), lineWidth: 1))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .disabled(importService.isImporting)
                }
                .padding(.horizontal, 14)
                .padding(.top, 54)

                Spacer()

                // 底部标题 + 1 键 180° 翻转玻璃胶囊
                HStack(alignment: .bottom, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(IOSLocalization.t("ios_import_sheet_title"))
                            .font(.system(size: 23, weight: .bold))
                            .foregroundStyle(IOSDesign.textPrimary)
                        Text(IOSLocalization.t("ios_import_segment_count", draft.segments.count))
                            .font(.system(size: 12.5))
                            .monospacedDigit()
                            .foregroundStyle(IOSDesign.textSecondary)
                    }

                    Spacer()

                    Button {
                        IOSHaptics.light()
                        withAnimation(IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion)) {
                            draft.rotate180.toggle()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 12, weight: .semibold))
                            Text(IOSLocalization.t("ios_import_rotate_180"))
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(draft.rotate180 ? .white : IOSDesign.textPrimary)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background {
                            Capsule(style: .continuous).fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                            Capsule(style: .continuous)
                                .fill(draft.rotate180 ? IOSDesign.themeOrange.opacity(0.32) : Color.white.opacity(0.10))
                        }
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    draft.rotate180 ? IOSDesign.themeOrangeWarm.opacity(0.65) : Color.white.opacity(0.20),
                                    lineWidth: 1
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 10)
            }
        }
        .frame(height: 256)
    }

    // MARK: - Session Name Field

    private var sessionNameField: some View {
        IOSSmokedGlassCard(cornerRadius: 15, padding: 0) {
            HStack(spacing: 10) {
                Image(systemName: "tag")
                    .font(.system(size: 14))
                    .foregroundStyle(IOSDesign.themeOrangeWarm)
                    .padding(.leading, 14)

                TextField(
                    "",
                    text: $draft.sessionName,
                    prompt: Text(IOSLocalization.t("ios_library_rename_placeholder"))
                        .foregroundStyle(IOSDesign.textTertiary)
                )
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(IOSDesign.textPrimary)
                .submitLabel(.done)

                if !draft.sessionName.isEmpty {
                    Button {
                        draft.sessionName = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(IOSDesign.textTertiary)
                            .frame(width: 40, height: 44)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(minHeight: 46)
        }
    }

    // MARK: - 01 / 02 Numbered Smoked-Glass Multi-Segment List

    private var segmentsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if importService.isImporting {
                IOSSmokedGlassCard(cornerRadius: 14, padding: 12) {
                    HStack(spacing: 10) {
                        ProgressView(value: importService.overallProgress)
                            .tint(IOSDesign.themeOrange)
                        Text(importService.statusMessage)
                            .font(.caption)
                            .foregroundStyle(IOSDesign.textSecondary)
                    }
                }
            }

            IOSSmokedGlassCard(cornerRadius: 18, padding: 8) {
                VStack(spacing: 6) {
                    ForEach(Array(draft.segments.enumerated()), id: \.element.id) { index, segment in
                        segmentRow(segment: segment, index: index)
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
        }
    }

    private func segmentRow(segment: IOSVideoSegment, index: Int) -> some View {
        let isFirst = index == 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(String(format: "%02d", index + 1))
                    .font(.system(size: 12, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(isFirst ? IOSDesign.themeOrangeWarm : IOSDesign.textTertiary)
                    .frame(width: 22, alignment: .leading)

                SegmentGlassThumb(url: segment.resolvedURL, relativePath: segment.relativePath)

                VStack(alignment: .leading, spacing: 2) {
                    Text(segment.fileName)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(IOSDesign.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text("\(formatTime(segment.effectiveStartTime)) – \(formatTime(segment.effectiveEndTime))")
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(IOSDesign.textSecondary)
                }

                Spacer(minLength: 4)

                Text(formatTime(segment.effectiveDuration))
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(IOSDesign.textSecondary)

                if draft.segments.count > 1 {
                    Menu {
                        if index > 0 {
                            Button { moveSegment(from: index, to: index - 1) } label: {
                                Label(IOSLocalization.t("ios_import_move_up"), systemImage: "arrow.up")
                            }
                        }
                        if index < draft.segments.count - 1 {
                            Button { moveSegment(from: index, to: index + 1) } label: {
                                Label(IOSLocalization.t("ios_import_move_down"), systemImage: "arrow.down")
                            }
                        }
                        Button(role: .destructive) {
                            removeSegment(id: segment.id)
                        } label: {
                            Label(IOSLocalization.t("ios_import_remove_segment"), systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(IOSDesign.textSecondary)
                            .frame(width: 30, height: 30)
                    }
                }
            }

            DualThumbTimeRangeSlider(
                startValue: startBinding(for: segment.id),
                endValue: endBinding(for: segment.id),
                totalDuration: max(1.0, segment.duration),
                minSpan: min(3.0, max(0.5, segment.duration)),
                onScrub: { _, _ in }
            )
            .frame(height: 36)
            .padding(.horizontal, 6)
            .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .padding(10)
        .background(
            isFirst ? IOSDesign.glassHighlightFill : Color.white.opacity(0.03),
            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(isFirst ? IOSDesign.glassBorderHighlight : IOSDesign.hairline, lineWidth: 0.9)
        )
    }

    // MARK: - Inline Expandable Detection Preset Card

    private var presetExpandableCard: some View {
        IOSSmokedGlassCard(cornerRadius: 16, padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    IOSHaptics.light()
                    withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                        isPresetExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(IOSDesign.themeOrangeWarm)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(IOSLocalization.t("ios_v3_import_preset_title"))
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(IOSDesign.textPrimary)
                            Text(compactPresetSummary)
                                .font(.system(size: 11.5))
                                .monospacedDigit()
                                .foregroundStyle(IOSDesign.textSecondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        Image(systemName: "chevron.down")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(IOSDesign.textTertiary)
                            .rotationEffect(.degrees(isPresetExpanded ? 180 : 0))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isPresetExpanded {
                    Divider().background(IOSDesign.hairline)

                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(IOSLocalization.t("ios_import_camera_mode"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(IOSDesign.textSecondary)

                            Picker(
                                IOSLocalization.t("ios_import_camera_mode"),
                                selection: Binding(
                                    get: { draft.cameraMode },
                                    set: { newMode in
                                        IOSHaptics.light()
                                        draft.cameraMode = newMode
                                        settings.cameraMode = newMode.rawValue
                                    }
                                )
                            ) {
                                Text(IOSLocalization.t("ios_import_camera_fixed")).tag(CameraMode.fixed)
                                Text(IOSLocalization.t("ios_import_camera_dynamic")).tag(CameraMode.dynamic)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text(IOSLocalization.t("ios_settings_sensitivity"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(IOSDesign.textSecondary)

                            Picker(
                                IOSLocalization.t("ios_settings_sensitivity"),
                                selection: Binding(
                                    get: {
                                        settings.detectionSensitivity == DetectionSensitivity.balanced.rawValue
                                            ? DetectionSensitivity.balanced.rawValue
                                            : DetectionSensitivity.highRecall.rawValue
                                    },
                                    set: { newValue in
                                        IOSHaptics.light()
                                        settings.detectionSensitivity = newValue
                                    }
                                )
                            ) {
                                Text(IOSLocalization.t("settings_mode_balanced")).tag(DetectionSensitivity.balanced.rawValue)
                                Text(IOSLocalization.t("settings_mode_loose")).tag(DetectionSensitivity.highRecall.rawValue)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }

                        HStack(spacing: 12) {
                            compactPaddingSlider(titleKey: "ios_settings_lead_time", value: $settings.clipLeadSeconds)
                            compactPaddingSlider(titleKey: "ios_settings_trail_time", value: $settings.clipTrailSeconds)
                        }
                    }
                    .padding(14)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private func compactPaddingSlider(titleKey: String, value: Binding<Double>) -> some View {
        let clamped = Binding<Double>(
            get: { min(10.0, max(0.0, value.wrappedValue)) },
            set: { value.wrappedValue = min(10.0, max(0.0, ($0 * 2.0).rounded() / 2.0)) }
        )
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(IOSLocalization.t(titleKey))
                    .font(.caption2)
                    .foregroundStyle(IOSDesign.textSecondary)
                    .lineLimit(1)
                Spacer()
                Text(IOSLocalization.t("ios_settings_seconds_value", clamped.wrappedValue))
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(IOSDesign.themeOrangeWarm)
            }
            Slider(value: clamped, in: 0.0...10.0, step: 0.5)
                .tint(IOSDesign.themeOrange)
        }
        .frame(maxWidth: .infinity)
    }

    private var mergeSameGameCard: some View {
        IOSSmokedGlassCard(cornerRadius: 16, padding: 14) {
            Toggle(isOn: Binding(
                get: { draft.mergeAsSameGame },
                set: { newValue in
                    IOSHaptics.light()
                    draft.mergeAsSameGame = newValue
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(IOSLocalization.t("ios_import_merge_same_game"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(IOSDesign.textPrimary)
                    Text(IOSLocalization.t("ios_import_merge_same_game_desc"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(IOSDesign.textSecondary)
                }
            }
            .tint(IOSDesign.themeOrange)
        }
    }

    // MARK: - Sticky Pure White Pill Start CTA

    private var bottomStartBar: some View {
        VStack(spacing: 0) {
            Button {
                IOSHaptics.medium()
                onStart(draft)
            } label: {
                Label(IOSLocalization.t("ios_preflight_start_cta"), systemImage: "sparkles")
            }
            .buttonStyle(.iosAction(.primary, expandsHorizontally: true))
            .disabled(draft.segments.isEmpty || importService.isImporting)
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 16)
        }
        .background(
            LinearGradient(
                stops: [
                    .init(color: IOSDesign.obsidianBg.opacity(0), location: 0.0),
                    .init(color: IOSDesign.obsidianBg.opacity(0.90), location: 0.34),
                    .init(color: IOSDesign.obsidianBg, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }

    // MARK: - Bindings & Helpers

    private func startBinding(for id: UUID) -> Binding<Double> {
        Binding(
            get: { draft.segments.first(where: { $0.id == id })?.startTime ?? 0 },
            set: { newValue in
                guard let idx = draft.segments.firstIndex(where: { $0.id == id }) else { return }
                draft.segments[idx].startTime = newValue
            }
        )
    }

    private func endBinding(for id: UUID) -> Binding<Double> {
        Binding(
            get: { draft.segments.first(where: { $0.id == id })?.endTime ?? 0 },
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
        if loadedPreviewSegmentID == first.id, previewFrame != nil { return }
        if loadedPreviewSegmentID == nil, let initialPreviewFrame {
            previewFrame = initialPreviewFrame
            loadedPreviewSegmentID = first.id
            return
        }
        if let cached = IOSThumbnailCache.image(forRelativePath: first.relativePath) {
            previewFrame = cached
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
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }
}

private struct SegmentGlassThumb: View {
    let url: URL
    let relativePath: String
    @State private var thumb: UIImage?

    var body: some View {
        Color(red: 18.0 / 255.0, green: 15.0 / 255.0, blue: 13.0 / 255.0)
            .overlay {
                if let thumb {
                    Image(uiImage: thumb)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "film")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            .frame(width: 52, height: 34)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75)
            )
            .task(id: url) {
            if let cached = IOSThumbnailCache.image(forRelativePath: relativePath) {
                thumb = cached
                return
            }
            thumb = await IOSPreviewFrameGenerator.generateThumbnail(for: url)
        }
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
