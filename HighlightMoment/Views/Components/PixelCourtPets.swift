//
//  PixelCourtPets.swift
//  HighlightMoment
//
//  像素风篮球小宠物（暖橙小怪兽 + 淡紫翘尾小猫）：
//  - 空闲态：蹲在卡片顶边眨眼、摇尾，点击开心原地起跳
//  - 识别进球态：迈着像素小碎步在顶边巡逻 + 拍着像素小篮球，每进一球欢呼起跳 +1
//  - 暂停态：原地坐下打盹 zZz
//

import SwiftUI

enum PixelPetMode: Equatable {
    case idle
    case analyzing
    case paused
}

struct PixelCourtPets: View {
    let mode: PixelPetMode
    var goalsCount: Int = 0
    /// 识别态下的横向巡逻宽度
    var trackWidth: CGFloat = 180

    @State private var celebrateUntil: TimeInterval = 0
    @State private var lastGoalsCount: Int = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            let isCelebrating = now < celebrateUntil
            let celebrateProgress = isCelebrating
                ? max(0, min(1, 1.0 - (celebrateUntil - now) / 1.1))
                : 0.0

            Canvas { context, size in
                let px: CGFloat = 2.6
                let baselineY = size.height - 2

                // 计算水平巡逻偏移（仅 analyzing 且非暂停时来回小跑）
                let patrolSpan = max(0, size.width - 116)
                let patrolOffset: CGFloat
                let facingLeft: Bool
                if mode == .analyzing && patrolSpan > 4 {
                    let cycle = (now * 0.24).truncatingRemainder(dividingBy: 2.0)
                    let t = cycle <= 1.0 ? cycle : (2.0 - cycle)
                    // 平滑折返
                    let smooth = t * t * (3 - 2 * t)
                    patrolOffset = CGFloat(smooth) * patrolSpan
                    facingLeft = cycle > 1.0
                } else {
                    patrolOffset = max(0, (size.width - 108) / 2)
                    facingLeft = false
                }

                // 步态帧与跳跃高度
                let walkPhase = mode == .analyzing ? Int(now * 8.0) % 2 : 0
                let hopY: CGFloat
                if isCelebrating {
                    hopY = abs(sin(celebrateProgress * .pi * 2.0)) * 12.0
                } else if mode == .analyzing {
                    hopY = CGFloat(walkPhase) * 1.8
                } else {
                    hopY = CGFloat(sin(now * 2.4)) * 0.6
                }

                // 眨眼（每 3.4 秒眨一下）
                let blinkCycle = now.truncatingRemainder(dividingBy: 3.4)
                let isBlinking = !isCelebrating && mode != .paused && blinkCycle > 3.24

                // 1. 暖橙小怪兽（左）
                let orangeOrigin = CGPoint(x: patrolOffset + 6, y: baselineY - hopY)
                drawOrangeBuddy(
                    context: &context,
                    origin: orangeOrigin,
                    px: px,
                    walkPhase: walkPhase,
                    isBlinking: isBlinking,
                    isSleeping: mode == .paused,
                    isCelebrating: isCelebrating
                )

                // 2. 识别中：中间弹跳的像素小篮球
                if mode == .analyzing || isCelebrating {
                    let bounce = abs(sin(now * 6.2)) * 11.0
                    let ballOrigin = CGPoint(x: patrolOffset + 50, y: baselineY - 2 - bounce)
                    drawPixelBasketball(context: &context, origin: ballOrigin, px: 2.2)
                }

                // 3. 淡紫翘尾小猫（右）
                let catOrigin = CGPoint(x: patrolOffset + 64, y: baselineY - (isCelebrating ? hopY * 1.08 : hopY))
                let tailWag = Int(now * (mode == .analyzing ? 6.0 : 2.2)) % 2 == 1
                drawPurpleCat(
                    context: &context,
                    origin: catOrigin,
                    px: px,
                    walkPhase: walkPhase,
                    tailWag: tailWag,
                    isBlinking: isBlinking,
                    isSleeping: mode == .paused,
                    isCelebrating: isCelebrating,
                    facingLeft: facingLeft
                )

                // 4. 进球欢呼 "+1" 浮字
                if isCelebrating {
                    let floatY = baselineY - 34 - CGFloat(celebrateProgress) * 14
                    let alpha = 1.0 - celebrateProgress
                    let text = Text("+1")
                        .font(.system(size: 11, weight: .black, design: .monospaced))
                        .foregroundColor(Color.brandOrange.opacity(alpha))
                    context.draw(text, at: CGPoint(x: patrolOffset + 54, y: floatY), anchor: .center)
                }

                // 5. 暂停打盹 "z" 浮字
                if mode == .paused {
                    let sleepPhase = (now * 0.7).truncatingRemainder(dividingBy: 1.0)
                    let zY = baselineY - 28 - CGFloat(sleepPhase) * 12
                    let zAlpha = sin(sleepPhase * .pi)
                    let zText = Text("z")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(Color.white.opacity(zAlpha * 0.65))
                    context.draw(zText, at: CGPoint(x: patrolOffset + 96, y: zY), anchor: .center)
                }
            }
            .frame(width: mode == .analyzing ? trackWidth : 114, height: 42)
            .contentShape(Rectangle())
            .onTapGesture {
                triggerCelebration()
            }
        }
        .onAppear {
            lastGoalsCount = goalsCount
        }
        .onChange(of: goalsCount) { _, newValue in
            if newValue > lastGoalsCount {
                triggerCelebration()
            }
            lastGoalsCount = newValue
        }
    }

    private func triggerCelebration() {
        celebrateUntil = Date().timeIntervalSinceReferenceDate + 1.1
    }

    // MARK: - 像素绘制

    private func drawPixel(
        _ context: inout GraphicsContext,
        x: Int,
        y: Int,
        w: Int = 1,
        h: Int = 1,
        origin: CGPoint,
        px: CGFloat,
        color: Color
    ) {
        let rect = CGRect(
            x: origin.x + CGFloat(x) * px,
            y: origin.y - CGFloat(y + h) * px,
            width: CGFloat(w) * px,
            height: CGFloat(h) * px
        )
        context.fill(Path(rect), with: .color(color))
    }

    /// 暖橙方头像素小怪兽（还原参考图左侧角色）
    private func drawOrangeBuddy(
        context: inout GraphicsContext,
        origin: CGPoint,
        px: CGFloat,
        walkPhase: Int,
        isBlinking: Bool,
        isSleeping: Bool,
        isCelebrating: Bool
    ) {
        let bodyColor = Color(red: 0.90, green: 0.52, blue: 0.34)
        let highlight = Color(red: 0.96, green: 0.63, blue: 0.45)
        let eyeColor = Color(red: 0.14, green: 0.12, blue: 0.11)

        // 主身体 (x: 2..11, y: 2..9)
        drawPixel(&context, x: 2, y: 2, w: 10, h: 7, origin: origin, px: px, color: bodyColor)
        // 顶部一行柔和像素高光
        drawPixel(&context, x: 2, y: 8, w: 10, h: 1, origin: origin, px: px, color: highlight)

        // 两侧小短手（欢呼时举高！）
        let armY = isCelebrating ? 5 : 3
        drawPixel(&context, x: 0, y: armY, w: 2, h: 2, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 12, y: armY, w: 2, h: 2, origin: origin, px: px, color: bodyColor)

        // 四条小短腿（迈步交替）
        let legA = walkPhase == 0 ? 0 : 1
        let legB = walkPhase == 0 ? 1 : 0
        drawPixel(&context, x: 3, y: legA, w: 1, h: 2 - legA, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 5, y: legB, w: 1, h: 2 - legB, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 8, y: legA, w: 1, h: 2 - legA, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 10, y: legB, w: 1, h: 2 - legB, origin: origin, px: px, color: bodyColor)

        // 眼睛
        if isSleeping || isBlinking {
            drawPixel(&context, x: 4, y: 5, w: 2, h: 1, origin: origin, px: px, color: eyeColor)
            drawPixel(&context, x: 8, y: 5, w: 2, h: 1, origin: origin, px: px, color: eyeColor)
        } else if isCelebrating {
            drawPixel(&context, x: 4, y: 6, w: 1, h: 1, origin: origin, px: px, color: eyeColor)
            drawPixel(&context, x: 9, y: 6, w: 1, h: 1, origin: origin, px: px, color: eyeColor)
        } else {
            drawPixel(&context, x: 4, y: 5, w: 1, h: 2, origin: origin, px: px, color: eyeColor)
            drawPixel(&context, x: 9, y: 5, w: 1, h: 2, origin: origin, px: px, color: eyeColor)
        }
    }

    /// 淡紫尖耳翘尾像素小猫（还原参考图右侧角色）
    private func drawPurpleCat(
        context: inout GraphicsContext,
        origin: CGPoint,
        px: CGFloat,
        walkPhase: Int,
        tailWag: Bool,
        isBlinking: Bool,
        isSleeping: Bool,
        isCelebrating: Bool,
        facingLeft: Bool
    ) {
        let bodyColor = Color(red: 0.69, green: 0.61, blue: 0.85)
        let lightColor = Color(red: 0.78, green: 0.71, blue: 0.92)
        let eyeColor = Color(red: 0.16, green: 0.14, blue: 0.13)

        // 主身体
        drawPixel(&context, x: 1, y: 2, w: 10, h: 6, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 1, y: 7, w: 10, h: 1, origin: origin, px: px, color: lightColor)

        // 一对尖尖猫耳
        drawPixel(&context, x: 1, y: 8, w: 2, h: 1, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 1, y: 9, w: 1, h: 1, origin: origin, px: px, color: lightColor)
        drawPixel(&context, x: 9, y: 8, w: 2, h: 1, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 10, y: 9, w: 1, h: 1, origin: origin, px: px, color: lightColor)

        // 翘起的像素尾巴（会摇摆）
        let tailTipX = tailWag ? 13 : 12
        drawPixel(&context, x: 11, y: 3, w: 2, h: 1, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 12, y: 4, w: 1, h: 2, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: tailTipX, y: 6, w: 1, h: 1, origin: origin, px: px, color: lightColor)

        // 四条小腿（交替迈步）
        let legA = walkPhase == 0 ? 0 : 1
        let legB = walkPhase == 0 ? 1 : 0
        drawPixel(&context, x: 2, y: legA, w: 1, h: 2 - legA, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 4, y: legB, w: 1, h: 2 - legB, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 7, y: legA, w: 1, h: 2 - legA, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 9, y: legB, w: 1, h: 2 - legB, origin: origin, px: px, color: bodyColor)

        // 眼睛（小幅跟随朝向）
        let eyeShift = facingLeft ? -1 : 0
        if isSleeping || isBlinking {
            drawPixel(&context, x: 3 + eyeShift, y: 4, w: 2, h: 1, origin: origin, px: px, color: eyeColor)
            drawPixel(&context, x: 7 + eyeShift, y: 4, w: 2, h: 1, origin: origin, px: px, color: eyeColor)
        } else if isCelebrating {
            drawPixel(&context, x: 3 + eyeShift, y: 5, w: 1, h: 1, origin: origin, px: px, color: eyeColor)
            drawPixel(&context, x: 8 + eyeShift, y: 5, w: 1, h: 1, origin: origin, px: px, color: eyeColor)
        } else {
            drawPixel(&context, x: 3 + eyeShift, y: 4, w: 1, h: 2, origin: origin, px: px, color: eyeColor)
            drawPixel(&context, x: 8 + eyeShift, y: 4, w: 1, h: 2, origin: origin, px: px, color: eyeColor)
        }
    }

    /// 迷你像素小篮球
    private func drawPixelBasketball(context: inout GraphicsContext, origin: CGPoint, px: CGFloat) {
        let orange = Color.brandOrange
        let seam = Color(red: 0.35, green: 0.16, blue: 0.04)
        drawPixel(&context, x: 1, y: 0, w: 3, h: 5, origin: origin, px: px, color: orange)
        drawPixel(&context, x: 0, y: 1, w: 5, h: 3, origin: origin, px: px, color: orange)
        drawPixel(&context, x: 2, y: 0, w: 1, h: 5, origin: origin, px: px, color: seam)
        drawPixel(&context, x: 0, y: 2, w: 5, h: 1, origin: origin, px: px, color: seam)
    }
}
