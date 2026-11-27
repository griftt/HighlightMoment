//
//  ImportStepRimMarkView.swift
//  HighlightMoment
//
//  导入向导 · 第三步：多帧标注篮筐 + 质量分级
//

import SwiftUI
#if os(macOS)
import AppKit
#endif

struct ImportStepRimMarkView: View {
    @EnvironmentObject var localization: LocalizationManager
    @ObservedObject var session: ImportSession

    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?
    /// 拖完还没确认的框：等用户点「确定」再落盘
    @State private var pendingBox: RimMarkBox?
    /// 拖框演示只在进入页面后播放一小段，用户一动手或超时即消失
    @State private var showDragDemo = true

    // MARK: 进度反馈
    /// 上一刻的等级，用于判断是升级还是降级
    @State private var lastTier: RimMarkSet.Tier = .none
    /// 非 nil 时在画面上方短暂显示「等级达成」横幅
    @State private var tierUp: RimMarkSet.Tier?
    @State private var tierUpToken = 0
    /// 计数 +1 时轻微放大
    @State private var countPulse = false

    /// 成就阶梯的展示顺序
    private static let ladder: [RimMarkSet.Tier] = [.usable, .standard, .excellent, .perfect]

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text(localization.t("import_rim_title"))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                Text(localization.t("import_rim_range_hint", rangeText))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                Spacer()
            }

            previewCanvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(minHeight: 110)
                .overlay(alignment: .top) {
                    if let tier = tierUp {
                        tierUpBanner(tier)
                            .padding(.top, 10)
                            .transition(.scale(scale: 0.82).combined(with: .opacity))
                    }
                }

            thumbnailStrip
            qualityMeter
        }
        .padding(26)
        .task {
            // 播两轮左右就收起来，避免一直闪
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.4)) { showDragDemo = false }
        }
        .onAppear { lastTier = session.rimMarks.tier }
        .onChange(of: session.rimMarks.tier) { _, newTier in
            let previous = lastTier
            lastTier = newTier
            guard newTier > previous else { return }
            celebrate(newTier)
        }
        .onChange(of: session.rimMarks.count) { oldCount, newCount in
            guard newCount > oldCount else { return }
            countPulse = true
            Task {
                try? await Task.sleep(nanoseconds: 180_000_000)
                withAnimation(.easeOut(duration: 0.25)) { countPulse = false }
            }
        }
    }

    /// 升到新等级：弹横幅 + 阶梯 chip 发光，1.6s 后自动收起
    private func celebrate(_ tier: RimMarkSet.Tier) {
        tierUpToken += 1
        let token = tierUpToken
        withAnimation(.spring(response: 0.34, dampingFraction: 0.72)) {
            tierUp = tier
        }
        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard token == tierUpToken else { return }
            withAnimation(.easeOut(duration: 0.3)) { tierUp = nil }
        }
    }

    private func tierUpBanner(_ tier: RimMarkSet.Tier) -> some View {
        let color = color(for: tier)
        return HStack(spacing: 7) {
            Image(systemName: icon(for: tier))
                .font(.system(size: 12, weight: .bold))
            Text(localization.t("import_rim_tier_up", name(for: tier)))
                .font(.system(size: 12, weight: .bold))
            Image(systemName: "sparkles")
                .font(.system(size: 10))
                .opacity(0.85)
        }
        .foregroundColor(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(
            Capsule().fill(
                LinearGradient(
                    colors: [color.opacity(0.92), color.opacity(0.5)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        )
        .overlay(Capsule().stroke(Color.white.opacity(0.32), lineWidth: 1))
        .shadow(color: color.opacity(0.55), radius: 14, y: 4)
        .allowsHitTesting(false)
    }

    // MARK: - 预览 + 拖框

    private var previewCanvas: some View {
        GeometryReader { geo in
            let imageFrame = fittedImageFrame(in: geo.size)

            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.black.opacity(0.6))

                if let image = session.previewImage {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .rotationEffect(.degrees(session.rotate180 ? 180 : 0))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                } else if session.isLoadingPreview {
                    ProgressView().scaleEffect(0.9)
                } else {
                    Image(systemName: "video.slash")
                        .font(.title)
                        .foregroundColor(.secondary)
                }

                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(Color.white.opacity(0.001))
                        .frame(width: geo.size.width, height: geo.size.height)

                    if let time = currentFrameTime,
                       let box = session.rimMarks.box(at: time),
                       pendingBox == nil {
                        let r = box.viewRect(in: imageFrame)
                        Rectangle()
                            .fill(Color.neonGreen.opacity(0.12))
                            .overlay(Rectangle().stroke(Color.neonGreen, lineWidth: 2))
                            .frame(width: r.width, height: r.height)
                            .offset(x: r.minX, y: r.minY)
                            .allowsHitTesting(false)
                    }

                    if let start = dragStart, let current = dragCurrent {
                        let r = dragRect(start, current)
                        Rectangle()
                            .stroke(Color.brandOrange, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                            .frame(width: r.width, height: r.height)
                            .offset(x: r.minX, y: r.minY)
                            .allowsHitTesting(false)
                    }

                    // 已拖好、等确认的框
                    if let pending = pendingBox, dragStart == nil {
                        let r = pending.viewRect(in: imageFrame)
                        Rectangle()
                            .fill(Color.brandOrange.opacity(0.12))
                            .overlay(
                                Rectangle().stroke(
                                    Color.brandOrange,
                                    style: StrokeStyle(lineWidth: 2, dash: [6, 4])
                                )
                            )
                            .frame(width: r.width, height: r.height)
                            .offset(x: r.minX, y: r.minY)
                            .allowsHitTesting(false)
                    }

                    // 只在刚进页面、还没动手时演示一小段
                    if showDragDemo, session.rimMarks.count == 0, dragStart == nil, pendingBox == nil {
                        dragDemo(size: geo.size)
                    }
                }
                .contentShape(Rectangle())
                .highPriorityGesture(dragGesture(imageFrame: imageFrame))
                .allowsHitTesting(session.previewImage != nil)

                if showDragDemo, session.rimMarks.count == 0, session.previewImage != nil, pendingBox == nil {
                    VStack {
                        Spacer()
                        Text(localization.t("import_rim_demo_hint"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Capsule())
                            .padding(.bottom, 12)
                    }
                    .allowsHitTesting(false)
                }

                // 拖完框后浮出「确定 / 清除」，确定即跳下一张未标注的帧
                if pendingBox != nil || currentFrameTime.flatMap { session.rimMarks.box(at: $0) } != nil {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            confirmBar
                        }
                    }
                    .padding(12)
                    .transition(.opacity)
                }
            }
        }
    }

    /// 画面上浮的确认条：确定落盘并跳下一张，清除丢弃当前框
    private var confirmBar: some View {
        HStack(spacing: 8) {
            Button(action: clearMark) {
                HStack(spacing: 4) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                    Text(localization.t("import_rim_discard"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundColor(.white.opacity(0.85))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.12)))
            }
            .buttonStyle(PressablePlainButtonStyle())
            .keyboardShortcut(.cancelAction)

            Button(action: confirmMark) {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                    Text(localization.t("import_rim_confirm"))
                        .font(.system(size: 12, weight: .bold))
                }
                .foregroundColor(.black.opacity(0.85))
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(
                        LinearGradient(
                            colors: [.neonGreen, .neonGreen.opacity(0.75)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                )
                .shadow(color: Color.neonGreen.opacity(0.45), radius: 8)
            }
            .buttonStyle(PressablePlainButtonStyle())
            .disabled(pendingBox == nil)
            .opacity(pendingBox == nil ? 0.4 : 1)
            .keyboardShortcut(.defaultAction)
        }
        .padding(6)
        .background(Capsule().fill(Color.black.opacity(0.55)))
        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
    }

    /// 当前预览对应的候选帧下标
    /// 用「最近邻」而不是严格相等：进页面时预览可能停在候选时间点之外，
    /// 严格比较会匹配不到，导致标注落在一个不存在的帧上、确定后也不跳转。
    private var currentFrameIndex: Int? {
        let frames = session.candidateFrames
        guard !frames.isEmpty else { return nil }
        var bestIndex = 0
        var bestDistance = Double.greatestFiniteMagnitude
        for (index, frame) in frames.enumerated() {
            let distance = abs(frame.time - session.currentTime)
            if distance < bestDistance {
                bestDistance = distance
                bestIndex = index
            }
        }
        return bestIndex
    }

    /// 当前帧在候选帧里的准确时间
    private var currentFrameTime: TimeInterval? {
        guard let index = currentFrameIndex else { return nil }
        return session.candidateFrames[index].time
    }

    /// 确定：落盘当前框，然后自动跳到下一张未标注的帧
    private func confirmMark() {
        guard let box = pendingBox else { return }
        var marks = session.rimMarks
        marks.set(box, at: currentFrameTime ?? session.currentTime)
        session.rimMarks = marks
        withAnimation(.easeOut(duration: 0.15)) { pendingBox = nil }
        advanceToNextUnmarked()
    }

    /// 清除：有未确认的框就丢弃，否则删掉当前帧已确认的框
    private func clearMark() {
        if pendingBox != nil {
            withAnimation(.easeOut(duration: 0.15)) { pendingBox = nil }
            return
        }
        var marks = session.rimMarks
        marks.remove(at: currentFrameTime ?? session.currentTime)
        session.rimMarks = marks
    }

    /// 环形查找下一张还没标注的帧；全部标完就停在当前帧
    private func advanceToNextUnmarked() {
        let frames = session.candidateFrames
        guard !frames.isEmpty, let currentIndex = currentFrameIndex else { return }
        for offset in 1...frames.count {
            let index = (currentIndex + offset) % frames.count
            if session.rimMarks.box(at: frames[index].time) == nil {
                session.selectFrame(frames[index].id)
                return
            }
        }
    }

    /// 循环演示：虚线框从一点拖开，光标跟着走
    private func dragDemo(size: CGSize) -> some View {
        TimelineView(.animation) { timeline in
            let phase = demoPhase(timeline.date)
            let x0 = size.width * 0.30
            let y0 = size.height * 0.30
            let x1 = size.width * 0.62
            let y1 = size.height * 0.62
            let w = max(3, (x1 - x0) * phase)
            let h = max(3, (y1 - y0) * phase)

            ZStack(alignment: .topLeading) {
                Rectangle()
                    .stroke(Color.neonGreen, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .frame(width: w, height: h)
                    .offset(x: x0, y: y0)

                Image(systemName: "cursorarrow")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.6), radius: 3)
                    .offset(x: x0 + w - 4, y: y0 + h - 4)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .allowsHitTesting(false)
    }

    /// 0→1 循环：前 62% 画框，其余时间停住
    private func demoPhase(_ date: Date) -> CGFloat {
        let cycle = 2.4
        let t = date.timeIntervalSinceReferenceDate
            .truncatingRemainder(dividingBy: cycle) / cycle
        let raw = min(1, t / 0.62)
        return CGFloat(raw * raw * (3 - 2 * raw))
    }

    private func dragGesture(imageFrame: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if dragStart == nil {
                    dragStart = value.startLocation
                    // 用户一动手就收起演示
                    if showDragDemo {
                        withAnimation(.easeOut(duration: 0.2)) { showDragDemo = false }
                    }
                }
                dragCurrent = value.location
            }
            .onEnded { value in
                defer {
                    dragStart = nil
                    dragCurrent = nil
                }
                let rect = dragRect(value.startLocation, value.location)
                if let box = RimMarkBox.fromViewRect(rect, imageFrame: imageFrame) {
                    // 先挂起，等用户点「确定」再落盘
                    withAnimation(.easeOut(duration: 0.12)) { pendingBox = box }
                }
            }
    }

    // MARK: - 候选帧缩略图

    private var thumbnailStrip: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(localization.t("import_rim_pick_frame"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                if loadingFrameCount > 0 {
                    HStack(spacing: 4) {
                        ProgressView()
                            .controlSize(.mini)
                        Text(localization.t("import_rim_frames_loading", loadingFrameCount, session.candidateFrames.count))
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(.secondary.opacity(0.8))
                    }
                } else {
                    Text(localization.t("import_rim_frame_total", session.candidateFrames.count))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(.secondary.opacity(0.7))
                }
                Spacer()
            }

            // 16 帧固定两行铺开，标一张亮一格，收尾时整版发绿
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 8),
                spacing: 7
            ) {
                ForEach(session.candidateFrames) { frame in
                    thumbnail(frame)
                }
            }
        }
    }

    private func thumbnail(_ frame: ImportSession.CandidateFrame) -> some View {
        let isCurrent = frame.id == currentFrameIndex
        let isMarked = session.rimMarks.box(at: frame.time) != nil

        return Button {
            pendingBox = nil
            session.selectFrame(frame.id)
        } label: {
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if let image = frame.image {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .rotationEffect(.degrees(session.rotate180 ? 180 : 0))
                    } else {
                        TileShimmer()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                // 未标注的压暗，标的越亮越有进度感
                .opacity(isMarked ? 1 : 0.5)
                .overlay(alignment: .topTrailing) {
                    if isMarked {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundColor(.neonGreen)
                            .background(Circle().fill(Color.darkBg).padding(2))
                            .padding(3)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .overlay(alignment: .topLeading) {
                    if !isMarked {
                        Text("\(frame.id + 1)")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundColor(.white.opacity(0.75))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.black.opacity(0.55)))
                            .padding(3)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(
                            isCurrent ? Color.brandOrange
                                : (isMarked ? Color.neonGreen.opacity(0.75) : Color.white.opacity(0.12)),
                            lineWidth: isCurrent ? 2 : (isMarked ? 1.5 : 1)
                        )
                )
                .shadow(color: isMarked ? Color.neonGreen.opacity(0.22) : .clear, radius: 4)
                .scaleEffect(isCurrent ? 0.97 : 1)
        }
        .buttonStyle(PressablePlainButtonStyle())
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: isMarked)
        .animation(.easeInOut(duration: 0.15), value: isCurrent)
    }

    // MARK: - 质量分级

    private var qualityMeter: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 14) {
                countBlock
                tierLadder
                Spacer(minLength: 8)
                nextTierLabel
            }

            progressBar

            if !session.rimMarks.isConsistent {
                Label(localization.t("import_rim_inconsistent"), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundColor(.yellow)
            } else if session.rimMarks.count == 0, session.previewImage == nil {
                Label(localization.t("import_rim_hint"), systemImage: "hand.draw")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    /// 已标注张数，标记一次轻微放大
    private var countBlock: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(session.rimMarks.count)")
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundColor(tierColor)
                .contentTransition(.numericText())
                .scaleEffect(countPulse ? 1.16 : 1)
                .animation(.spring(response: 0.3, dampingFraction: 0.55), value: countPulse)
            Text("/ \(RimMarkSet.perfectCount)")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundColor(.secondary)
        }
        .frame(minWidth: 72, alignment: .leading)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: session.rimMarks.count)
    }

    /// 可用 → 标准 → 优秀 → 完美 四格阶梯，达成的点亮
    private var tierLadder: some View {
        HStack(spacing: 6) {
            ForEach(Self.ladder, id: \.rawValue) { tier in
                tierChip(tier)
            }
        }
    }

    private func tierChip(_ tier: RimMarkSet.Tier) -> some View {
        let reached = session.rimMarks.tier >= tier
        let isCurrent = session.rimMarks.tier == tier
        let color = color(for: tier)

        return HStack(spacing: 4) {
            Image(systemName: icon(for: tier))
                .font(.system(size: 9, weight: .bold))
            Text(name(for: tier))
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundColor(reached ? color : Color.secondary.opacity(0.7))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule().fill(reached ? color.opacity(isCurrent ? 0.26 : 0.12) : Color.white.opacity(0.04))
        )
        .overlay(
            Capsule().stroke(
                reached ? color.opacity(isCurrent ? 0.9 : 0.35) : Color.white.opacity(0.08),
                lineWidth: isCurrent ? 1.5 : 1
            )
        )
        .shadow(color: isCurrent ? color.opacity(0.5) : .clear, radius: 9)
        .scaleEffect(isCurrent ? 1.05 : 1)
        .animation(.spring(response: 0.32, dampingFraction: 0.65), value: session.rimMarks.tier)
    }

    @ViewBuilder
    private var nextTierLabel: some View {
        if session.remainingRimMarks > 0 {
            Text(localization.t("import_rim_min_hint", ImportSession.minimumRimMarks, session.remainingRimMarks))
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.brandOrange)
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.2), value: session.rimMarks.count)
        } else if let next = session.rimMarks.nextTier {
            Text(localization.t("import_rim_next_hint", session.rimMarks.marksToNextTier, name(for: next)))
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(color(for: next).opacity(0.9))
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.2), value: session.rimMarks.count)
        } else {
            Text(localization.t("import_rim_perfect_hint"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.neonBlue)
        }
    }

    /// 进度条在 4 / 8 / 12 处有刻度，方便看到离下一档还有多远
    private var progressBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [.brandOrange, .neonGreen, .neonBlue],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(0, geo.size.width * fillFraction))
                    .animation(.spring(response: 0.35, dampingFraction: 0.8), value: fillFraction)

                ForEach([RimMarkSet.standardCount, RimMarkSet.excellentCount, RimMarkSet.perfectCount], id: \.self) { mark in
                    Rectangle()
                        .fill(Color.white.opacity(session.rimMarks.count >= mark ? 0.55 : 0.22))
                        .frame(width: 1, height: 8)
                        .offset(x: geo.size.width * CGFloat(mark) / CGFloat(RimMarkSet.perfectCount) - 0.5)
                }
            }
        }
        .frame(height: 8)
    }

    private var fillFraction: CGFloat {
        min(1, CGFloat(session.rimMarks.count) / CGFloat(RimMarkSet.perfectCount))
    }

    /// 还没出图的候选帧数量，用于显示「加载中」
    private var loadingFrameCount: Int {
        session.candidateFrames.filter { $0.image == nil }.count
    }

    private func name(for tier: RimMarkSet.Tier) -> String {
        switch tier {
        case .none: return localization.t("import_rim_tier_none")
        case .usable: return localization.t("import_rim_tier_usable")
        case .standard: return localization.t("import_rim_tier_standard")
        case .excellent: return localization.t("import_rim_tier_excellent")
        case .perfect: return localization.t("import_rim_tier_perfect")
        }
    }

    private func icon(for tier: RimMarkSet.Tier) -> String {
        switch tier {
        case .none: return "circle.dashed"
        case .usable: return "hand.raised.fill"
        case .standard: return "checkmark.seal.fill"
        case .excellent: return "star.fill"
        case .perfect: return "crown.fill"
        }
    }

    private func color(for tier: RimMarkSet.Tier) -> Color {
        switch tier {
        case .none: return .secondary
        case .usable: return .brandOrange
        case .standard: return .yellow
        case .excellent: return .neonGreen
        case .perfect: return .neonBlue
        }
    }

    private var tierColor: Color { color(for: session.rimMarks.tier) }

    // MARK: - Helpers

    private var rangeText: String {
        let range = session.analysisRange
        return "\(formatTime(range.start)) – \(formatTime(range.end))"
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }

    private func dragRect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(a.x - b.x),
            height: abs(a.y - b.y)
        )
    }

    private func fittedImageFrame(in container: CGSize) -> CGRect {
        guard let image = session.previewImage, image.size.width > 0, image.size.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let imageAspect = image.size.width / image.size.height
        let containerAspect = container.width / max(container.height, 1)
        if imageAspect > containerAspect {
            let h = container.width / imageAspect
            return CGRect(x: 0, y: (container.height - h) / 2, width: container.width, height: h)
        } else {
            let w = container.height * imageAspect
            return CGRect(x: (container.width - w) / 2, y: 0, width: w, height: container.height)
        }
    }
}

// MARK: - 缩略图占位

/// 抽帧还没回来时的骨架屏，避免一片死黑看着像坏了
private struct TileShimmer: View {
    @State private var animate = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Rectangle().fill(Color.white.opacity(0.05))
                LinearGradient(
                    colors: [.clear, Color.white.opacity(0.13), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: geo.size.width * 0.8)
                .offset(x: animate ? geo.size.width : -geo.size.width)
            }
            .clipped()
        }
        .onAppear {
            withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
                animate = true
            }
        }
    }
}
