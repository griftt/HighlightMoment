//
//  AmbientMatrixRippleBackground.swift
//  HighlightMoment
//
//  安静的暗黑主题橙字符矩阵背景 + 点击页面纯字符水波涟漪
//

import SwiftUI

struct MatrixRipple: Identifiable {
    let id = UUID()
    let origin: CGPoint
    let createdAt: TimeInterval
}

struct AmbientMatrixRippleBackground: View {
    @ObservedObject private var theme = ThemeManager.shared
    let ripples: [MatrixRipple]
    var isDropTargeted: Bool = false
    /// 首页开启：在左右两侧字符矩阵中隐约浮现乔丹（#23 飞人扣篮）与科比（#24 后仰跳投）字符剪影
    var showLegendSilhouettes: Bool = false

    private static let alphabet: [Character] = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
    private static let cellWidth: CGFloat = 9.5
    private static let cellHeight: CGFloat = 13.0
    static let rippleDuration: TimeInterval = 1.65
    private static let rippleMaxRadius: CGFloat = 520

    /// 左侧：乔丹经典 Jumpman 飞人扣篮剪影（按字符宽高比精确采样，@ 高亮 / # 核心 / + 柔边）+ 底部 23（34 × 36）
    private static let jordanMask: [[Double]] = parseMask([
        "..................................",
        "..................................",
        "..................................",
        "...................+@@+...........",
        "...................@@@#...........",
        "...................+@#............",
        "...................+#.............",
        "...................@#.............",
        "..................+@+.............",
        "...............+..#@..............",
        "..............@@@+@+..............",
        "..............@@@@@+..............",
        ".............+@@@@@...............",
        "............#@@@@@@...............",
        "...........+@#@@@@@#..............",
        "..........+@#.+@@@@#..............",
        ".........+@+..+@@@@+..............",
        ".......+#@+..+@@@@@@..............",
        "........+++.#@@@@@@@#+............",
        "...........@@@@@@@@@@@@+..........",
        "........+#@@@@+...+#@@@@#+........",
        "......+@@@@+.........+#@@@#.......",
        ".....@@@#+..............+@@@+.....",
        "...#@@#...................+@@#+..+",
        "#@@@+.......................+@@@@+",
        "+#++.........................+@+..",
        "..................................",
        "..................................",
        "..................................",
        "..................................",
        "..................................",
        "............@@@@..@@@@............",
        "...............@.....@............",
        "............@@@@..@@@@............",
        "............@........@............",
        "............@@@@..@@@@............"
    ])

    /// 右侧：科比经典后仰跳投剪影（按参考图精确采样，保留球衣/护腕/球鞋明暗层次）+ 底部 24（34 × 36）
    private static let kobeMask: [[Double]] = parseMask([
        "..................+###............",
        "..................####+...........",
        "..................+###+...........",
        ".................+#+..#...........",
        "................##....##..........",
        "...............##....+#@+.........",
        "...............###..+####.........",
        "................####+####+........",
        ".................++@@#@###........",
        ".................+######+#........",
        ".................+#@@@@@#+........",
        ".................+@@@@@@++........",
        ".................+@@@@@@+.........",
        ".................#@@@@@#..........",
        ".................#@@@@@+..........",
        "................#@@@@@@...........",
        "...............#@@@@@@@+..........",
        ".............+#@@@@@@@@+..........",
        "..............#@@#+@@@@...........",
        "............+###@#+@@@#...........",
        "...........+##+.+.+@@@+...........",
        "...........##+.....+##............",
        "..........##.......+#+............",
        ".........#@........##+............",
        "........#@+........+#.............",
        ".......#@#.........#+.............",
        "........+.........+@+.............",
        ".................+@@+.............",
        "..................@#..............",
        "..................++..............",
        "..................................",
        "............@@@@..@..@............",
        "...............@..@..@............",
        "............@@@@..@@@@............",
        "............@........@............",
        "............@@@@.....@............"
    ])

    private static func parseMask(_ rows: [String]) -> [[Double]] {
        rows.map { line in
            line.map { ch in
                switch ch {
                case "@": return 1.0
                case "#": return 0.72
                case "+": return 0.38
                default: return 0.0
                }
            }
        }
    }

    private struct ActiveRipple {
        let origin: CGPoint
        let radius: CGFloat
        let fade: Double
    }

    var body: some View {
        // 仅在点击触发水波涟漪期间开启帧动画；静止时暂停 TimelineView，避免每帧重绘全屏近万个字符占满主线程 CPU。
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: ripples.isEmpty)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            Canvas(rendersAsynchronously: true) { context, size in
                drawMatrix(in: context, size: size, now: now)
            }
        }
        .ignoresSafeArea()
    }

    private func drawMatrix(in context: GraphicsContext, size: CGSize, now: TimeInterval) {
        let palette = theme.palette
        let brandColor: Color = isDropTargeted ? .neonBlue : palette.accent
        let glowColor: Color = isDropTargeted ? .neonBlue : palette.ambientGlow

        // 1. 深炭黑底 + 底部宽广主题环境辉光
        let fullRect = Path(CGRect(origin: .zero, size: size))
        context.fill(fullRect, with: .color(palette.matrixBg))
        context.fill(
            fullRect,
            with: .radialGradient(
                Gradient(colors: [
                    glowColor.opacity(isDropTargeted ? 0.20 : 0.16),
                    glowColor.opacity(0.06),
                    Color.clear
                ]),
                center: CGPoint(x: size.width * 0.50, y: size.height * 0.96),
                startRadius: 20,
                endRadius: max(size.width, size.height) * 0.78
            )
        )

        let activeRipples = buildActiveRipples(now: now)
        let resolvedTiers = buildResolvedTiers(in: context, brandColor: brandColor, palette: palette)

        let cols = Int(ceil(size.width / Self.cellWidth))
        let rows = Int(ceil(size.height / Self.cellHeight))
        let fastBucket = Int(now * 10.0)
        let slowBucket = Int(now * 1.2)
        let safeHeight = max(size.height, 1)

        // 左右两侧球星字符剪影定位（仅在两侧留白充足时展示，避免与中央卡片重叠）
        let maskRows = Self.jordanMask.count
        let maskCols = Self.jordanMask.first?.count ?? 0
        let sideMarginPx = (size.width - 660) * 0.5
        let showSilhouettes = showLegendSilhouettes && sideMarginPx >= 120 && rows >= maskRows + 2
        let silhouetteVisibility = showSilhouettes ? min(1.0, Double((sideMarginPx - 110) / 100.0)) : 0.0
        let silhouetteTopRow = max(2, (rows - maskRows) / 2 - 1)
        let leftMaskStartCol = max(1, Int((sideMarginPx * 0.5) / Self.cellWidth) - maskCols / 2)
        let rightMaskStartCol = min(cols - maskCols - 1, cols - leftMaskStartCol - maskCols)
        let silhouettePulse = 0.90 + 0.10 * sin(now * 1.35)

        for row in 0..<rows {
            let baseY = CGFloat(row) * Self.cellHeight + Self.cellHeight * 0.5
            let bottomGlow = pow(max(0.0, Double(baseY / safeHeight)), 2.1)
            let localMaskRow = row - silhouetteTopRow
            let inMaskVerticalRange = showSilhouettes && localMaskRow >= 0 && localMaskRow < maskRows

            for col in 0..<cols {
                let baseX = CGFloat(col) * Self.cellWidth + Self.cellWidth * 0.5
                let seed = (row &* 73856093) ^ (col &* 19349663)
                let phase = Double(seed & 0xFF) * 0.05
                let breathe = 0.5 + 0.5 * sin(now * 1.05 + phase)

                var energy = bottomGlow * 0.34 + breathe * 0.05

                // 左右两侧乔丹 & 科比字符剪影叠加
                var silhouetteEnergy = 0.0
                if inMaskVerticalRange {
                    let leftCol = col - leftMaskStartCol
                    if leftCol >= 0 && leftCol < maskCols {
                        let m = Self.jordanMask[localMaskRow][leftCol]
                        if m > 0 {
                            let isNumberRow = localMaskRow >= 31
                            silhouetteEnergy = m * (isNumberRow ? 0.44 : 0.46) * silhouetteVisibility * silhouettePulse
                        }
                    } else {
                        let rightCol = col - rightMaskStartCol
                        if rightCol >= 0 && rightCol < maskCols {
                            let m = Self.kobeMask[localMaskRow][rightCol]
                            if m > 0 {
                                let isNumberRow = localMaskRow >= 31
                                silhouetteEnergy = m * (isNumberRow ? 0.44 : 0.46) * silhouetteVisibility * silhouettePulse
                            }
                        }
                    }
                }
                energy += silhouetteEnergy

                // 点击页面产生的纯字符水波涟漪（原地亮起跳字，字符不晃动）
                var rippleEnergy = 0.0
                for rp in activeRipples {
                    let dx = baseX - rp.origin.x
                    let dy = baseY - rp.origin.y
                    let d = hypot(dx, dy)
                    let delta = Double(d - rp.radius)
                    let envelope = exp(-(delta * delta) / (2.0 * 44.0 * 44.0))
                    if envelope > 0.03 {
                        let osc = 0.5 + 0.5 * cos(delta * 0.14)
                        let rStrength = envelope * (0.45 + 0.55 * osc) * rp.fade
                        rippleEnergy = max(rippleEnergy, rStrength)
                    }
                }

                energy += rippleEnergy * (silhouetteEnergy > 0 ? 1.30 : 1.05)

                let tier = tierIndex(for: energy)
                let shift = rippleEnergy > 0.18 ? (fastBucket &* 5) : (slowBucket / 3)
                let charIdx = abs(seed &+ shift) % Self.alphabet.count
                context.draw(
                    resolvedTiers[tier][charIdx],
                    at: CGPoint(x: baseX, y: baseY),
                    anchor: .center
                )
            }
        }
    }

    private func buildActiveRipples(now: TimeInterval) -> [ActiveRipple] {
        ripples.compactMap { r in
            let age = now - r.createdAt
            guard age >= 0, age < Self.rippleDuration else { return nil }
            let t = age / Self.rippleDuration
            let eased = 1.0 - pow(1.0 - t, 2.2)
            let radius = CGFloat(eased) * Self.rippleMaxRadius
            let fade = pow(1.0 - t, 1.45)
            return ActiveRipple(origin: r.origin, radius: radius, fade: fade)
        }
    }

    private func buildResolvedTiers(
        in context: GraphicsContext,
        brandColor: Color,
        palette: ThemePalette
    ) -> [[GraphicsContext.ResolvedText]] {
        let font = Font.system(size: 10.5, weight: .medium, design: .monospaced)
        let tierColors: [Color] = [
            Color.white.opacity(0.055),
            brandColor.opacity(0.14),
            brandColor.opacity(0.28),
            brandColor.opacity(0.50),
            palette.accentLight.opacity(0.78),
            palette.accentPeak.opacity(0.96)
        ]
        return tierColors.map { color in
            Self.alphabet.map { ch in
                context.resolve(Text(String(ch)).font(font).foregroundColor(color))
            }
        }
    }

    private func tierIndex(for energy: Double) -> Int {
        if energy >= 0.92 { return 5 }
        if energy >= 0.64 { return 4 }
        if energy >= 0.40 { return 3 }
        if energy >= 0.22 { return 2 }
        if energy >= 0.11 { return 1 }
        return 0
    }
}
