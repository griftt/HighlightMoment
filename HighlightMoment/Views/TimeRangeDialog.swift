//
//  TimeRangeDialog.swift
//  HighlightMoment
//
//  升级版：导入前视频预览、180° 旋转矫正、可视化滑块选段与多视频队列预览

import SwiftUI
import AVFoundation
#if os(macOS)
import AppKit
#endif

struct TimeRangeDialog: View {
    @EnvironmentObject var localization: LocalizationManager
    
    let videoURLs: [URL]
    let videoDuration: Double
    let onConfirm: ([VideoTaskItem]) -> Void
    let onCancel: () -> Void
    
    @State private var useCustomRange: Bool = false
    @State private var startSeconds: Double = 0
    @State private var endSeconds: Double = 0
    @State private var rotate180: Bool = false
    @State private var mergeAsSameGame: Bool = true
    @State private var previewImage: NSImage?
    @State private var isLoadingPreview: Bool = true
    @State private var durationsByURL: [URL: Double] = [:]
    @State private var previewTask: Task<Void, Never>?
    @State private var cachedGenerator: AVAssetImageGenerator?

    // 手动标注篮筐（其他机位自动识别不到时使用）
    @State private var manualRimBox: RimMarkBox?
    @State private var rimDragStart: CGPoint?
    @State private var rimDragCurrent: CGPoint?
    
    private var isBatch: Bool { videoURLs.count > 1 }
    private var primaryURL: URL? { videoURLs.first }
    private var isChapteredSeries: Bool { Self.looksLikeChapteredSeries(videoURLs) }
    
    var body: some View {
        VStack(spacing: 0) {
            headerSection
            
            ScrollView {
                VStack(spacing: 18) {
                    previewSection
                    batchOrRangeSection
                }
                .padding(20)
            }
            
            footerSection
        }
        .frame(width: 540)
        .frame(maxHeight: 640)
        .background(Color.darkBg)
        .cornerRadius(18)
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.55), radius: 24)
        .onAppear {
            endSeconds = max(1, videoDuration)
            if let first = primaryURL {
                setupGenerator(for: first)
                schedulePreview(at: min(1.0, max(0, videoDuration * 0.05)), immediate: true)
            }
            loadAllDurations()
        }
        .onDisappear {
            previewTask?.cancel()
            cachedGenerator?.cancelAllCGImageGeneration()
        }
    }
    
    // MARK: - Subviews
    
    private var headerSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(isBatch ? localization.t("import_batch_title", videoURLs.count) : localization.t("timerange_title"))
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                
                if let first = primaryURL {
                    let subtitle = isBatch
                        ? localization.t("import_batch_subtitle", videoURLs.count)
                        : "\(first.lastPathComponent) · \(formatTime(videoDuration))"
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            
            Spacer()
            
            Button(action: onCancel) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .background(Color.black.opacity(0.32))
    }
    
    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(localization.t("import_preview_title"), systemImage: "eye.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
                Spacer()
                Button(action: {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                        rotate180.toggle()
                        // 画面翻转后，已标注的筐跟着转，始终套在篮筐上
                        if let box = manualRimBox {
                            manualRimBox = box.rotated180()
                        }
                    }
                }) {
                    HStack(spacing: 6) {
                        Image(systemName: "rotate.right.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text(rotate180 ? localization.t("import_rotate_on") : localization.t("import_rotate_180"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(rotate180 ? Color.brandOrange.opacity(0.28) : Color.white.opacity(0.08))
                    .foregroundColor(rotate180 ? .brandOrange : .white.opacity(0.9))
                    .cornerRadius(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(rotate180 ? Color.brandOrange : Color.white.opacity(0.15), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
            
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.black.opacity(0.6))
                    .aspectRatio(16/9, contentMode: .fit)
                
                if let img = previewImage {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .rotationEffect(.degrees(rotate180 ? 180 : 0))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                } else if isLoadingPreview {
                    ProgressView()
                        .scaleEffect(0.85)
                } else {
                    Image(systemName: "video.slash")
                        .font(.title)
                        .foregroundColor(.secondary)
                }
                
                if rotate180 {
                    VStack {
                        HStack {
                            Spacer()
                            Text("180°")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.brandOrange)
                                .foregroundColor(.white)
                                .cornerRadius(6)
                                .padding(10)
                        }
                        Spacer()
                    }
                }
            }
            .frame(maxHeight: 210)
            .overlay { rimMarkOverlay }

            HStack(spacing: 8) {
                Image(systemName: manualRimBox == nil ? "rectangle.dashed" : "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(manualRimBox == nil ? .secondary : .neonGreen)
                Text(manualRimBox == nil
                     ? localization.t("import_rim_mark_hint")
                     : localization.t("import_rim_mark_done"))
                    .font(.caption)
                    .foregroundColor(manualRimBox == nil ? .secondary : .neonGreen)
                Spacer()
                if manualRimBox != nil {
                    Button(action: { manualRimBox = nil }) {
                        Text(localization.t("import_rim_mark_clear"))
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.brandOrange)
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(localization.t("import_rotate_hint"))
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(14)
        .background(Color.white.opacity(0.04))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
    
    @ViewBuilder
    private var batchOrRangeSection: some View {
        if isBatch {
            batchQueueSection
        } else if videoDuration > 1 {
            rangeSliderSection
        }
    }
    
    private var batchQueueSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 同场球局归并开关
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Toggle(isOn: $mergeAsSameGame) {
                        HStack(spacing: 8) {
                            Image(systemName: "link.circle.fill")
                                .foregroundColor(.brandOrange)
                            Text(localization.t("import_same_game_toggle"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white)
                            if isChapteredSeries {
                                Text(localization.t("import_chapter_detected"))
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(.neonGreen)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.neonGreen.opacity(0.16))
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    .toggleStyle(SwitchToggleStyle(tint: .brandOrange))
                }

                Text(localization.t("import_same_game_desc"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .background(Color.brandOrange.opacity(mergeAsSameGame ? 0.08 : 0.02))
            .cornerRadius(9)
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .stroke(mergeAsSameGame ? Color.brandOrange.opacity(0.32) : Color.white.opacity(0.06), lineWidth: 1)
            )

            Label(localization.t("import_queue_list", videoURLs.count), systemImage: "list.bullet.rectangle")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white.opacity(0.9))
            
            VStack(spacing: 6) {
                ForEach(Array(videoURLs.enumerated()), id: \.offset) { idx, url in
                    HStack(spacing: 10) {
                        Text("\(idx + 1)")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(.brandOrange)
                            .frame(width: 22, height: 22)
                            .background(Color.brandOrange.opacity(0.15))
                            .cornerRadius(6)
                        Text(url.lastPathComponent)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.9))
                            .lineLimit(1)
                        Spacer()
                        if let dur = durationsByURL[url] {
                            Text(formatTime(dur))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.25))
                    .cornerRadius(8)
                }
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.04))
        .cornerRadius(12)
    }
    
    private let minRangeDuration: Double = 30.0

    private var effectiveMinRangeDuration: Double {
        min(minRangeDuration, max(1.0, videoDuration))
    }

    private var rangeSliderSection: some View {
        let selectedSpan = max(0, endSeconds - startSeconds)
        let isShortVideo = videoDuration <= minRangeDuration
        return VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $useCustomRange) {
                HStack(spacing: 8) {
                    Image(systemName: "timeline.selection")
                        .foregroundColor(.neonBlue)
                    Text(localization.t("import_custom_range_toggle"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: .brandOrange))

            if useCustomRange {
                VStack(spacing: 10) {
                    // 单行起止时间 + 已选时长指示
                    HStack(alignment: .center, spacing: 8) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color.neonGreen)
                                .frame(width: 6, height: 6)
                            Text(localization.t("timerange_start"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.secondary)
                            Text(formatTime(startSeconds))
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundColor(.neonGreen)
                        }

                        Spacer()

                        Text(localization.isChinese
                             ? "已选 \(formatTime(selectedSpan))"
                             : "Selected \(formatTime(selectedSpan))")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white.opacity(0.9))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.08))
                            .clipShape(Capsule())

                        Spacer()

                        HStack(spacing: 6) {
                            Text(formatTime(endSeconds))
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundColor(.brandOrange)
                            Text(localization.t("timerange_end"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.secondary)
                            Circle()
                                .fill(Color.brandOrange)
                                .frame(width: 6, height: 6)
                        }
                    }

                    // 单条双向范围滑块（两头均可调，最短 30s，中间可整体平移）
                    DualThumbTimeRangeSlider(
                        startValue: $startSeconds,
                        endValue: $endSeconds,
                        totalDuration: max(1.0, videoDuration),
                        minSpan: effectiveMinRangeDuration,
                        onScrub: { previewTime, isFinal in
                            schedulePreview(at: previewTime, immediate: isFinal)
                        }
                    )
                    .frame(height: 30)
                    .disabled(isShortVideo)
                    .opacity(isShortVideo ? 0.55 : 1.0)

                    HStack {
                        Text(formatTime(0))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.secondary.opacity(0.75))
                        Spacer()
                        Text(isShortVideo
                             ? (localization.isChinese ? "视频不足 30 秒，将分析完整视频" : "Video under 30s; full video will be analyzed")
                             : (localization.isChinese ? "拖动两端调整起止位置，最短保留 30 秒" : "Drag either handle to trim (min 30s)"))
                            .font(.system(size: 10))
                            .foregroundColor(.secondary.opacity(0.8))
                        Spacer()
                        Text(formatTime(videoDuration))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.secondary.opacity(0.75))
                    }
                }
            } else {
                Text(localization.t("timerange_preview_format", localization.t("timerange_beginning"), localization.t("timerange_ending")))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.04))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
    
    private var footerSection: some View {
        HStack(spacing: 12) {
            Button(action: onCancel) {
                Text(localization.t("cancel"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(10)
            }
            .buttonStyle(.plain)
            
            Button(action: handleConfirm) {
                HStack(spacing: 8) {
                    Image(systemName: "bolt.fill")
                    Text(isBatch
                         ? localization.t("import_start_batch", videoURLs.count)
                         : localization.t("timerange_confirm"))
                }
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .background(
                    LinearGradient(
                        colors: [.brandOrange, .brandRed],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .cornerRadius(10)
                .shadow(color: .brandOrange.opacity(0.3), radius: 8)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .background(Color.black.opacity(0.25))
    }
    
    // MARK: - 手动标注篮筐

    /// 覆盖在预览帧上的拖框层
    private var rimMarkOverlay: some View {
        GeometryReader { geo in
            let frame = fittedImageFrame(in: geo.size)
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(rimDragGesture(imageFrame: frame))

                if let box = manualRimBox {
                    let r = box.viewRect(in: frame)
                    Rectangle()
                        .fill(Color.neonGreen.opacity(0.12))
                        .overlay(Rectangle().stroke(Color.neonGreen, lineWidth: 2))
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                        .allowsHitTesting(false)
                }

                if let start = rimDragStart, let current = rimDragCurrent {
                    let r = dragRect(start, current)
                    Rectangle()
                        .stroke(Color.brandOrange, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                        .allowsHitTesting(false)
                }
            }
        }
        .allowsHitTesting(previewImage != nil)
    }

    private func rimDragGesture(imageFrame: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                if rimDragStart == nil { rimDragStart = value.startLocation }
                rimDragCurrent = value.location
            }
            .onEnded { value in
                defer {
                    rimDragStart = nil
                    rimDragCurrent = nil
                }
                let rect = dragRect(value.startLocation, value.location)
                if let box = RimMarkBox.fromViewRect(rect, imageFrame: imageFrame) {
                    manualRimBox = box
                }
            }
    }

    private func dragRect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(a.x - b.x),
            height: abs(a.y - b.y)
        )
    }

    /// 预览图在容器内 aspect-fit 后的实际显示区域
    private func fittedImageFrame(in container: CGSize) -> CGRect {
        guard let img = previewImage, img.size.width > 0, img.size.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let imageAspect = img.size.width / img.size.height
        let containerAspect = container.width / max(container.height, 1)
        if imageAspect > containerAspect {
            let h = container.width / imageAspect
            return CGRect(x: 0, y: (container.height - h) / 2, width: container.width, height: h)
        } else {
            let w = container.height * imageAspect
            return CGRect(x: (container.width - w) / 2, y: 0, width: w, height: container.height)
        }
    }

    // MARK: - Helpers

    private func handleConfirm() {
        let sharedSession: String? = (isBatch && mergeAsSameGame)
            ? Self.deriveSharedSessionName(from: videoURLs)
            : nil

        let items: [VideoTaskItem] = videoURLs.enumerated().map { idx, url in
            let dur = durationsByURL[url] ?? (idx == 0 ? videoDuration : AVURLAsset(url: url).duration.seconds)
            let safeDur = dur.isFinite ? dur : 0
            if !isBatch && useCustomRange {
                return VideoTaskItem(
                    url: url,
                    startTime: startSeconds > 0 ? startSeconds : nil,
                    endTime: endSeconds < videoDuration - 0.5 ? endSeconds : nil,
                    rotate180: rotate180,
                    duration: safeDur,
                    sharedSessionName: nil,
                    manualRimBox: manualRimBox?.rect
                )
            } else {
                return VideoTaskItem(
                    url: url,
                    startTime: nil,
                    endTime: nil,
                    rotate180: rotate180,
                    duration: safeDur,
                    sharedSessionName: sharedSession,
                    manualRimBox: manualRimBox?.rect
                )
            }
        }
        onConfirm(items)
    }

    /// 识别大疆 Osmo Action / GoPro / 常见运动相机连续分片命名特征
    private static func looksLikeChapteredSeries(_ urls: [URL]) -> Bool {
        guard urls.count >= 2 else { return false }
        let stems = urls.map { $0.deletingPathExtension().lastPathComponent.uppercased() }
        // DJI_2026xxxx_001 / DJI_0001 / GX010042 / GH010042
        let djiOrGoPro = stems.allSatisfy {
            $0.hasPrefix("DJI_") || $0.hasPrefix("GX0") || $0.hasPrefix("GH0") || $0.hasPrefix("GP0")
        }
        if djiOrGoPro { return true }

        // 通用前缀一致判断（前 4 个字符相同）
        let firstPrefix = String(stems[0].prefix(4))
        if firstPrefix.count >= 4 && stems.allSatisfy({ $0.hasPrefix(firstPrefix) }) {
            return true
        }
        return false
    }

    /// 生成归并后的统一场次目录名
    private static func deriveSharedSessionName(from urls: [URL]) -> String {
        guard let first = urls.first else { return "MergedGame" }
        let rawStem = first.deletingPathExtension().lastPathComponent
        // 去掉末尾常见的 _001 / -01 等分片尾缀
        let cleaned = rawStem.replacingOccurrences(
            of: #"[_\-]\d{1,3}$"#,
            with: "",
            options: .regularExpression
        )
        let base = cleaned.isEmpty ? rawStem : cleaned
        return LocalizationManager.shared.isChinese
            ? "\(base)_同场\(urls.count)段"
            : "\(base)_Game\(urls.count)pt"
    }
    
    private func setupGenerator(for url: URL) {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 270)
        // 允许邻近关键帧快速解码，拖动滑块零卡顿
        let fastTolerance = CMTime(seconds: 2.0, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = fastTolerance
        generator.requestedTimeToleranceAfter = fastTolerance
        self.cachedGenerator = generator
    }
    
    private func schedulePreview(at seconds: Double, immediate: Bool) {
        previewTask?.cancel()
        guard let generator = cachedGenerator else { return }
        
        previewTask = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 160_000_000)
                if Task.isCancelled { return }
            }
            
            let targetTime = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
            let cgImg: CGImage? = await Task.detached(priority: .userInitiated) {
                try? generator.copyCGImage(at: targetTime, actualTime: nil)
            }.value
            
            if Task.isCancelled { return }
            await MainActor.run {
                if let cgImg = cgImg {
                    self.previewImage = NSImage(cgImage: cgImg, size: CGSize(width: cgImg.width, height: cgImg.height))
                }
                self.isLoadingPreview = false
            }
        }
    }
    
    private func loadAllDurations() {
        Task.detached {
            var map: [URL: Double] = [:]
            for url in videoURLs {
                let d = AVURLAsset(url: url).duration.seconds
                map[url] = d.isFinite ? d : 0
            }
            await MainActor.run {
                self.durationsByURL = map
            }
        }
    }
    
    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
}

// MARK: - 单条双向时间范围滑块（最短间隔约束 + 零重叠外置手柄 + 中段平移）

private struct DualThumbTimeRangeSlider: View {
    @Binding var startValue: Double
    @Binding var endValue: Double
    let totalDuration: Double
    let minSpan: Double
    let onScrub: (Double, Bool) -> Void

    private enum DragMode {
        case start
        case end
        case window
    }

    @State private var activeMode: DragMode? = nil
    @State private var grabOffset: CGFloat = 0
    @State private var dragInitialStart: Double = 0
    @State private var dragInitialEnd: Double = 0

    private let handleWidth: CGFloat = 14
    private let handleHeight: CGFloat = 26
    private let trackHeight: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let safeTotal = max(1.0, totalDuration)
            let effectiveMin = min(minSpan, safeTotal)
            let usableWidth = max(1.0, geo.size.width - handleWidth * 2)

            let startRatio = min(max(startValue / safeTotal, 0), 1)
            let endRatio = min(max(endValue / safeTotal, 0), 1)

            let startX = handleWidth + CGFloat(startRatio) * usableWidth
            let endX = handleWidth + CGFloat(endRatio) * usableWidth
            let midY = geo.size.height / 2

            ZStack(alignment: .leading) {
                // 底层完整轨道
                Capsule()
                    .fill(Color.white.opacity(0.1))
                    .frame(height: trackHeight)
                    .overlay(
                        Capsule()
                            .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
                    )

                // 选中区间高亮条
                RoundedRectangle(cornerRadius: 4)
                    .fill(
                        LinearGradient(
                            colors: [.neonGreen.opacity(0.9), .brandOrange],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(4, endX - startX + 4), height: trackHeight + 2)
                    .position(x: (startX + endX) / 2, y: midY)
                    .shadow(
                        color: Color.brandOrange.opacity(activeMode == .window ? 0.45 : 0.2),
                        radius: activeMode == .window ? 8 : 4
                    )

                // 左手柄（开始时间，外置在 startX 左侧，避免最短 30s 时与右手柄重叠）
                handleView(color: .neonGreen, isActive: activeMode == .start)
                    .position(x: startX - handleWidth / 2, y: midY)

                // 右手柄（结束时间，外置在 endX 右侧）
                handleView(color: .brandOrange, isActive: activeMode == .end)
                    .position(x: endX + handleWidth / 2, y: midY)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        if activeMode == nil {
                            let x = value.startLocation.x
                            let leftCenter = startX - handleWidth / 2
                            let rightCenter = endX + handleWidth / 2
                            let distLeft = abs(x - leftCenter)
                            let distRight = abs(x - rightCenter)

                            if x >= startX + 8 && x <= endX - 8 {
                                activeMode = .window
                                dragInitialStart = startValue
                                dragInitialEnd = endValue
                            } else if distLeft <= distRight {
                                activeMode = .start
                                grabOffset = (distLeft <= handleWidth + 8) ? (x - startX) : 0
                            } else {
                                activeMode = .end
                                grabOffset = (distRight <= handleWidth + 8) ? (x - endX) : 0
                            }
                        }

                        guard let mode = activeMode else { return }
                        switch mode {
                        case .start:
                            let targetX = value.location.x - grabOffset
                            let rawTime = Double((targetX - handleWidth) / usableWidth) * safeTotal
                            let clamped = min(max(0, rawTime), max(0, endValue - effectiveMin))
                            startValue = clamped
                            onScrub(clamped, false)

                        case .end:
                            let targetX = value.location.x - grabOffset
                            let rawTime = Double((targetX - handleWidth) / usableWidth) * safeTotal
                            let clamped = max(min(safeTotal, rawTime), min(safeTotal, startValue + effectiveMin))
                            endValue = clamped
                            onScrub(clamped, false)

                        case .window:
                            let deltaTime = Double(value.translation.width / usableWidth) * safeTotal
                            let span = max(effectiveMin, dragInitialEnd - dragInitialStart)
                            let newStart = min(max(0, dragInitialStart + deltaTime), max(0, safeTotal - span))
                            startValue = newStart
                            endValue = min(safeTotal, newStart + span)
                            onScrub(newStart, false)
                        }
                    }
                    .onEnded { _ in
                        if let mode = activeMode {
                            switch mode {
                            case .start, .window:
                                onScrub(startValue, true)
                            case .end:
                                onScrub(endValue, true)
                            }
                        }
                        activeMode = nil
                        grabOffset = 0
                    }
            )
        }
    }

    private func handleView(color: Color, isActive: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(color)
                .frame(width: handleWidth, height: handleHeight)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.white.opacity(isActive ? 0.95 : 0.45), lineWidth: isActive ? 1.5 : 1)
                )
                .shadow(color: color.opacity(isActive ? 0.65 : 0.25), radius: isActive ? 8 : 3)

            // 中心双竖线抓手纹理
            HStack(spacing: 2) {
                Capsule()
                    .fill(Color.black.opacity(0.45))
                    .frame(width: 1.5, height: 10)
                Capsule()
                    .fill(Color.black.opacity(0.45))
                    .frame(width: 1.5, height: 10)
            }
        }
        .scaleEffect(isActive ? 1.08 : 1.0)
        .animation(.spring(response: 0.2, dampingFraction: 0.8), value: isActive)
    }
}

