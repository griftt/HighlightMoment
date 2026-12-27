//
//  PixelCourtPets.swift
//  HighlightMoment
//
//  像素风篮球小宠物（暖橙小怪兽 + 淡紫翘尾小猫）：
//  - 空闲态：蹲在卡片顶边眨眼、脸红、摇尾巴，点击开心起跳冒星光
//  - 识别进球态：迷你像素球场投篮循环——暖橙小怪兽运球助跑 → 起跳投篮 → 抛物线空心入网（篮网摆动+星花）→ 紫猫欢呼传球；每识别到真实新球额外触发金色庆典 +1
//  - 暂停态：原地坐下打盹 zZz，篮球安静停在脚边
//

import SwiftUI

enum PixelPetMode: Equatable {
    case idle
    case analyzing
    case paused
}

private enum BuddyPose {
    case idle
    case dribble(armDown: Bool)
    case crouch
    case shoot
    case cheer
    case sleep
}

private enum CatPose {
    case idle
    case watch
    case cheer
    case pass
    case sleep
}

struct PixelCourtPets: View {
    let mode: PixelPetMode
    var goalsCount: Int = 0
    /// 识别态下的迷你球场宽度
    var trackWidth: CGFloat = 340

    @State private var celebrateUntil: TimeInterval = 0
    @State private var lastGoalsCount: Int = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            let isCelebrating = now < celebrateUntil
            let celebrateProgress = isCelebrating
                ? max(0, min(1, 1.0 - (celebrateUntil - now) / 1.25))
                : 0.0

            Canvas { context, size in
                if mode == .analyzing {
                    drawShootingCourtScene(
                        context: &context,
                        size: size,
                        now: now,
                        isCelebrating: isCelebrating,
                        celebrateProgress: celebrateProgress
                    )
                } else {
                    drawIdleOrPausedScene(
                        context: &context,
                        size: size,
                        now: now,
                        isCelebrating: isCelebrating,
                        celebrateProgress: celebrateProgress
                    )
                }
            }
            .frame(
                width: mode == .analyzing ? trackWidth : 122,
                height: mode == .analyzing ? 64 : 44
            )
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
        celebrateUntil = Date().timeIntervalSinceReferenceDate + 1.25
    }

    // MARK: - 场景 1：首页空闲态 / 暂停打盹态

    private func drawIdleOrPausedScene(
        context: inout GraphicsContext,
        size: CGSize,
        now: TimeInterval,
        isCelebrating: Bool,
        celebrateProgress: Double
    ) {
        let px: CGFloat = 2.6
        let baselineY = size.height - 2
        let startX = max(4, (size.width - 110) / 2)

        let blinkCycle = now.truncatingRemainder(dividingBy: 3.2)
        let isBlinking = !isCelebrating && mode != .paused && blinkCycle > 3.06
        let tailWag = Int(now * (isCelebrating ? 8.0 : 2.6)) % 2 == 1

        let hopY: CGFloat
        if isCelebrating {
            hopY = abs(sin(celebrateProgress * .pi * 2.0)) * 12.0
        } else if mode == .paused {
            hopY = 0
        } else {
            hopY = CGFloat(sin(now * 2.5)) * 0.8
        }

        let buddyPose: BuddyPose = mode == .paused ? .sleep : (isCelebrating ? .cheer : .idle)
        let catPose: CatPose = mode == .paused ? .sleep : (isCelebrating ? .cheer : .idle)

        // 1. 暖橙小怪兽
        drawOrangeBuddy(
            context: &context,
            origin: CGPoint(x: startX + 2, y: baselineY - hopY),
            px: px,
            walkPhase: 0,
            pose: buddyPose,
            isBlinking: isBlinking
        )

        // 暂停态脚边放一颗安静的小篮球
        if mode == .paused {
            drawPixelBasketball(
                context: &context,
                origin: CGPoint(x: startX + 47, y: baselineY - 1),
                px: 2.1
            )
        }

        // 2. 淡紫小猫
        let catHop = isCelebrating ? abs(sin((celebrateProgress + 0.12) * .pi * 2.0)) * 11.5 : hopY * 0.8
        drawPurpleCat(
            context: &context,
            origin: CGPoint(x: startX + 66, y: baselineY - catHop),
            px: px,
            walkPhase: 0,
            tailWag: tailWag,
            pose: catPose,
            isBlinking: isBlinking,
            facingLeft: false
        )

        // 点击欢呼星光
        if isCelebrating {
            drawSparkleBurst(
                context: &context,
                center: CGPoint(x: startX + 55, y: baselineY - 30 - CGFloat(celebrateProgress) * 10),
                progress: celebrateProgress,
                color: .brandOrange
            )
        }

        // 暂停打盹 z Z 浮字
        if mode == .paused {
            let sleepPhase = (now * 0.65).truncatingRemainder(dividingBy: 1.0)
            let zY = baselineY - 26 - CGFloat(sleepPhase) * 13
            let zAlpha = sin(sleepPhase * .pi)
            let zText = Text(sleepPhase > 0.5 ? "Z" : "z")
                .font(.system(size: sleepPhase > 0.5 ? 11 : 9, weight: .bold, design: .monospaced))
                .foregroundColor(Color.white.opacity(zAlpha * 0.72))
            context.draw(zText, at: CGPoint(x: startX + 102, y: zY), anchor: .center)
        }
    }

    // MARK: - 场景 2：识别进球态（完整像素球场投篮动画循环）

    private func drawShootingCourtScene(
        context: inout GraphicsContext,
        size: CGSize,
        now: TimeInterval,
        isCelebrating: Bool,
        celebrateProgress: Double
    ) {
        let px: CGFloat = 2.6
        let baselineY = size.height - 3

        // 4.6 秒一个完整投篮回合
        let cycleDuration = 4.6
        let phase = (now.truncatingRemainder(dividingBy: cycleDuration)) / cycleDuration

        // 布局锚点：左侧紫猫加油区，中左暖橙运球起跳区，右侧迷你像素篮筐
        let hoopX = size.width - 34
        let rimCenter = CGPoint(x: hoopX - 6, y: baselineY - 36)
        let catBaseX = max(14, size.width * 0.14)
        let dribbleStartX = catBaseX + 52
        let shootSpotX = max(dribbleStartX + 34, hoopX - 118)

        let blinkCycle = now.truncatingRemainder(dividingBy: 3.1)
        let isBlinking = !isCelebrating && blinkCycle > 2.96
        let tailWag = Int(now * 6.5) % 2 == 1
        let walkPhase = Int(now * 9.0) % 2

        // 根据阶段计算双宠姿势、位置与篮球轨迹
        var buddyX = dribbleStartX
        var buddyHop: CGFloat = 0
        var buddyPose: BuddyPose = .idle
        var buddyWalk = 0

        var catX = catBaseX
        var catHop: CGFloat = CGFloat(abs(sin(now * 4.5))) * 1.6
        var catPose: CatPose = .watch
        var catWalk = 0

        var ballPos = CGPoint(x: dribbleStartX + 36, y: baselineY - 12)
        var netSwish: Double = 0.0
        var swishSparkProgress: Double? = nil

        if phase < 0.30 {
            // 阶段 1：暖橙运球小跑上前
            let t = phase / 0.30
            let smooth = t * t * (3 - 2 * t)
            buddyX = dribbleStartX + CGFloat(smooth) * (shootSpotX - dribbleStartX)
            buddyWalk = walkPhase
            let dribbleWave = abs(sin(t * .pi * 3.0))
            buddyHop = CGFloat(walkPhase) * 1.6
            buddyPose = .dribble(armDown: dribbleWave < 0.45)

            // 紫猫小步跟进加油
            catX = catBaseX + CGFloat(smooth) * 18
            catWalk = walkPhase
            catPose = .watch

            ballPos = CGPoint(
                x: buddyX + 37,
                y: baselineY - 2 - CGFloat(dribbleWave) * 12.5
            )
        } else if phase < 0.40 {
            // 阶段 2：屈膝蓄力准备跳投
            let t = (phase - 0.30) / 0.10
            buddyX = shootSpotX
            buddyHop = -CGFloat(sin(t * .pi)) * 2.2
            buddyPose = .crouch
            catX = catBaseX + 18
            catPose = .watch

            ballPos = CGPoint(
                x: buddyX + 34,
                y: baselineY - 13 - CGFloat(t) * 6
            )
        } else if phase < 0.72 {
            // 阶段 3：起跳投篮 + 完美抛物线空心入网！
            let t = (phase - 0.40) / 0.32
            buddyX = shootSpotX
            // 起跳滞空（前半段跳起、后半段落地）
            let jumpArc = t < 0.52 ? sin((t / 0.52) * .pi) : 0.0
            buddyHop = CGFloat(jumpArc) * 13.5
            buddyPose = t < 0.65 ? .shoot : .cheer

            catX = catBaseX + 18
            catPose = t > 0.62 ? .cheer : .watch
            if t > 0.62 {
                catHop = CGFloat(abs(sin((t - 0.62) / 0.38 * .pi * 2.0))) * 7.5
            }

            // 篮球抛物线：出手点 -> 篮筐中心 -> 穿网下落
            let releasePoint = CGPoint(x: shootSpotX + 34, y: baselineY - 30)
            if t < 0.70 {
                let u = t / 0.70
                let bx = releasePoint.x + (rimCenter.x - releasePoint.x) * CGFloat(u)
                let linearY = releasePoint.y + (rimCenter.y - releasePoint.y) * CGFloat(u)
                let arcLift = sin(u * .pi) * 24.0
                ballPos = CGPoint(x: bx, y: linearY - CGFloat(arcLift))
            } else {
                // 穿网下落 + 篮网摆动 + 入网星花
                let u = (t - 0.70) / 0.30
                ballPos = CGPoint(
                    x: rimCenter.x + CGFloat(u) * 2,
                    y: rimCenter.y + CGFloat(u * u) * 33.0
                )
                netSwish = sin(u * .pi)
                swishSparkProgress = u
            }
        } else {
            // 阶段 4：进球双宠欢呼击掌 + 球弹回
            let t = (phase - 0.72) / 0.28
            let returnSmooth = t * t * (3 - 2 * t)
            buddyX = shootSpotX - CGFloat(returnSmooth) * (shootSpotX - dribbleStartX)
            catX = catBaseX + 18 - CGFloat(returnSmooth) * 18

            if t < 0.45 {
                let cheerT = t / 0.45
                buddyHop = CGFloat(abs(sin(cheerT * .pi * 2.0))) * 8.5
                catHop = CGFloat(abs(sin((cheerT + 0.15) * .pi * 2.0))) * 8.5
                buddyPose = .cheer
                catPose = .cheer
            } else {
                buddyWalk = walkPhase
                catWalk = walkPhase
                buddyPose = .idle
                catPose = .pass
            }

            // 球从篮下弹跳滚回暖橙脚边
            let bounceBack = abs(sin(t * .pi * 2.0)) * (1.0 - t) * 16.0
            let bx = rimCenter.x + (dribbleStartX + 36 - rimCenter.x) * CGFloat(t)
            ballPos = CGPoint(x: bx, y: baselineY - 2 - CGFloat(bounceBack))
        }

        // 真实识别到新进球时叠加额外高跳与金色庆祝
        if isCelebrating {
            let extraHop = CGFloat(abs(sin(celebrateProgress * .pi * 2.0))) * 10.0
            buddyHop += extraHop
            catHop += extraHop * 0.95
            buddyPose = .cheer
            catPose = .cheer
        }

        // 1. 绘制迷你像素篮筐（右侧）
        drawPixelHoop(
            context: &context,
            hoopX: hoopX,
            baselineY: baselineY,
            px: 2.4,
            netSwish: netSwish
        )

        // 2. 绘制淡紫小猫（左后方加油）
        drawPurpleCat(
            context: &context,
            origin: CGPoint(x: catX, y: baselineY - catHop),
            px: px,
            walkPhase: catWalk,
            tailWag: tailWag,
            pose: catPose,
            isBlinking: isBlinking,
            facingLeft: false
        )

        // 3. 绘制暖橙小怪兽（运球 / 跳投 / 欢呼）
        drawOrangeBuddy(
            context: &context,
            origin: CGPoint(x: buddyX, y: baselineY - buddyHop),
            px: px,
            walkPhase: buddyWalk,
            pose: buddyPose,
            isBlinking: isBlinking
        )

        // 4. 绘制像素小篮球（带微妙运动残影）
        drawPixelBasketball(
            context: &context,
            origin: CGPoint(x: ballPos.x - 5.5, y: ballPos.y),
            px: 2.2
        )

        // 5. 空心入网星花特效
        if let sparkP = swishSparkProgress {
            drawSparkleBurst(
                context: &context,
                center: CGPoint(x: rimCenter.x, y: rimCenter.y + 4),
                progress: sparkP,
                color: .brandOrange
            )
        }

        // 6. 真实识别出新进球时的 "+1" 浮字 + 金色星花
        if isCelebrating {
            let floatY = rimCenter.y - 4 - CGFloat(celebrateProgress) * 14
            let alpha = 1.0 - celebrateProgress
            let text = Text("SWISH +1")
                .font(.system(size: 10.5, weight: .black, design: .monospaced))
                .foregroundColor(Color.brandOrange.opacity(alpha))
            context.draw(text, at: CGPoint(x: (buddyX + hoopX) * 0.5, y: floatY), anchor: .center)

            drawSparkleBurst(
                context: &context,
                center: CGPoint(x: buddyX + 18, y: baselineY - 32),
                progress: celebrateProgress,
                color: Color(red: 1.0, green: 0.84, blue: 0.25)
            )
        }
    }

    // MARK: - 像素绘制基元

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

    /// 暖橙方头像素小怪兽（带红润腮红、亮晶晶眼睛、运球/起跳投篮/举手欢呼动作）
    private func drawOrangeBuddy(
        context: inout GraphicsContext,
        origin: CGPoint,
        px: CGFloat,
        walkPhase: Int,
        pose: BuddyPose,
        isBlinking: Bool
    ) {
        let bodyColor = Color(red: 0.94, green: 0.52, blue: 0.31)
        let highlight = Color(red: 1.0, green: 0.67, blue: 0.46)
        let shadowColor = Color(red: 0.78, green: 0.37, blue: 0.20)
        let cheekColor = Color(red: 1.0, green: 0.42, blue: 0.48).opacity(0.75)
        let eyeColor = Color(red: 0.13, green: 0.11, blue: 0.10)

        let bodyY = {
            if case .crouch = pose { return 1 }
            return 2
        }()

        // 主身体（更圆润可爱的 10x7 像素轮廓）
        drawPixel(&context, x: 2, y: bodyY, w: 10, h: 7, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 3, y: bodyY + 7, w: 8, h: 1, origin: origin, px: px, color: highlight)
        drawPixel(&context, x: 2, y: bodyY, w: 10, h: 1, origin: origin, px: px, color: shadowColor)

        // 小手臂姿态
        switch pose {
        case .shoot:
            // 双手举高做出标准跳投跟随手势！
            drawPixel(&context, x: 1, y: bodyY + 6, w: 2, h: 3, origin: origin, px: px, color: bodyColor)
            drawPixel(&context, x: 12, y: bodyY + 6, w: 2, h: 4, origin: origin, px: px, color: highlight)
        case .cheer:
            // 双手高举欢呼
            drawPixel(&context, x: 0, y: bodyY + 5, w: 2, h: 3, origin: origin, px: px, color: highlight)
            drawPixel(&context, x: 12, y: bodyY + 5, w: 2, h: 3, origin: origin, px: px, color: highlight)
        case .dribble(let armDown):
            // 右手上下拍球
            drawPixel(&context, x: 0, y: bodyY + 2, w: 2, h: 2, origin: origin, px: px, color: bodyColor)
            drawPixel(&context, x: 12, y: armDown ? bodyY + 1 : bodyY + 3, w: 2, h: 2, origin: origin, px: px, color: bodyColor)
        case .crouch:
            drawPixel(&context, x: 1, y: bodyY + 3, w: 2, h: 2, origin: origin, px: px, color: bodyColor)
            drawPixel(&context, x: 12, y: bodyY + 4, w: 2, h: 2, origin: origin, px: px, color: bodyColor)
        case .idle, .sleep:
            drawPixel(&context, x: 0, y: bodyY + 2, w: 2, h: 2, origin: origin, px: px, color: bodyColor)
            drawPixel(&context, x: 12, y: bodyY + 2, w: 2, h: 2, origin: origin, px: px, color: bodyColor)
        }

        // 四条小短腿
        let legA = walkPhase == 0 ? 0 : 1
        let legB = walkPhase == 0 ? 1 : 0
        let legH = (bodyY == 1) ? 1 : 2
        drawPixel(&context, x: 3, y: legA, w: 1, h: max(1, legH - legA), origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 5, y: legB, w: 1, h: max(1, legH - legB), origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 8, y: legA, w: 1, h: max(1, legH - legA), origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 10, y: legB, w: 1, h: max(1, legH - legB), origin: origin, px: px, color: bodyColor)

        // 腮红
        drawPixel(&context, x: 3, y: bodyY + 2, w: 1, h: 1, origin: origin, px: px, color: cheekColor)
        drawPixel(&context, x: 10, y: bodyY + 2, w: 1, h: 1, origin: origin, px: px, color: cheekColor)

        // 表情眼睛
        let eyeY = bodyY + 3
        switch pose {
        case .sleep:
            drawPixel(&context, x: 4, y: eyeY, w: 2, h: 1, origin: origin, px: px, color: eyeColor)
            drawPixel(&context, x: 8, y: eyeY, w: 2, h: 1, origin: origin, px: px, color: eyeColor)
        case .cheer:
            // 开心眯眼 ^ ^
            drawPixel(&context, x: 4, y: eyeY + 1, w: 2, h: 1, origin: origin, px: px, color: eyeColor)
            drawPixel(&context, x: 8, y: eyeY + 1, w: 2, h: 1, origin: origin, px: px, color: eyeColor)
            // 小微笑嘴
            drawPixel(&context, x: 6, y: bodyY + 2, w: 2, h: 1, origin: origin, px: px, color: eyeColor)
        default:
            if isBlinking {
                drawPixel(&context, x: 4, y: eyeY, w: 2, h: 1, origin: origin, px: px, color: eyeColor)
                drawPixel(&context, x: 8, y: eyeY, w: 2, h: 1, origin: origin, px: px, color: eyeColor)
            } else {
                drawPixel(&context, x: 4, y: eyeY, w: 2, h: 2, origin: origin, px: px, color: eyeColor)
                drawPixel(&context, x: 8, y: eyeY, w: 2, h: 2, origin: origin, px: px, color: eyeColor)
                // 眼睛里的白色高光点，超级有神！
                drawPixel(&context, x: 4, y: eyeY + 1, w: 1, h: 1, origin: origin, px: px, color: .white.opacity(0.9))
                drawPixel(&context, x: 8, y: eyeY + 1, w: 1, h: 1, origin: origin, px: px, color: .white.opacity(0.9))
            }
        }
    }

    /// 淡紫尖耳翘尾像素小猫（粉红耳窝 + 腮红 + 闪亮眼睛 + 欢呼举爪）
    private func drawPurpleCat(
        context: inout GraphicsContext,
        origin: CGPoint,
        px: CGFloat,
        walkPhase: Int,
        tailWag: Bool,
        pose: CatPose,
        isBlinking: Bool,
        facingLeft: Bool
    ) {
        let bodyColor = Color(red: 0.71, green: 0.62, blue: 0.89)
        let lightColor = Color(red: 0.82, green: 0.75, blue: 0.96)
        let innerEar = Color(red: 0.98, green: 0.65, blue: 0.76)
        let cheekColor = Color(red: 1.0, green: 0.56, blue: 0.70).opacity(0.70)
        let eyeColor = Color(red: 0.15, green: 0.13, blue: 0.15)

        // 主身体
        drawPixel(&context, x: 1, y: 2, w: 10, h: 6, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 1, y: 7, w: 10, h: 1, origin: origin, px: px, color: lightColor)

        // 一对尖尖猫耳 + 粉红内耳
        drawPixel(&context, x: 1, y: 8, w: 3, h: 1, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 1, y: 9, w: 2, h: 1, origin: origin, px: px, color: lightColor)
        drawPixel(&context, x: 2, y: 8, w: 1, h: 1, origin: origin, px: px, color: innerEar)

        drawPixel(&context, x: 8, y: 8, w: 3, h: 1, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 9, y: 9, w: 2, h: 1, origin: origin, px: px, color: lightColor)
        drawPixel(&context, x: 9, y: 8, w: 1, h: 1, origin: origin, px: px, color: innerEar)

        // 翘起的尾巴（欢呼时甩得更欢）
        let tailTipX = tailWag ? 13 : 12
        drawPixel(&context, x: 11, y: 3, w: 2, h: 1, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 12, y: 4, w: 1, h: 2, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: tailTipX, y: 6, w: 1, h: 1, origin: origin, px: px, color: lightColor)

        // 欢呼时举起小爪子
        if case .cheer = pose {
            drawPixel(&context, x: 0, y: 6, w: 1, h: 2, origin: origin, px: px, color: lightColor)
            drawPixel(&context, x: 11, y: 6, w: 1, h: 2, origin: origin, px: px, color: lightColor)
        } else if case .pass = pose {
            drawPixel(&context, x: 11, y: 4, w: 2, h: 2, origin: origin, px: px, color: lightColor)
        }

        // 四条小腿
        let legA = walkPhase == 0 ? 0 : 1
        let legB = walkPhase == 0 ? 1 : 0
        drawPixel(&context, x: 2, y: legA, w: 1, h: 2 - legA, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 4, y: legB, w: 1, h: 2 - legB, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 7, y: legA, w: 1, h: 2 - legA, origin: origin, px: px, color: bodyColor)
        drawPixel(&context, x: 9, y: legB, w: 1, h: 2 - legB, origin: origin, px: px, color: bodyColor)

        // 腮红
        drawPixel(&context, x: 2, y: 3, w: 1, h: 1, origin: origin, px: px, color: cheekColor)
        drawPixel(&context, x: 9, y: 3, w: 1, h: 1, origin: origin, px: px, color: cheekColor)

        // 表情眼睛
        let eyeShift = facingLeft ? -1 : 0
        switch pose {
        case .sleep:
            drawPixel(&context, x: 3 + eyeShift, y: 4, w: 2, h: 1, origin: origin, px: px, color: eyeColor)
            drawPixel(&context, x: 7 + eyeShift, y: 4, w: 2, h: 1, origin: origin, px: px, color: eyeColor)
        case .cheer:
            drawPixel(&context, x: 3 + eyeShift, y: 5, w: 2, h: 1, origin: origin, px: px, color: eyeColor)
            drawPixel(&context, x: 7 + eyeShift, y: 5, w: 2, h: 1, origin: origin, px: px, color: eyeColor)
            drawPixel(&context, x: 5 + eyeShift, y: 3, w: 2, h: 1, origin: origin, px: px, color: innerEar)
        default:
            if isBlinking {
                drawPixel(&context, x: 3 + eyeShift, y: 4, w: 2, h: 1, origin: origin, px: px, color: eyeColor)
                drawPixel(&context, x: 7 + eyeShift, y: 4, w: 2, h: 1, origin: origin, px: px, color: eyeColor)
            } else {
                drawPixel(&context, x: 3 + eyeShift, y: 4, w: 2, h: 2, origin: origin, px: px, color: eyeColor)
                drawPixel(&context, x: 7 + eyeShift, y: 4, w: 2, h: 2, origin: origin, px: px, color: eyeColor)
                drawPixel(&context, x: 3 + eyeShift, y: 5, w: 1, h: 1, origin: origin, px: px, color: .white.opacity(0.9))
                drawPixel(&context, x: 7 + eyeShift, y: 5, w: 1, h: 1, origin: origin, px: px, color: .white.opacity(0.9))
            }
        }
    }

    /// 右侧迷你像素篮筐（含立柱、篮板、主题橙篮圈、会摆动的白篮网）
    private func drawPixelHoop(
        context: inout GraphicsContext,
        hoopX: CGFloat,
        baselineY: CGFloat,
        px: CGFloat,
        netSwish: Double
    ) {
        let origin = CGPoint(x: hoopX, y: baselineY)
        let poleColor = Color.white.opacity(0.26)
        let boardColor = Color.white.opacity(0.82)
        let rimColor = Color.brandOrange
        let netColor = Color.white.opacity(0.68)

        // 底座与立柱
        drawPixel(&context, x: 2, y: 0, w: 5, h: 1, origin: origin, px: px, color: poleColor)
        drawPixel(&context, x: 4, y: 1, w: 1, h: 16, origin: origin, px: px, color: poleColor)
        // 篮板支架与玻璃篮板
        drawPixel(&context, x: 2, y: 16, w: 2, h: 1, origin: origin, px: px, color: poleColor)
        drawPixel(&context, x: 1, y: 14, w: 1, h: 7, origin: origin, px: px, color: boardColor)
        drawPixel(&context, x: 0, y: 15, w: 1, h: 5, origin: origin, px: px, color: Color.white.opacity(0.28))

        // 篮圈
        drawPixel(&context, x: -5, y: 15, w: 6, h: 1, origin: origin, px: px, color: rimColor)

        // 篮网（穿网时向右微摆并张开）
        let sway = netSwish > 0.25 ? 1 : 0
        drawPixel(&context, x: -4, y: 14, w: 1, h: 1, origin: origin, px: px, color: netColor)
        drawPixel(&context, x: -2, y: 14, w: 1, h: 1, origin: origin, px: px, color: netColor)
        drawPixel(&context, x: -1, y: 14, w: 1, h: 1, origin: origin, px: px, color: netColor)

        drawPixel(&context, x: -4 + sway, y: 13, w: 1, h: 1, origin: origin, px: px, color: netColor.opacity(0.85))
        drawPixel(&context, x: -2 + sway, y: 13, w: 1, h: 1, origin: origin, px: px, color: netColor.opacity(0.85))

        drawPixel(&context, x: -3 + sway, y: 12, w: 2, h: 1, origin: origin, px: px, color: netColor.opacity(0.65))
    }

    /// 迷你像素小篮球
    private func drawPixelBasketball(context: inout GraphicsContext, origin: CGPoint, px: CGFloat) {
        let orange = Color.brandOrange
        let highlight = Color.brandOrangeLight
        let seam = Color(red: 0.35, green: 0.16, blue: 0.04)
        drawPixel(&context, x: 1, y: 0, w: 3, h: 5, origin: origin, px: px, color: orange)
        drawPixel(&context, x: 0, y: 1, w: 5, h: 3, origin: origin, px: px, color: orange)
        drawPixel(&context, x: 1, y: 3, w: 1, h: 1, origin: origin, px: px, color: highlight)
        drawPixel(&context, x: 2, y: 0, w: 1, h: 5, origin: origin, px: px, color: seam)
        drawPixel(&context, x: 0, y: 2, w: 5, h: 1, origin: origin, px: px, color: seam)
    }

    /// 进球 / 点击时的像素星花粒子爆发
    private func drawSparkleBurst(
        context: inout GraphicsContext,
        center: CGPoint,
        progress: Double,
        color: Color
    ) {
        let alpha = max(0, 1.0 - progress)
        let radius = CGFloat(6.0 + progress * 16.0)
        let angles: [Double] = [0.2, 1.3, 2.5, 3.8, 5.1]
        for (idx, angle) in angles.enumerated() {
            let r = radius * (idx.isMultiple(of: 2) ? 1.0 : 0.72)
            let x = center.x + CGFloat(cos(angle)) * r
            let y = center.y + CGFloat(sin(angle)) * r
            let s: CGFloat = idx.isMultiple(of: 2) ? 3.0 : 2.2
            let particleColor = idx.isMultiple(of: 2) ? color.opacity(alpha) : Color.white.opacity(alpha * 0.9)
            context.fill(Path(CGRect(x: x - s / 2, y: y - s / 2, width: s, height: s)), with: .color(particleColor))
        }
    }
}
