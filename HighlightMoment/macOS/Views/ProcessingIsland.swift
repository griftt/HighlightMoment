//
//  ProcessingIsland.swift
//  HighlightMoment
//
//  后台分析灵动岛：App 失焦 / 最小化 / 隐藏时，在屏幕顶部居中浮出分析进度。
//  紧凑态只显示进度与进球数，悬停展开后可以暂停、终止或回到应用。
//

import SwiftUI
import Combine
import AppKit

// MARK: - 悬浮面板

final class ProcessingIslandPanel: NSPanel {

    /// 展开态宽度（含控制按钮和进度条）
    static let expandedWidth: CGFloat = 372 * 0.7   // ≈ 260
    /// 展开态在菜单栏下面多出来的内容区高度
    static let expandedBottomHeight: CGFloat = 64
    /// 底部两侧圆角半径（收起态和展开态共用）
    static let bottomCornerRadius: CGFloat = 12
    /// 探不到菜单栏高度时的兜底（收起态高度 = 菜单栏高度）
    static let menuBarFallbackHeight: CGFloat = 32

    init() {
        super.init(
            contentRect: NSRect(
                origin: .zero,
                size: NSSize(width: Self.expandedWidth, height: Self.menuBarFallbackHeight)
            ),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        // 顶到屏幕最上沿、压在菜单栏之上，才能和物理刘海连成一整块黑
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        // Cmd+H 隐藏 App 时，默认会把面板一起隐藏；关掉才能在后台继续显示进度
        canHide = false
        isOpaque = false
        backgroundColor = .clear
        // 透明窗口的窗口阴影会画成矩形灰框，改用 SwiftUI 的胶囊阴影
        hasShadow = false
        isMovableByWindowBackground = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
    }

    // 允许按钮接收点击；nonactivatingPanel 保证点击不会把 App 激活到前台
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - Presenter

final class ProcessingIslandPresenter: ObservableObject {

    @Published private(set) var phase: IslandPhase = .hidden
    @Published private(set) var isExpanded = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var goalCount: Int = 0
    @Published private(set) var isPaused = false

    /// 屏幕顶沿到菜单栏下沿的距离。刘海屏取辅助区高度，普通屏取 visibleFrame 差。
    /// 收起态高度就等于它；展开态在它下面再接 64pt 内容区。
    @Published private(set) var menuBarInset: CGFloat = 0
    /// 物理刘海宽度。收起态在刘海两侧留空，把进度和进球数放到两边
    @Published private(set) var notchWidth: CGFloat = 0

    /// 是否需要菜单栏下面那块内容区：悬停展开或结束提示时都要
    var showsBottomArea: Bool {
        if isExpanded { return true }
        switch phase {
        case .completed, .failed: return true
        case .hidden, .running: return false
        }
    }

    /// 菜单栏视觉高度：刘海辅助区（32）比「窗口实际开始的位置」（38）矮 6pt，
    /// 只按辅助区取会让岛比菜单栏看起来矮一截，所以两者取大。
    private func menuBarInset(for screen: NSScreen) -> CGFloat {
        let notchBand = screen.auxiliaryTopLeftArea?.height ?? 0
        let windowTopGap = max(0, screen.frame.maxY - screen.visibleFrame.maxY)
        return max(notchBand, windowTopGap)
    }

    private func notchWidth(for screen: NSScreen) -> CGFloat {
        guard let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea else { return 0 }
        return max(0, right.minX - left.maxX)
    }

    private weak var viewModel: ProcessingViewModel?
    private var panel: ProcessingIslandPanel?
    private var cancellables = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []

    private var outcome: IslandOutcome?
    private var outcomeAt: Date?
    /// 被最小化的 App 窗口。以通知里拿到的窗口对象为准，
    /// 不依赖 NSApp.windows 的当前内容（窗口最小化后不一定会留在该列表里）
    private var minimizedWindowIDs: Set<ObjectIdentifier> = []
    private var wasProcessing = false
    private var suppressNextOutcome = false
    private var autoHideWorkItem: DispatchWorkItem?
    private var collapseWorkItem: DispatchWorkItem?

    /// App 还在前台时缓存主窗口所在屏幕，失焦后继续用它定位
    private var preferredScreen: NSScreen?

    // MARK: 生命周期

    func attach(to viewModel: ProcessingViewModel) {
        guard self.viewModel !== viewModel else { return }
        self.viewModel = viewModel

        cancellables.removeAll()
        viewModel.$isProcessing
            .combineLatest(viewModel.$isPaused, viewModel.$progress, viewModel.$generatedClips)
            .receive(on: RunLoop.main)
            .sink { [weak self] isProcessing, isPaused, progress, clips in
                self?.handleUpdate(isProcessing: isProcessing, isPaused: isPaused, progress: progress, goalCount: clips.count)
            }
            .store(in: &cancellables)

        observeAppLifecycle()
        handleUpdate(
            isProcessing: viewModel.isProcessing,
            isPaused: viewModel.isPaused,
            progress: viewModel.progress,
            goalCount: viewModel.generatedClips.count
        )
    }

    deinit {
        // 跳过 detach 的情况下（最小化窗口时不拆岛）也要摘掉通知，避免闭包常驻
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    func detach() {
        cancellables.removeAll()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        autoHideWorkItem?.cancel()
        collapseWorkItem?.cancel()
        hidePanel()
        // 先切断 panel → NSHostingView → presenter 的强引用，再释放面板
        panel?.contentView = nil
        panel = nil
        viewModel = nil
        minimizedWindowIDs.removeAll()
        wasProcessing = false
        suppressNextOutcome = false
        outcome = nil
        outcomeAt = nil
        preferredScreen = nil
    }

    private func observeAppLifecycle() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSApplication.didBecomeActiveNotification,
            NSApplication.didResignActiveNotification,
            NSApplication.didHideNotification,
            NSApplication.didUnhideNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
            // 窗口被最小化 / 移出屏幕时 occlusionState 会变化，用它兜底
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.willCloseNotification
        ]
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                self?.handleLifecycleEvent(name: name, window: note.object as? NSWindow)
            })
        }
        // 换屏 / 插拔显示器 / 改分辨率时重新定位
        observers.append(center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.repositionIfVisible()
        })
    }

    private func handleLifecycleEvent(name: Notification.Name, window: NSWindow?) {
        guard let window, !(window is NSPanel) else {
            evaluate()
            return
        }

        switch name {
        case NSWindow.didMiniaturizeNotification:
            minimizedWindowIDs.insert(ObjectIdentifier(window))
        case NSWindow.didDeminiaturizeNotification:
            minimizedWindowIDs.remove(ObjectIdentifier(window))
        case NSWindow.willCloseNotification:
            // 关闭最小化的窗口后要清掉记录，否则岛会一直以为是后台状态
            minimizedWindowIDs.remove(ObjectIdentifier(window))
        default:
            break
        }
        evaluate()
    }

    // MARK: 状态推导

    private func handleUpdate(isProcessing: Bool, isPaused: Bool, progress: Double, goalCount: Int) {
        if self.progress != progress {
            self.progress = progress
        }
        if self.goalCount != goalCount {
            self.goalCount = goalCount
        }
        if self.isPaused != isPaused {
            self.isPaused = isPaused
        }

        if wasProcessing && !isProcessing {
            recordOutcome()
        } else if isProcessing {
            outcome = nil
            outcomeAt = nil
            suppressNextOutcome = false
        }
        wasProcessing = isProcessing
        evaluate()
    }

    private func recordOutcome() {
        if suppressNextOutcome {
            suppressNextOutcome = false
            outcome = nil
            outcomeAt = nil
            return
        }

        // 用户主动终止：不弹结束态
        if viewModel?.lastSummary?.wasStoppedEarly == true {
            outcome = nil
            outcomeAt = nil
            return
        }

        // 只有拿到正常结束的 summary 才算完成；其余（报错、状态异常）都按中断处理
        if let summary = viewModel?.lastSummary, !summary.wasStoppedEarly {
            outcome = .completed(goalCount: summary.totalGoals)
        } else {
            outcome = .failed
        }
        outcomeAt = Date()
    }

    func evaluate() {
        guard let viewModel else {
            apply(.hidden)
            return
        }

        // 只在前台时更新，失焦后沿用最后一次的屏幕，避免岛跑到用户正在操作的副屏
        if NSApp.isActive {
            preferredScreen = NSApp.mainWindow?.screen ?? NSApp.keyWindow?.screen ?? NSScreen.main
        }
        if let screen = preferredScreen ?? NSApp.mainWindow?.screen ?? NSScreen.main {
            let inset = menuBarInset(for: screen)
            let resolvedInset = inset > 0 ? inset : ProcessingIslandPanel.menuBarFallbackHeight
            if menuBarInset != resolvedInset {
                menuBarInset = resolvedInset
            }
            let resolvedNotchWidth = notchWidth(for: screen)
            if notchWidth != resolvedNotchWidth {
                notchWidth = resolvedNotchWidth
            }
        }

        let next = IslandState.phase(
            isProcessing: viewModel.isProcessing,
            isPaused: viewModel.isPaused,
            progress: viewModel.progress,
            goalCount: viewModel.generatedClips.count,
            appIsActive: NSApp.isActive,
            windowIsMiniaturized: hasMiniaturizedWindow || appWindowsAreOffScreen,
            appIsHidden: NSApp.isHidden,
            outcome: outcome,
            outcomeAt: outcomeAt,
            now: Date()
        )
        apply(next)
    }

    private var hasMiniaturizedWindow: Bool {
        if !minimizedWindowIDs.isEmpty { return true }
        // 兜底：岛挂上之前窗口就已经处于最小化状态
        return NSApp.windows.contains { $0.isMiniaturized && !($0 is NSPanel) }
    }

    /// App 是否已经没有可用的主窗口：最小化、被移出屏幕或被完全遮挡。
    /// 用 occlusionState 而不是只看 isMiniaturized，避免部分窗口在最小化后
    /// 仍报告「可见」导致岛不出现。
    private var appWindowsAreOffScreen: Bool {
        let windows = NSApp.windows.filter { !($0 is NSPanel) && $0.canBecomeMain }
        guard !windows.isEmpty else { return true }
        return windows.allSatisfy {
            $0.isMiniaturized || !$0.occlusionState.contains(.visible)
        }
    }

    // MARK: 面板控制

    private func apply(_ next: IslandPhase) {
        let previous = phase
        if previous != next {
            phase = next
        }

        switch next {
        case .hidden:
            if previous != .hidden { hidePanel() }
        case .running:
            autoHideWorkItem?.cancel()
            autoHideWorkItem = nil
            showPanelIfNeeded()
        case .completed, .failed:
            showPanelIfNeeded()
            if previous != next { scheduleAutoHide() }
        }
    }

    private func showPanelIfNeeded() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        if !panel.isVisible {
            panel.setFrame(targetFrame(), display: true)
            panel.orderFrontRegardless()
        }
    }

    private func hidePanel() {
        autoHideWorkItem?.cancel()
        autoHideWorkItem = nil
        panel?.orderOut(nil)
        if isExpanded { isExpanded = false }
    }

    private func scheduleAutoHide() {
        autoHideWorkItem?.cancel()
        // 按结束时刻的剩余时间算，避免中途进入后台把「完成」硬生生拉长一整轮
        let elapsed = outcomeAt.map { Date().timeIntervalSince($0) } ?? 0
        let remaining = max(0, IslandState.outcomeDisplayDuration - elapsed) + 0.05
        let work = DispatchWorkItem { [weak self] in
            self?.evaluate()
        }
        autoHideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)
    }

    private func repositionIfVisible() {
        guard let panel, panel.isVisible else { return }
        panel.setFrame(targetFrame(), display: true)
    }

    private func makePanel() -> ProcessingIslandPanel {
        let panel = ProcessingIslandPanel()
        let root = ProcessingIslandView(presenter: self)
            .environmentObject(LocalizationManager.shared)
        let hosting = NSHostingView(rootView: root)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        panel.setFrame(targetFrame(), display: false)
        return panel
    }

    private func targetFrame() -> NSRect {
        guard let screen = preferredScreen ?? NSApp.mainWindow?.screen ?? NSScreen.main else {
            return NSRect(x: 0, y: 0, width: ProcessingIslandPanel.expandedWidth, height: ProcessingIslandPanel.menuBarFallbackHeight)
        }

        let bandHeight = menuBarInset > 0 ? menuBarInset : ProcessingIslandPanel.menuBarFallbackHeight
        let totalHeight = bandHeight + (showsBottomArea ? ProcessingIslandPanel.expandedBottomHeight : 0)

        // 收起态和展开态同宽：展开时只向下长高，横向不跳
        let width = ProcessingIslandPanel.expandedWidth

        return NSRect(
            x: screen.frame.midX - width / 2,
            y: screen.frame.maxY - totalHeight,
            width: width,
            height: totalHeight
        )
    }

    private func animatePanelFrame() {
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            panel.animator().setFrame(targetFrame(), display: true)
        }
    }

    // MARK: 交互

    func setExpanded(_ expanded: Bool) {
        collapseWorkItem?.cancel()
        if expanded {
            guard !isExpanded else { return }
            isExpanded = true
            animatePanelFrame()
        } else {
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.isExpanded else { return }
                self.isExpanded = false
                self.animatePanelFrame()
            }
            collapseWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
        }
    }

    func togglePause() {
        guard let viewModel else { return }
        if viewModel.isPaused {
            viewModel.resume()
        } else {
            viewModel.pause()
        }
    }

    func stop() {
        suppressNextOutcome = true
        viewModel?.stop()
        evaluate()
    }

    func activateApp() {
        if let miniaturized = NSApp.windows.first(where: { $0.isMiniaturized && !($0 is NSPanel) }) {
            miniaturized.deminiaturize(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows
            .first { !($0 is NSPanel) && $0.isVisible }?
            .makeKeyAndOrderFront(nil)
        evaluate()
    }
}

// MARK: - 灵动岛视图

struct ProcessingIslandView: View {
    @EnvironmentObject var localization: LocalizationManager
    @ObservedObject var presenter: ProcessingIslandPresenter

    var body: some View {
        Group {
            switch presenter.phase {
            case .hidden:
                Color.clear
            case .running(_, _, let paused):
                runningContent(paused: paused)
            case .completed(let goalCount):
                terminalContent(
                    icon: "checkmark.circle.fill",
                    tint: .neonGreen,
                    text: localization.t("island_completed", goalCount)
                )
            case .failed:
                terminalContent(
                    icon: "exclamationmark.triangle.fill",
                    tint: .brandRed,
                    text: localization.t("island_failed")
                )
            }
        }
        // 顶部对齐：窗口高度正在动画时，内容不会被居中上顶（那一下就是「刘海跳」）
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // 确保背景 shape 也撑满整个面板，而不是被内容压缩
        .background(
            islandShape
                .fill(Color.black.opacity(0.97))
                .overlay(
                    islandShape
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        )
        .contentShape(islandShape)
        // 点岛身 = 回到应用；暂停/终止按钮会自己吃掉点击，不受影响
        .onTapGesture { presenter.activateApp() }
        .help(localization.t("island_back_to_app"))
        // SwiftUI 的 onHover 依赖 key window 的 tracking area，App 非激活时收不到；
        // 岛恰恰只在非激活时出现，所以用 .activeAlways 的 NSTrackingArea 自己追踪
        .background(
            HoverTrackingView { isHovering in
                presenter.setExpanded(isHovering)
            }
        )
        .animation(.easeInOut(duration: 0.22), value: presenter.phase)
    }

    /// 两种状态同一个形状：顶部直角贴着屏幕边，底部两侧圆角
    private var islandShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: ProcessingIslandPanel.bottomCornerRadius,
            bottomTrailingRadius: ProcessingIslandPanel.bottomCornerRadius,
            topTrailingRadius: 0,
            style: .continuous
        )
    }

    // MARK: 运行态

    @ViewBuilder
    private func runningContent(paused: Bool) -> some View {
        if presenter.isExpanded {
            expandedRunningContent(paused: paused)
        } else {
            compactRunningContent(paused: paused)
        }
    }

    /// 展开态：菜单栏那一条保持和收起态完全一样的「进度 | 刘海 | 进球数」；
    /// 下面一行只放进度环、进度条、暂停和终止，整体不再有大片留白。
    private func expandedRunningContent(paused: Bool) -> some View {
        VStack(spacing: 0) {
            flankingBand(paused: paused)
                .frame(height: presenter.menuBarInset)

            HStack(spacing: 10) {
                progressRing(paused: paused)

                progressBar(paused: paused)
                    .frame(height: 4)
                    .padding(.horizontal, 4)

                controlButton(
                    icon: paused ? "play.fill" : "pause.fill",
                    tint: paused ? .neonGreen : .neonBlue,
                    help: localization.t(paused ? "island_resume" : "island_pause")
                ) {
                    presenter.togglePause()
                }

                controlButton(
                    icon: "stop.fill",
                    tint: .brandRed,
                    help: localization.t("island_stop")
                ) {
                    presenter.stop()
                }
            }
            .padding(.horizontal, 16)
            .frame(maxHeight: .infinity)
        }
    }

    /// 收起态：只有菜单栏那一条高，内容就是同一条信息带，悬停才向下展开
    private func compactRunningContent(paused: Bool) -> some View {
        flankingBand(paused: paused)
            .frame(height: presenter.menuBarInset)
    }

    /// 刘海两侧的信息带：左边进度、右边进球数。
    /// 收起态整块就是它；展开态把它放在菜单栏那一条里，展开前后文字不移动。
    private func flankingBand(paused: Bool) -> some View {
        HStack(spacing: 0) {
            Text("\(Int((presenter.progress * 100).rounded()))%")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(paused ? Color.neonGreen : .white.opacity(0.85))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 6)
                .help(localization.t(paused ? "island_paused" : "island_analyzing"))

            // 物理刘海的位置留空，两边文字紧贴刘海；普通屏 notchWidth = 0，自然居中
            Color.clear
                .frame(width: presenter.notchWidth)

            HStack(spacing: 4) {
                Image(systemName: "basketball.fill")
                    .font(.system(size: 9))
                    .foregroundColor(.brandOrange)
                Text("\(presenter.goalCount)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.85))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 6)
            .help(localization.t("island_goals", presenter.goalCount))
        }
        .frame(maxWidth: .infinity)
    }

    /// 细进度条：占满中间的空档，让展开态不至于中间一大片黑
    private func progressBar(paused: Bool) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(paused ? Color.neonGreen : Color.brandOrange)
                    .frame(width: max(geo.size.width * presenter.progress, 3))
            }
        }
        .animation(.easeOut(duration: 0.3), value: presenter.progress)
    }

    private func progressRing(paused: Bool) -> some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.14), lineWidth: 3)
            Circle()
                .trim(from: 0, to: max(0.02, min(1, presenter.progress)))
                .stroke(
                    paused ? Color.neonGreen : Color.brandOrange,
                    style: StrokeStyle(lineWidth: 3, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 20, height: 20)
        .animation(.easeOut(duration: 0.25), value: presenter.progress)
    }

    private func controlButton(icon: String, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(tint)
                .frame(width: 26, height: 26)
                .background(tint.opacity(0.16))
                .clipShape(Circle())
                .overlay(Circle().stroke(tint.opacity(0.38), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: 结束态

    private func terminalContent(icon: String, tint: Color, text: String) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(tint)
                Text(text)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
            }
            .padding(.horizontal, 14)
            Spacer(minLength: 0)
        }
        .padding(.top, presenter.menuBarInset)
    }
}

// MARK: - Hover 追踪

/// SwiftUI 的 `.onHover` 依赖 key window 的 tracking area，
/// App 非激活时通常收不到事件；而灵动岛只在 App 非激活时出现。
/// 这里用 `.activeAlways` 的 NSTrackingArea 保证后台也能展开。
private struct HoverTrackingView: NSViewRepresentable {
    let onHoverChanged: (Bool) -> Void

    func makeNSView(context: Context) -> HoverTrackingNSView {
        let view = HoverTrackingNSView()
        view.onHoverChanged = onHoverChanged
        return view
    }

    func updateNSView(_ nsView: HoverTrackingNSView, context: Context) {
        nsView.onHoverChanged = onHoverChanged
    }
}

final class HoverTrackingNSView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }
}
