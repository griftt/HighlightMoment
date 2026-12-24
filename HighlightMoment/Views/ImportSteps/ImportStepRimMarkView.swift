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

    // MARK: 放大查看（仅查看，不影响框选；GPU 合成，零额外解码）
    /// 1 = 原图；>1 为放大倍率
    @State private var zoomScale: CGFloat = 1
    /// 放大后的平移偏移（view 坐标）
    @State private var zoomOffset: CGSize = .zero
    /// 拖拽过程中的临时偏移
    @State private var panDelta: CGSize = .zero
    /// 当前这次拖拽是在框选还是在平移
    @State private var dragMode: DragMode?

    // MARK: 自由缩放（滚轮 / 触控板捏合）
    @State private var isHoveringCanvas = false
    @State private var hoverLocation: CGPoint = .zero
    @State private var canvasSize: CGSize = .zero
    @State private var scrollMonitor: Any?
    @State private var magnifyBaseScale: CGFloat = 1
    @State private var isMagnifying = false

    /// 放大上限
    private static let maxZoom: CGFloat = 6

    private var isZoomed: Bool { zoomScale > 1 }

    private enum DragMode {
        case box
        case pan
    }

    // MARK: 进度反馈
    /// 上一刻的等级，用于判断是升级还是降级
    @State private var lastTier: RimMarkSet.Tier = .none
    /// 非 nil 时在画面上方短暂显示「等级达成」横幅
    @State private var tierUp: RimMarkSet.Tier?
    @State private var tierUpToken = 0
    /// 计数 +1 时轻微放大
    @State private var countPulse = false
    /// 已落盘标注的撤销栈（最多保留 20 步）
    @State private var undoStack: [RimMarkSet] = []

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
        .onAppear {
            lastTier = session.rimMarks.tier
            installScrollMonitor()
        }
        .onDisappear { removeScrollMonitor() }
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
        .onChange(of: session.currentTime) { _, _ in
            // 切帧后回到 1x，避免下一张还停在上一个放大位置
            guard isZoomed else { return }
            resetZoom()
        }
        .onExitCommand {
            // Esc：先退出放大，再取消还没落盘的框；不动已保存的标注
            if isZoomed {
                resetZoom()
            } else if pendingBox != nil {
                withAnimation(.easeOut(duration: 0.15)) { pendingBox = nil }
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

                // 图片 + 标注层：整体做缩放/平移（GPU 合成，不重新解码）
                zoomableContent(imageFrame: imageFrame, container: geo.size)
                    .scaleEffect(zoomScale)
                    .offset(x: zoomOffset.width + panDelta.width,
                            y: zoomOffset.height + panDelta.height)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    // 光标 + 指针位置：滚轮以鼠标位置为中心缩放
                    .onContinuousHover(coordinateSpace: .local) { phase in
                        switch phase {
                        case .active(let point):
                            hoverLocation = point
                            isHoveringCanvas = true
                            if session.previewImage != nil { NSCursor.crosshair.set() }
                        case .ended:
                            isHoveringCanvas = false
                            NSCursor.arrow.set()
                        }
                    }

                if session.isLoadingPreview && session.previewImage == nil {
                    ProgressView().scaleEffect(0.9)
                } else if session.previewImage == nil {
                    Image(systemName: "video.slash")
                        .font(.title)
                        .foregroundColor(.secondary)
                }

                // 拖框提示：一直显示到用户标出第一张，避免演示结束后不知道怎么操作
                if !isZoomed, session.rimMarks.count == 0, session.previewImage != nil, pendingBox == nil {
                    VStack {
                        Spacer()
                        HStack(spacing: 5) {
                            Image(systemName: "cursorarrow.motionlines")
                                .font(.system(size: 10, weight: .semibold))
                            Text(localization.t("import_rim_demo_hint"))
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.62))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
                        .padding(.bottom, 12)
                    }
                    .allowsHitTesting(false)
                }

                // 缩放提示：1x 时告诉用户怎么放大，放大后提示平移/还原
                if session.previewImage != nil {
                    VStack {
                        HStack {
                            Spacer()
                            // 提示本身也是按钮：不想双击的用户可以直接点它放大 / 还原
                            Button(action: { toggleZoom(container: geo.size) }) {
                                HStack(spacing: 4) {
                                    Image(systemName: isZoomed ? "arrow.down.right.and.arrow.up.left" : "magnifyingglass")
                                        .font(.system(size: 9, weight: .semibold))
                                    Text(localization.t(isZoomed ? "import_rim_zoom_hint" : "import_rim_zoom_in_tip"))
                                        .font(.system(size: 10, weight: .medium))
                                }
                                .foregroundColor(.white.opacity(0.85))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.black.opacity(0.55))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .help(localization.t("import_rim_zoom_in_tip"))
                            .padding(10)
                        }
                        Spacer()
                    }
                }

                // 放大后也能直接框选并确认，不再强制先还原
                if canConfirm {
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
            .onAppear { canvasSize = geo.size }
            .onChange(of: geo.size) { _, newValue in canvasSize = newValue }
        }
    }

    /// 图片 + 标注层（不含手势/确认条），整体可被缩放平移
    private func zoomableContent(imageFrame: CGRect, container: CGSize) -> some View {
        ZStack {
            if let image = session.previewImage {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .rotationEffect(.degrees(session.rotate180 ? 180 : 0))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            ZStack(alignment: .topLeading) {
                // 未放大时才接收拖框/平移手势的命中区域
                Rectangle()
                    .fill(Color.white.opacity(0.001))
                    .frame(width: container.width, height: container.height)

                let scale = max(zoomScale, 1)
                let strokeWidth: CGFloat = 0.75 / scale
                let dashPattern: [CGFloat] = [4.0 / scale, 3.0 / scale]

                if let time = currentFrameTime,
                   let box = session.rimMarks.box(at: time),
                   pendingBox == nil {
                    let r = box.viewRect(in: imageFrame)
                    Rectangle()
                        .fill(Color.neonGreen.opacity(0.08))
                        .overlay(Rectangle().stroke(Color.neonGreen, lineWidth: strokeWidth))
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                        .allowsHitTesting(false)
                }

                if let start = dragStart, let current = dragCurrent {
                    let r = dragRect(start, current)
                    Rectangle()
                        .fill(Color.brandOrange.opacity(0.16))
                        .overlay(
                            Rectangle().stroke(
                                Color.brandOrange,
                                style: StrokeStyle(lineWidth: strokeWidth, dash: dashPattern)
                            )
                        )
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                        .allowsHitTesting(false)
                }

                if let pending = pendingBox, dragStart == nil {
                    let r = pending.viewRect(in: imageFrame)
                    Rectangle()
                        .fill(Color.brandOrange.opacity(0.24))
                        .overlay(
                            Rectangle().stroke(
                                Color.brandOrange,
                                style: StrokeStyle(lineWidth: strokeWidth, dash: dashPattern)
                            )
                        )
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                        .allowsHitTesting(false)
                }

                if !isZoomed, showDragDemo, session.rimMarks.count == 0, dragStart == nil, pendingBox == nil {
                    dragDemo(size: container)
                }
            }
            .contentShape(Rectangle())
            // 拖拽与双击必须同时可识别：highPriority + minimumDistance 0 会吞掉双击
            .simultaneousGesture(dragGesture(imageFrame: imageFrame, container: container))
            .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                    toggleZoom(container: container)
                }
            )
            // 触控板双指捏合：连续自由缩放
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        if !isMagnifying {
                            isMagnifying = true
                            magnifyBaseScale = zoomScale
                        }
                        let target = min(max(magnifyBaseScale * value.magnification, 1), Self.maxZoom)
                        guard target > 0, zoomScale > 0 else { return }
                        zoom(
                            factor: target / zoomScale,
                            anchor: CGPoint(x: container.width / 2, y: container.height / 2),
                            container: container
                        )
                    }
                    .onEnded { _ in
                        isMagnifying = false
                        if zoomScale <= 1.01 { resetZoom() }
                    }
            )
            .allowsHitTesting(session.previewImage != nil)
        }
        .contentShape(Rectangle())
    }

    /// 双击在 1x ↔ 2x 间切换；回到 1x 时清空平移
    private func toggleZoom(container: CGSize) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            if isZoomed {
                zoomScale = 1
                zoomOffset = .zero
                panDelta = .zero
            } else {
                zoomScale = 2
                zoomOffset = .zero
                panDelta = .zero
            }
        }
    }

    /// 以 anchor（画布坐标）为不动点，自由缩放到当前倍数的 factor 倍
    private func zoom(factor: CGFloat, anchor: CGPoint, container: CGSize) {
        guard container.width > 0, container.height > 0, factor > 0 else { return }
        let old = zoomScale
        let new = min(max(old * factor, 1), Self.maxZoom)
        guard abs(new - old) > 0.0005 else { return }

        let center = CGPoint(x: container.width / 2, y: container.height / 2)
        let ratio = new / old
        // 保持 anchor 下的画面点不动：offset 按比例反向补偿
        let proposed = CGSize(
            width: zoomOffset.width * ratio + (anchor.x - center.x) * (1 - ratio),
            height: zoomOffset.height * ratio + (anchor.y - center.y) * (1 - ratio)
        )
        let maxX = max(0, container.width * (new - 1) / 2)
        let maxY = max(0, container.height * (new - 1) / 2)

        zoomScale = new
        zoomOffset = CGSize(
            width: min(maxX, max(-maxX, proposed.width)),
            height: min(maxY, max(-maxY, proposed.height))
        )
        panDelta = .zero
    }

    /// 滚轮 / 触控板滚动缩放：只在指针位于画布上时拦截，以鼠标位置为中心
    private func installScrollMonitor() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard isHoveringCanvas, session.previewImage != nil, canvasSize.width > 0 else {
                return event
            }
            let raw = event.hasPreciseScrollingDeltas
                ? event.scrollingDeltaY
                : event.scrollingDeltaY * 6
            guard abs(raw) > 0.001 else { return event }
            zoom(
                factor: exp(raw * 0.012),
                anchor: hoverLocation,
                container: canvasSize
            )
            return nil
        }
    }

    private func removeScrollMonitor() {
        if let monitor = scrollMonitor {
            NSEvent.removeMonitor(monitor)
            scrollMonitor = nil
        }
    }

    /// 提交一次平移：手势坐标在未缩放的局部空间里，需乘回缩放倍数才能跟手
    private func commitPan(translation: CGSize, container: CGSize) {
        let scaled = CGSize(
            width: translation.width * zoomScale,
            height: translation.height * zoomScale
        )
        let maxX = max(0, container.width * (zoomScale - 1) / 2)
        let maxY = max(0, container.height * (zoomScale - 1) / 2)
        let newX = zoomOffset.width + scaled.width
        let newY = zoomOffset.height + scaled.height
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            zoomOffset = CGSize(
                width: min(maxX, max(-maxX, newX)),
                height: min(maxY, max(-maxY, newY))
            )
            panDelta = .zero
        }
    }

    /// 回到 1x
    private func resetZoom() {
        withAnimation(.easeOut(duration: 0.18)) {
            zoomScale = 1
            zoomOffset = .zero
            panDelta = .zero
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
            .keyboardShortcut(.delete, modifiers: [])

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
            .disabled(!canConfirm)
            .opacity(canConfirm ? 1 : 0.4)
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

    /// 当前帧有未确认的框，或已经标注过，才允许点「确定」
    private var canConfirm: Bool {
        if pendingBox != nil { return true }
        guard let time = currentFrameTime else { return false }
        return session.rimMarks.box(at: time) != nil
    }

    /// 确定：有未确认的框就落盘，然后自动跳到下一张未标注的帧
    private func confirmMark() {
        if let box = pendingBox {
            pushUndo()
            var marks = session.rimMarks
            marks.set(box, at: currentFrameTime ?? session.currentTime)
            session.rimMarks = marks
            withAnimation(.easeOut(duration: 0.15)) { pendingBox = nil }
        }
        advanceToNextUnmarked()
    }

    /// 清除：有未确认的框就丢弃，否则删掉当前帧已确认的框
    private func clearMark() {
        if pendingBox != nil {
            withAnimation(.easeOut(duration: 0.15)) { pendingBox = nil }
            return
        }
        pushUndo()
        var marks = session.rimMarks
        marks.remove(at: currentFrameTime ?? session.currentTime)
        session.rimMarks = marks
    }

    private func pushUndo() {
        undoStack.append(session.rimMarks)
        if undoStack.count > 20 {
            undoStack.removeFirst()
        }
    }

    /// ⌘Z：撤销上一次落盘或清除
    private func undoLastMark() {
        guard let previous = undoStack.popLast() else { return }
        pendingBox = nil
        withAnimation(.easeOut(duration: 0.15)) { session.rimMarks = previous }
    }

    /// ← / →：切到上一帧 / 下一帧，不跨越两端
    private func stepFrame(_ offset: Int) {
        let frames = session.candidateFrames
        guard !frames.isEmpty else { return }
        let current = currentFrameIndex ?? 0
        let next = min(max(current + offset, 0), frames.count - 1)
        guard next != current else { return }
        pendingBox = nil
        session.selectFrame(frames[next].id)
    }

    private var canStepBack: Bool {
        guard let current = currentFrameIndex else { return false }
        return current > 0
    }

    private var canStepForward: Bool {
        guard let current = currentFrameIndex else { return false }
        return current < session.candidateFrames.count - 1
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

    private func dragGesture(imageFrame: CGRect, container: CGSize) -> some Gesture {
        // 手势在 scaleEffect 内部，局部触发距离需按当前缩放倍数折算，避免放大后画小框不跟手
        let minDistance = max(1, 4 / max(zoomScale, 1))
        return DragGesture(minimumDistance: minDistance, coordinateSpace: .local)
            .onChanged { value in
                if dragMode == nil {
                    // 放大后默认仍然是框选；按住 ⌥ 才切换成平移
                    let wantsPan = isZoomed && NSEvent.modifierFlags.contains(.option)
                    dragMode = wantsPan ? .pan : .box
                    if !wantsPan {
                        dragStart = value.startLocation
                        // 用户一动手就收起演示
                        if showDragDemo {
                            withAnimation(.easeOut(duration: 0.2)) { showDragDemo = false }
                        }
                    }
                }

                switch dragMode {
                case .some(.pan):
                    panDelta = CGSize(
                        width: value.translation.width * zoomScale,
                        height: value.translation.height * zoomScale
                    )
                case .some(.box):
                    dragCurrent = value.location
                case .none:
                    break
                }
            }
            .onEnded { value in
                let mode = dragMode
                dragMode = nil
                defer {
                    dragStart = nil
                    dragCurrent = nil
                }

                if mode == .pan {
                    commitPan(translation: value.translation, container: container)
                    return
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

                HStack(spacing: 5) {
                    Button(action: undoLastMark) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 10, weight: .semibold))
                            .frame(width: 22, height: 22)
                            .background(Color.white.opacity(undoStack.isEmpty ? 0.04 : 0.09))
                            .foregroundColor(undoStack.isEmpty ? .secondary.opacity(0.4) : .white.opacity(0.85))
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .disabled(undoStack.isEmpty)
                    .keyboardShortcut("z", modifiers: .command)
                    .help(localization.t("import_rim_undo"))

                    Button(action: { stepFrame(-1) }) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .bold))
                            .frame(width: 22, height: 22)
                            .background(Color.white.opacity(canStepBack ? 0.09 : 0.04))
                            .foregroundColor(canStepBack ? .white.opacity(0.85) : .secondary.opacity(0.4))
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canStepBack)
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .help(localization.t("import_rim_prev_frame"))

                    Text("\((currentFrameIndex ?? 0) + 1) / \(session.candidateFrames.count)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(.secondary.opacity(0.85))
                        .frame(minWidth: 42)

                    Button(action: { stepFrame(1) }) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .frame(width: 22, height: 22)
                            .background(Color.white.opacity(canStepForward ? 0.09 : 0.04))
                            .foregroundColor(canStepForward ? .white.opacity(0.85) : .secondary.opacity(0.4))
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canStepForward)
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .help(localization.t("import_rim_next_frame"))
                }
            }

            // 自由标注说明：可任意点选、跳过，标满 3 张即可
            HStack(spacing: 8) {
                Text(localization.t("import_rim_free_hint"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary.opacity(0.85))
                Spacer()
                Text(localization.t("import_rim_keys_hint"))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(.secondary.opacity(0.55))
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
                // Color.clear 底 + overlay 的按钮命中区不可靠，显式声明整块缩略图可点
                .contentShape(Rectangle())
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
