//
//  CoachMarkOverlay.swift
//  HighlightMoment
//
//  全屏聚光灯挖空蒙层 + 目标呼吸光环 + 气泡自动定位 + 键盘快捷键接管
//

import SwiftUI
#if os(macOS)
import AppKit
#endif

struct CoachMarkOverlay: View {
    @ObservedObject var manager: CoachMarkManager
    @ObservedObject private var theme = ThemeManager.shared

    @State private var measuredBubbleSize: CGSize = CGSize(
        width: CoachMarkBubble.defaultWidth,
        height: 152
    )
    @State private var pulseHighlight = false
    #if os(macOS)
    @State private var keyMonitor: Any?
    #endif

    var body: some View {
        GeometryReader { proxy in
            if let step = manager.currentStep,
               let targetFrame = manager.targetFrames[step.targetID] {
                let containerGlobalOrigin = proxy.frame(in: .global).origin
                let localRect = targetFrame.globalRect.offsetBy(
                    dx: -containerGlobalOrigin.x,
                    dy: -containerGlobalOrigin.y
                )
                let cutoutRect = paddedCutoutRect(
                    rawRect: localRect,
                    padding: targetFrame.padding,
                    containerSize: proxy.size
                )
                if cutoutRect.width > 1, cutoutRect.height > 1 {
                    let layout = CoachMarkLayoutEngine.computeLayout(
                        targetRect: cutoutRect,
                        containerSize: proxy.size,
                        bubbleSize: measuredBubbleSize,
                        preferredPlacement: step.preferredPlacement
                    )

                    ZStack(alignment: .topLeading) {
                        // 1. 全屏暗色挖空蒙层（拦截底层误触）
                        SpotlightCutoutShape(
                            cutoutRect: cutoutRect,
                            cornerRadius: targetFrame.cornerRadius
                        )
                        .fill(Color.black.opacity(0.68), style: FillStyle(eoFill: true))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            // 拦截误触，不穿透到底层控件
                        }

                        // 2. 挖空边缘呼吸光环
                        RoundedRectangle(cornerRadius: targetFrame.cornerRadius, style: .continuous)
                            .strokeBorder(
                                Color.brandOrange.opacity(pulseHighlight ? 0.92 : 0.52),
                                lineWidth: 1.6
                            )
                            .shadow(
                                color: Color.brandOrange.opacity(pulseHighlight ? 0.36 : 0.14),
                                radius: pulseHighlight ? 14 : 6
                            )
                            .frame(width: cutoutRect.width, height: cutoutRect.height)
                            .position(x: cutoutRect.midX, y: cutoutRect.midY)
                            .allowsHitTesting(false)

                        // 3. 深色玻璃气泡卡片
                        CoachMarkBubble(
                            step: step,
                            progressText: manager.progressText,
                            isLastStep: manager.isLastStep,
                            placement: layout.placement,
                            arrowOffset: layout.arrowOffset,
                            onSkip: {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    manager.skip()
                                }
                            },
                            onNext: {
                                withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                                    manager.next()
                                }
                            }
                        )
                        .background(
                            GeometryReader { bubbleGeo in
                                Color.clear
                                    .preference(key: BubbleSizePreferenceKey.self, value: bubbleGeo.size)
                            }
                        )
                        .id(step.id)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        .offset(x: layout.origin.x, y: layout.origin.y)
                    }
                    .animation(.spring(response: 0.36, dampingFraction: 0.84), value: step.id)
                    .animation(.easeOut(duration: 0.2), value: cutoutRect)
                    .onPreferenceChange(BubbleSizePreferenceKey.self) { newSize in
                        if newSize.width > 0, newSize.height > 0 {
                            measuredBubbleSize = newSize
                        }
                    }
                } else {
                    // 侧边栏正在展开过渡中，先保持暗色遮罩避免闪现边缘细线
                    Color.black.opacity(0.68)
                        .contentShape(Rectangle())
                        .onTapGesture {}
                }
            } else if manager.currentStep != nil {
                // 目标视图刚随侧边栏展开尚未上报坐标时，保持遮罩避免短暂闪烁
                Color.black.opacity(0.68)
                    .contentShape(Rectangle())
                    .onTapGesture {}
            }
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                pulseHighlight = true
            }
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
    }

    private func paddedCutoutRect(
        rawRect: CGRect,
        padding: CGFloat,
        containerSize: CGSize
    ) -> CGRect {
        let expanded = rawRect.insetBy(dx: -padding, dy: -padding)
        let bounds = CGRect(origin: .zero, size: containerSize)
        return expanded.intersection(bounds)
    }

    // MARK: - macOS 键盘快捷操作（Esc 跳过，Enter / → 下一步）

    private func installKeyMonitor() {
        #if os(macOS)
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard manager.isPresenting,
                  let step = manager.currentStep,
                  manager.targetFrames[step.targetID] != nil else {
                return event
            }
            switch event.keyCode {
            case 53: // Escape
                Task { @MainActor in
                    withAnimation(.easeInOut(duration: 0.2)) {
                        manager.skip()
                    }
                }
                return nil
            case 36, 76, 124: // Return, Enter, Right Arrow
                Task { @MainActor in
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                        manager.next()
                    }
                }
                return nil
            default:
                return event
            }
        }
        #endif
    }

    private func removeKeyMonitor() {
        #if os(macOS)
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        #endif
    }
}

private struct SpotlightCutoutShape: Shape {
    var cutoutRect: CGRect
    var cornerRadius: CGFloat

    var animatableData: AnimatablePair<
        AnimatablePair<CGFloat, CGFloat>,
        AnimatablePair<CGFloat, CGFloat>
    > {
        get {
            AnimatablePair(
                AnimatablePair(cutoutRect.origin.x, cutoutRect.origin.y),
                AnimatablePair(cutoutRect.size.width, cutoutRect.size.height)
            )
        }
        set {
            cutoutRect = CGRect(
                x: newValue.first.first,
                y: newValue.first.second,
                width: newValue.second.first,
                height: newValue.second.second
            )
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        path.addRoundedRect(
            in: cutoutRect,
            cornerSize: CGSize(width: cornerRadius, height: cornerRadius),
            style: .continuous
        )
        return path
    }
}

private struct BubbleSizePreferenceKey: PreferenceKey {
    static var defaultValue: CGSize = CGSize(width: CoachMarkBubble.defaultWidth, height: 152)

    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next.width > 0, next.height > 0 {
            value = next
        }
    }
}
