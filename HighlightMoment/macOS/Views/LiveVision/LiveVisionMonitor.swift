//
//  LiveVisionMonitor.swift
//  HighlightMoment
//
//  实时视觉监看窗口：自适应比例帧画面 + 实时检测叠加层 + 状态药丸 +
//  GOAL 帧边框闪光；无实时帧时回退到静态预览与旧版篮筐框。
//

import SwiftUI
import VideoAnalysisSDK

struct LiveVisionMonitor: View {
    @ObservedObject var livePreview: LivePreviewModel
    let fallbackPreview: PlatformImage?
    let fallbackRimBox: CGRect?
    let isPaused: Bool
    let liveVisionEnabled: Bool
    let goalFlashToken: Int
    let onFrameRectChange: (CGRect) -> Void

    @EnvironmentObject private var localization: LocalizationManager

    private let hoopTeal = Color(red: 0.20, green: 0.82, blue: 0.72)

    private var activeFrame: LivePreviewFrame? {
        liveVisionEnabled ? livePreview.latest : nil
    }

    private var videoSize: CGSize {
        if let cg = activeFrame?.image, cg.width > 0, cg.height > 0 {
            return CGSize(width: cg.width, height: cg.height)
        }
        if let fallbackPreview, fallbackPreview.size.width > 0, fallbackPreview.size.height > 0 {
            return fallbackPreview.size
        }
        return CGSize(width: 16, height: 9)
    }

    private var hasAnyImage: Bool {
        activeFrame?.image != nil || fallbackPreview != nil
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.black.opacity(0.82))

            GeometryReader { geo in
                monitorContent(size: geo.size)
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(borderGradient, lineWidth: 1.2)
        )
        .overlay {
            if liveVisionEnabled {
                GoalFlashBorder(token: goalFlashToken)
            }
        }
        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
    }

    private var borderGradient: LinearGradient {
        let locked = activeFrame?.isCalibrated ?? (fallbackRimBox != nil)
        let colors: [Color] = locked
            ? [Color.neonGreen.opacity(0.6), Color.brandOrange.opacity(0.28)]
            : [Color.brandOrange.opacity(0.45), Color.white.opacity(0.08)]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    @ViewBuilder
    private func monitorContent(size: CGSize) -> some View {
        let fit = AspectFit.rect(videoSize: videoSize, in: size)

        ZStack(alignment: .topLeading) {
            // 视频画面（等比适配，黑边区域保持暗底）：单张持久 Image 原位替换新帧，
            // 不使用 id/transition/淡入淡出，避免 15fps 帧间隔短于动画时长时画面被持续压暗
            ZStack {
                if let cg = activeFrame?.image {
                    Image(decorative: cg, scale: 1)
                        .resizable()
                        .interpolation(.medium)
                        // 仅提亮预览显示画面，不修改推理像素或导出片段
                        .brightness(0.07)
                        .contrast(1.06)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: fit.width, height: fit.height)
                        .clipped()
                        .position(x: fit.midX, y: fit.midY)
                } else if let fallback = fallbackPreview {
                    Image(platformImage: fallback)
                        .resizable()
                        .brightness(0.07)
                        .contrast(1.06)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: fit.width, height: fit.height)
                        .clipped()
                        .position(x: fit.midX, y: fit.midY)
                } else {
                    VStack(spacing: 10) {
                        ProgressView()
                            .tint(.brandOrange)
                        Text(localization.t("live_vision_loading"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .frame(width: size.width, height: size.height)
                }
            }
            .frame(width: size.width, height: size.height)

            if !hasAnyImage {
                EmptyView()
            } else if let frame = activeFrame {
                LiveDetectionCanvas(
                    frame: frame,
                    fitRect: fit,
                    containerSize: size,
                    isPaused: isPaused,
                    goalFlashToken: goalFlashToken,
                    showPerson: true
                )
                .frame(width: size.width, height: size.height)
            } else if let rim = fallbackRimBox {
                legacyRimOverlay(rim: rim, fit: fit)
            }

            // 顶部 HUD 标签
            if let frame = activeFrame {
                topHUD(frame: frame, size: size)
            } else {
                topLiveBadge(timestamp: nil, showTime: false)
                    .padding(10)
            }

            // 底部阶段标签
            if let frame = activeFrame {
                stageChip(frame: frame)
                    .padding(10)
                    .frame(width: size.width, height: size.height, alignment: .bottomLeading)
            }

            // 采样锚点：向父视图上报实际视频画面在 hudSpace 的位置（用于 GOAL 起飞点）
            Color.clear
                .frame(width: max(1, fit.width), height: max(1, fit.height))
                .position(x: fit.midX, y: fit.midY)
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .named("hudSpace"))
                } action: { rect in
                    if rect.width > 1, rect.height > 1 {
                        onFrameRectChange(rect)
                    }
                }
        }
        .frame(width: size.width, height: size.height)
    }

    private func legacyRimOverlay(rim: CGRect, fit: CGRect) -> some View {
        let rect = AspectFit.pixelRect(normalized: rim, in: fit)
        return RoundedRectangle(cornerRadius: 4)
            .stroke(Color.neonGreen, lineWidth: 2.5)
            .background(Color.neonGreen.opacity(0.16))
            .shadow(color: Color.neonGreen.opacity(0.65), radius: 8)
            .frame(width: max(18, rect.width), height: max(14, rect.height))
            .position(x: rect.midX, y: rect.midY)
            .allowsHitTesting(false)
    }

    // MARK: - HUD 药丸

    private func topHUD(frame: LivePreviewFrame, size: CGSize) -> some View {
        HStack(alignment: .top, spacing: 8) {
            topLiveBadge(timestamp: frame.timestamp, showTime: true)
            Spacer(minLength: 4)
            legendView(maxWidth: max(0, size.width * 0.62))
        }
        .padding(10)
        .frame(width: size.width, alignment: .leading)
    }

    private func topLiveBadge(timestamp: TimeInterval?, showTime: Bool) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(isPaused ? Color.secondary : Color.brandRed)
                .frame(width: 6, height: 6)
                .shadow(color: (isPaused ? Color.clear : Color.brandRed).opacity(0.8), radius: 4)
            Text(isPaused ? localization.t("live_vision_paused") : localization.t("live_vision_live"))
                .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                .foregroundColor(.white)
            if showTime, let timestamp {
                Text(formatTimestamp(timestamp))
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.88))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.62))
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8))
    }

    private func legendView(maxWidth: CGFloat) -> some View {
        HStack(spacing: 7) {
            legendItem(color: .brandOrange, text: localization.t("live_vision_class_ball"))
            legendItem(color: .neonGreen, text: localization.t("live_vision_class_rim"))
            legendItem(color: hoopTeal, text: localization.t("live_vision_class_hoop"))
            legendItem(color: .neonBlue, text: localization.t("live_vision_class_person"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.55))
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
        .frame(maxWidth: maxWidth, alignment: .trailing)
    }

    private func legendItem(color: Color, text: String) -> some View {
        HStack(spacing: 3) {
            Circle()
                .fill(color)
                .frame(width: 5.5, height: 5.5)
            Text(text)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundColor(.white.opacity(0.92))
                .lineLimit(1)
        }
    }

    private func stageOrDefault(_ frame: LivePreviewFrame) -> GoalTrackingStage {
        frame.isCalibrated ? frame.stage : .calibrating
    }

    private func stageChip(frame: LivePreviewFrame) -> some View {
        let stage = stageOrDefault(frame)
        let info = stageInfo(stage: stage, frame: frame)
        return HStack(spacing: 6) {
            Circle()
                .fill(info.color)
                .frame(width: 6, height: 6)
                .shadow(color: info.color.opacity(0.85), radius: 4)
            Text(info.text)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundColor(.white)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4.5)
        .background(Color.black.opacity(0.66))
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(info.color.opacity(0.55), lineWidth: 1))
    }

    private func stageInfo(stage: GoalTrackingStage, frame: LivePreviewFrame) -> (text: String, color: Color) {
        switch stage {
        case .calibrating:
            if let progress = frame.calibrationProgress {
                let percent = Int((progress * 100).rounded())
                return (localization.t("live_vision_stage_calibrating_progress", percent), .brandOrange)
            }
            return (localization.t("live_vision_stage_calibrating"), .brandOrange)
        case .tracking:
            return (localization.t("live_vision_stage_tracking"), .neonBlue)
        case .rimEntry:
            return (localization.t("live_vision_stage_rim_entry"), .neonGreen)
        case .netPass:
            return (localization.t("live_vision_stage_net_pass"), hoopTeal)
        case .confirmed:
            return (localization.t("live_vision_stage_goal"), .brandOrange)
        }
    }

    private func formatTimestamp(_ timestamp: TimeInterval) -> String {
        let safe = timestamp.isFinite ? max(0, timestamp) : 0
        let tenths = (safe * 10).rounded(.down) / 10
        let minutes = Int(tenths) / 60
        let seconds = tenths - Double(minutes * 60)
        return String(format: "%02d:%04.1f", minutes, seconds)
    }
}

// MARK: - GOAL 帧边框白闪

private struct GoalFlashBorder: View {
    let token: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt: Date?

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || startedAt == nil)) { timeline in
            let alpha = flashAlpha(at: timeline.date)
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(alpha), lineWidth: 2.6)
                .shadow(color: Color.white.opacity(alpha * 0.7), radius: 12)
                .allowsHitTesting(false)
        }
        .onChange(of: token) { _, _ in
            guard !reduceMotion else { return }
            startedAt = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.98) {
                startedAt = nil
            }
        }
    }

    private func flashAlpha(at date: Date) -> Double {
        guard !reduceMotion, let startedAt else { return 0 }
        let elapsed = date.timeIntervalSince(startedAt)
        guard elapsed >= 0, elapsed < 0.96 else { return 0 }
        if elapsed < 0.08 {
            return (elapsed / 0.08) * 0.92
        }
        let progress = min(1, (elapsed - 0.08) / 0.88)
        return pow(1 - progress, 2.2) * 0.92
    }
}
