//
//  DualThumbTimeRangeSlider.swift
//  HighlightMoment
//
//  单条双向时间范围滑块（最短间隔约束 + 零重叠外置手柄 + 中段平移）
//

import SwiftUI

struct DualThumbTimeRangeSlider: View {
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
                Capsule()
                    .fill(Color.white.opacity(0.1))
                    .frame(height: trackHeight)
                    .overlay(
                        Capsule()
                            .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
                    )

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

                handleView(color: .neonGreen, isActive: activeMode == .start)
                    .position(x: startX - handleWidth / 2, y: midY)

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
