//
//  CoachMarkBubble.swift
//  HighlightMoment
//
//  深色玻璃风格气泡卡片 + 指向目标区域的三角箭头
//

import SwiftUI

struct CoachMarkBubble: View {
    @EnvironmentObject var localization: LocalizationManager
    @ObservedObject private var theme = ThemeManager.shared

    let step: CoachMarkStep
    let progressText: String
    let isLastStep: Bool
    let placement: CoachMarkPlacement
    let arrowOffset: CGFloat
    let onSkip: () -> Void
    let onNext: () -> Void

    static let defaultWidth: CGFloat = 312
    private let cornerRadius: CGFloat = 16
    private let arrowLength: CGFloat = 8
    private let arrowWidth: CGFloat = 16

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.brandOrange.opacity(0.16))
                        .frame(width: 28, height: 28)
                    Image(systemName: step.icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.brandOrange)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(localization.t(step.titleKey))
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(localization.t(step.messageKey))
                        .font(.system(size: 12.5))
                        .foregroundColor(.white.opacity(0.76))
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                Text(progressText)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.white.opacity(0.45))

                Spacer()

                if !isLastStep {
                    Button(action: onSkip) {
                        Text(localization.t("coach_btn_skip"))
                    }
                    .buttonStyle(.app(.ghost, size: .compact))
                }

                Button(action: onNext) {
                    Text(localization.t(isLastStep ? "coach_btn_done" : "coach_btn_next"))
                }
                .buttonStyle(.app(.primary, size: .compact))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
        .frame(width: Self.defaultWidth, alignment: .leading)
        .background(bubbleBackground)
        .overlay(bubbleStroke)
        .overlay(alignment: arrowAlignment) {
            arrowView
        }
        .shadow(color: .black.opacity(0.55), radius: 24, x: 0, y: 12)
    }

    private var bubbleBackground: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.panelBg.opacity(0.96),
                            Color(red: 0.06, green: 0.07, blue: 0.10).opacity(0.94)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.ultraThinMaterial)
                .opacity(0.35)
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    RadialGradient(
                        colors: [Color.brandOrange.opacity(0.09), Color.clear],
                        center: .topLeading,
                        startRadius: 4,
                        endRadius: 210
                    )
                )
        }
    }

    private var bubbleStroke: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.24),
                        Color.brandOrange.opacity(0.22),
                        Color.white.opacity(0.07)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1
            )
    }

    private var arrowAlignment: Alignment {
        switch placement {
        case .bottom, .auto: return .top
        case .top: return .bottom
        case .trailing: return .leading
        case .leading: return .trailing
        }
    }

    @ViewBuilder
    private var arrowView: some View {
        let direction = placement.opposite
        let triangle = CoachMarkArrowTriangle(direction: direction)
        let border = CoachMarkArrowBorder(direction: direction)
        switch placement {
        case .bottom, .auto:
            triangle
                .fill(Color.panelBg.opacity(0.96))
                .overlay(border.stroke(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round)))
                .frame(width: arrowWidth, height: arrowLength)
                .offset(x: arrowOffset, y: -arrowLength + 1)
        case .top:
            triangle
                .fill(Color(red: 0.06, green: 0.07, blue: 0.10).opacity(0.94))
                .overlay(border.stroke(Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round)))
                .frame(width: arrowWidth, height: arrowLength)
                .offset(x: arrowOffset, y: arrowLength - 1)
        case .trailing:
            triangle
                .fill(Color.panelBg.opacity(0.96))
                .overlay(border.stroke(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round)))
                .frame(width: arrowLength, height: arrowWidth)
                .offset(x: -arrowLength + 1, y: arrowOffset)
        case .leading:
            triangle
                .fill(Color.panelBg.opacity(0.96))
                .overlay(border.stroke(Color.white.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round)))
                .frame(width: arrowLength, height: arrowWidth)
                .offset(x: arrowLength - 1, y: arrowOffset)
        }
    }
}

/// 仅绘制箭头两条斜边，不画贴合气泡主体的底边，避免接缝线
private struct CoachMarkArrowBorder: Shape {
    let direction: CoachMarkPlacement

    func path(in rect: CGRect) -> Path {
        var path = Path()
        switch direction {
        case .top, .auto:
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        case .bottom:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        case .leading:
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        case .trailing:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        }
        return path
    }
}

/// 指向指定方向的小三角（direction 为箭头尖端朝向）
private struct CoachMarkArrowTriangle: Shape {
    let direction: CoachMarkPlacement

    func path(in rect: CGRect) -> Path {
        var path = Path()
        switch direction {
        case .top, .auto:
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        case .bottom:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        case .leading:
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        case .trailing:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        }
        path.closeSubpath()
        return path
    }
}
