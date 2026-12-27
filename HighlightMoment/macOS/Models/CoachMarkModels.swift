//
//  CoachMarkModels.swift
//  HighlightMoment
//
//  聚光灯气泡引导：目标标识、步骤/剧本模型、Anchor 采集与自动避让布局引擎
//

import SwiftUI

// MARK: - 引导目标标识

enum CoachMarkTargetID: String, Hashable, CaseIterable {
    case dashboardImportZone = "dashboard.importZone"
    case dashboardCameraGuide = "dashboard.cameraGuide"
    case sidebarLibrary = "sidebar.library"
    case sidebarSettings = "sidebar.settings"

    /// 该引导目标位于侧边栏中，讲解时需要确保侧边栏处于展开状态
    var requiresSidebarVisible: Bool {
        switch self {
        case .sidebarLibrary, .sidebarSettings:
            return true
        case .dashboardImportZone, .dashboardCameraGuide:
            return false
        }
    }
}

// MARK: - 气泡方位

enum CoachMarkPlacement: String, Equatable {
    case top
    case bottom
    case leading
    case trailing
    case auto

    var opposite: CoachMarkPlacement {
        switch self {
        case .top: return .bottom
        case .bottom: return .top
        case .leading: return .trailing
        case .trailing: return .leading
        case .auto: return .bottom
        }
    }
}

// MARK: - 步骤与剧本定义

struct CoachMarkStep: Identifiable, Equatable {
    let id: String
    let targetID: CoachMarkTargetID
    let icon: String
    let titleKey: String
    let messageKey: String
    let preferredPlacement: CoachMarkPlacement

    init(
        id: String,
        targetID: CoachMarkTargetID,
        icon: String,
        titleKey: String,
        messageKey: String,
        preferredPlacement: CoachMarkPlacement = .auto
    ) {
        self.id = id
        self.targetID = targetID
        self.icon = icon
        self.titleKey = titleKey
        self.messageKey = messageKey
        self.preferredPlacement = preferredPlacement
    }
}

struct CoachMarkTour: Identifiable, Equatable {
    let id: String
    let steps: [CoachMarkStep]

    /// 首次启动：工作台 4 步核心引导
    static let dashboardOnboarding = CoachMarkTour(
        id: "tour.dashboard.v1",
        steps: [
            CoachMarkStep(
                id: "dashboard.import",
                targetID: .dashboardImportZone,
                icon: "square.and.arrow.down.on.square.fill",
                titleKey: "coach_dashboard_import_title",
                messageKey: "coach_dashboard_import_desc",
                preferredPlacement: .bottom
            ),
            CoachMarkStep(
                id: "dashboard.camera_guide",
                targetID: .dashboardCameraGuide,
                icon: "camera.viewfinder",
                titleKey: "coach_dashboard_guide_title",
                messageKey: "coach_dashboard_guide_desc",
                preferredPlacement: .top
            ),
            CoachMarkStep(
                id: "sidebar.library",
                targetID: .sidebarLibrary,
                icon: "play.rectangle.on.rectangle.fill",
                titleKey: "coach_sidebar_library_title",
                messageKey: "coach_sidebar_library_desc",
                preferredPlacement: .trailing
            ),
            CoachMarkStep(
                id: "sidebar.settings",
                targetID: .sidebarSettings,
                icon: "slider.horizontal.3",
                titleKey: "coach_sidebar_settings_title",
                messageKey: "coach_sidebar_settings_desc",
                preferredPlacement: .trailing
            )
        ]
    )
}

// MARK: - 全局坐标采集（兼容 macOS NavigationSplitView 跨列 NSHostingView）

struct CoachMarkTargetFrame: Equatable {
    let globalRect: CGRect
    let cornerRadius: CGFloat
    let padding: CGFloat
}

private struct CoachMarkTargetModifier: ViewModifier {
    @EnvironmentObject private var coachMarkManager: CoachMarkManager
    let id: CoachMarkTargetID
    let cornerRadius: CGFloat
    let padding: CGFloat

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { newRect in
                coachMarkManager.updateTargetFrame(
                    id: id,
                    globalRect: newRect,
                    cornerRadius: cornerRadius,
                    padding: padding
                )
            }
            .onDisappear {
                coachMarkManager.removeTargetFrame(id: id)
            }
    }
}

extension View {
    /// 声明该视图为聚光灯引导的高亮目标，零侵入自动追踪窗口内真实位置
    func coachMarkTarget(
        _ id: CoachMarkTargetID,
        cornerRadius: CGFloat = 14,
        padding: CGFloat = 6
    ) -> some View {
        modifier(CoachMarkTargetModifier(id: id, cornerRadius: cornerRadius, padding: padding))
    }
}

// MARK: - 纯函数布局引擎（自动避让 + 箭头对齐）

struct CoachMarkBubbleLayout: Equatable {
    /// 实际生效的气泡相对目标方位（不会是 .auto）
    let placement: CoachMarkPlacement
    /// 气泡左上角坐标（相对于容器）
    let origin: CGPoint
    /// 箭头相对气泡中心轴的偏移（水平方向或垂直方向）
    let arrowOffset: CGFloat
}

enum CoachMarkLayoutEngine {
    static func computeLayout(
        targetRect: CGRect,
        containerSize: CGSize,
        bubbleSize: CGSize,
        preferredPlacement: CoachMarkPlacement,
        spacing: CGFloat = 14,
        edgeMargin: CGFloat = 16,
        arrowSafeInset: CGFloat = 26
    ) -> CoachMarkBubbleLayout {
        let spaceTop = targetRect.minY - edgeMargin
        let spaceBottom = containerSize.height - targetRect.maxY - edgeMargin
        let spaceLeading = targetRect.minX - edgeMargin
        let spaceTrailing = containerSize.width - targetRect.maxX - edgeMargin

        let neededVertical = bubbleSize.height + spacing
        let neededHorizontal = bubbleSize.width + spacing

        let resolvedPlacement = resolvePlacement(
            preferred: preferredPlacement,
            spaceTop: spaceTop,
            spaceBottom: spaceBottom,
            spaceLeading: spaceLeading,
            spaceTrailing: spaceTrailing,
            neededVertical: neededVertical,
            neededHorizontal: neededHorizontal
        )

        var origin: CGPoint
        switch resolvedPlacement {
        case .top:
            origin = CGPoint(
                x: targetRect.midX - bubbleSize.width / 2,
                y: targetRect.minY - spacing - bubbleSize.height
            )
        case .bottom, .auto:
            origin = CGPoint(
                x: targetRect.midX - bubbleSize.width / 2,
                y: targetRect.maxY + spacing
            )
        case .leading:
            origin = CGPoint(
                x: targetRect.minX - spacing - bubbleSize.width,
                y: targetRect.midY - bubbleSize.height / 2
            )
        case .trailing:
            origin = CGPoint(
                x: targetRect.maxX + spacing,
                y: targetRect.midY - bubbleSize.height / 2
            )
        }

        // 将气泡安全钳位在容器可视范围内
        let maxX = max(edgeMargin, containerSize.width - bubbleSize.width - edgeMargin)
        let maxY = max(edgeMargin, containerSize.height - bubbleSize.height - edgeMargin)
        origin.x = min(max(origin.x, edgeMargin), maxX)
        origin.y = min(max(origin.y, edgeMargin), maxY)

        // 计算箭头偏移量，使箭头尽量精准指向目标中心
        let arrowOffset: CGFloat
        switch resolvedPlacement {
        case .top, .bottom, .auto:
            let bubbleMidX = origin.x + bubbleSize.width / 2
            let rawOffset = targetRect.midX - bubbleMidX
            let maxOffset = max(0, bubbleSize.width / 2 - arrowSafeInset)
            arrowOffset = min(max(rawOffset, -maxOffset), maxOffset)
        case .leading, .trailing:
            let bubbleMidY = origin.y + bubbleSize.height / 2
            let rawOffset = targetRect.midY - bubbleMidY
            let maxOffset = max(0, bubbleSize.height / 2 - arrowSafeInset)
            arrowOffset = min(max(rawOffset, -maxOffset), maxOffset)
        }

        return CoachMarkBubbleLayout(
            placement: resolvedPlacement,
            origin: origin,
            arrowOffset: arrowOffset
        )
    }

    private static func resolvePlacement(
        preferred: CoachMarkPlacement,
        spaceTop: CGFloat,
        spaceBottom: CGFloat,
        spaceLeading: CGFloat,
        spaceTrailing: CGFloat,
        neededVertical: CGFloat,
        neededHorizontal: CGFloat
    ) -> CoachMarkPlacement {
        func fits(_ placement: CoachMarkPlacement) -> Bool {
            switch placement {
            case .top: return spaceTop >= neededVertical
            case .bottom: return spaceBottom >= neededVertical
            case .leading: return spaceLeading >= neededHorizontal
            case .trailing: return spaceTrailing >= neededHorizontal
            case .auto: return false
            }
        }

        if preferred != .auto {
            if fits(preferred) {
                return preferred
            }
            if fits(preferred.opposite) {
                return preferred.opposite
            }
        }

        // 按剩余空间从大到小自动选最宽裕的方向
        let candidates: [(CoachMarkPlacement, CGFloat)] = [
            (.bottom, spaceBottom - neededVertical),
            (.top, spaceTop - neededVertical),
            (.trailing, spaceTrailing - neededHorizontal),
            (.leading, spaceLeading - neededHorizontal)
        ]

        if let best = candidates.max(by: { $0.1 < $1.1 }) {
            return best.0
        }
        return .bottom
    }
}
