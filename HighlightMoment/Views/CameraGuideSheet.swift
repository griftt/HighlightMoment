//
//  CameraGuideSheet.swift
//  HighlightMoment
//
//  深色科技线框风：最佳机位与进球识别原理指南（纯矢量 + 原生双语排版）
//

import SwiftUI

struct CameraGuideSheet: View {
    @EnvironmentObject var localization: LocalizationManager
    let onDismiss: () -> Void

    @State private var selectedPage: Int = 0

    private var isCN: Bool { localization.isChinese }

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            Divider()
                .background(Color.white.opacity(0.08))

            Group {
                switch selectedPage {
                case 0:
                    cameraSetupPage
                case 1:
                    freeAnglePage
                default:
                    detectionLogicPage
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(20)
            .animation(.easeInOut(duration: 0.2), value: selectedPage)

            Divider()
                .background(Color.white.opacity(0.08))

            footerBar
        }
        .frame(width: 750, height: 625)
        .background(
            ZStack {
                Color.darkBg
                RadialGradient(
                    colors: [Color.brandOrange.opacity(0.06), Color.clear],
                    center: .top,
                    startRadius: 20,
                    endRadius: 360
                )
            }
        )
        .cornerRadius(20)
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.65), radius: 30, y: 12)
    }

    // MARK: - 顶栏

    private var headerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.brandOrange.opacity(0.16))
                        .frame(width: 30, height: 30)
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.brandOrange)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(isCN ? "拍摄与识别指南" : "Camera & Detection Guide")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                    Text(isCN ? "固定机位 + 清晰篮筐，识别率最高" : "Fixed mount + clear rim for best accuracy")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            Picker("", selection: $selectedPage) {
                Text(isCN ? "最佳机位" : "Camera Setup").tag(0)
                Text(isCN ? "自由机位" : "Free Angle").tag(1)
                Text(isCN ? "识别原理" : "Detection Logic").tag(2)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 320)

            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundColor(.secondary.opacity(0.85))
            }
            .buttonStyle(.plain)
            .padding(.leading, 4)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(Color.black.opacity(0.28))
    }

    // MARK: - 底栏

    private var footerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 12))
                    .foregroundColor(.neonGreen)
                Text(localization.t("dashboard_local_privacy"))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button(action: onDismiss) {
                Text(localization.t("guide_got_it"))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 22)
                    .frame(height: 36)
                    .background(
                        LinearGradient(
                            colors: [.brandOrange, .brandRed],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .cornerRadius(9)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color.black.opacity(0.26))
    }

    // MARK: - Tab 1: 最佳机位

    private var cameraSetupPage: some View {
        VStack(spacing: 16) {
            // 上方：双联矢量示意图（左：2.5D 安装位置，右：16:9 理想取景 HUD）
            HStack(spacing: 14) {
                diagramCard(
                    step: "01",
                    title: isCN ? "篮下立柱机位" : "Hoop Pole Mount",
                    subtitle: isCN ? "固定在篮下立柱中轴，朝向半场并让广角上沿拍到篮筐" : "Mount centered on hoop pole, facing court with rim in upper view"
                ) {
                    IsometricMountDiagram(isCN: isCN)
                }

                diagramCard(
                    step: "02",
                    title: isCN ? "理想取景画面" : "Ideal Framing",
                    subtitle: isCN ? "篮筐完整位于画面顶部居中，半场投篮区清晰入画" : "Rim fully visible at top-center with full half-court in frame"
                ) {
                    ViewfinderFramingDiagram(isCN: isCN)
                }
            }
            .frame(maxHeight: .infinity)

            // 下方：3 列「推荐 vs 避免」极简对比
            HStack(spacing: 12) {
                doDontCard(
                    title: isCN ? "拍全篮筐" : "Full Rim in View",
                    good: isCN ? "调整仰角让篮筐完整居中偏上" : "Tilt slightly up so full rim sits top-center",
                    bad: isCN ? "镜头偏低切掉篮筐，或仅拍到篮网" : "Too low, cutting off rim or net only"
                )

                doDontCard(
                    title: isCN ? "立柱固定" : "Pole Stability",
                    good: isCN ? "磁吸或绑带稳固固定在篮下立柱" : "Magnet or strap firmly on hoop pole",
                    bad: isCN ? "手持跟拍、松动晃动或偏离中轴" : "Handheld panning, loose mount, or off-center"
                )

                doDontCard(
                    title: isCN ? "视野与光线" : "Clarity & Light",
                    good: isCN ? "超广角兼顾篮筐与半场，光线均匀" : "Wide FOV covers rim + half-court evenly",
                    bad: isCN ? "焦段过窄拍不全、或顶灯严重过曝" : "Narrow FOV or harsh overhead glare"
                )
            }
        }
    }

    // MARK: - Tab 2: 自由机位

    private var freeAnglePage: some View {
        FreeAngleGuidePage(isCN: isCN)
    }

    // MARK: - Tab 3: 识别原理

    private var detectionLogicPage: some View {
        VStack(spacing: 16) {
            HStack(spacing: 14) {
                diagramCard(
                    step: "✓",
                    accent: .neonGreen,
                    title: isCN ? "有效进球判定" : "Valid Made Shot",
                    subtitle: isCN ? "球自上而下入框，并在 0.9s 内垂直穿出网底漏斗区" : "Ball enters rim from above and exits net funnel within 0.9s"
                ) {
                    GoalTrajectoryDiagram(isValid: true, isCN: isCN)
                }

                diagramCard(
                    step: "✕",
                    accent: Color(red: 1.0, green: 0.36, blue: 0.36),
                    title: isCN ? "自动过滤误判" : "Auto-Filtered Misses",
                    subtitle: isCN ? "砸铁横向弹出、筐底顶网及远处干扰球均自动忽略" : "Rim-out bounces, bottom hits, and distant balls are ignored"
                ) {
                    GoalTrajectoryDiagram(isValid: false, isCN: isCN)
                }
            }
            .frame(maxHeight: .infinity)

            // 下方：高光切片时间轴 HUD
            highlightTimelineCard
        }
    }

    // MARK: - 通用卡片容器

    private func diagramCard<Content: View>(
        step: String,
        accent: Color = .brandOrange,
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(step)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(accent.opacity(0.16))
                    .cornerRadius(5)

                Text(title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)

                Spacer()
            }

            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(red: 0.06, green: 0.07, blue: 0.09))
                .cornerRadius(12)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                )

            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(Color.white.opacity(0.035))
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func doDontCard(title: String, good: String, bad: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white.opacity(0.9))

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundColor(.neonGreen)
                    .padding(.top, 1)
                Text(good)
                    .font(.system(size: 11.5))
                    .foregroundColor(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundColor(Color(red: 1.0, green: 0.38, blue: 0.38))
                    .padding(.top, 1)
                Text(bad)
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.white.opacity(0.035))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private var highlightTimelineCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "scissors")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.brandOrange)
                    Text(isCN ? "自动高光切片时间轴" : "Auto Highlight Clip Window")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                }

                Spacer()

                HStack(spacing: 8) {
                    techPill(isCN ? "开局 30 帧自动锁筐" : "30-Frame Auto Rim Lock", color: .neonGreen)
                    techPill(isCN ? "每 60s 静默防偏移" : "60s Drift Guard", color: .white.opacity(0.75))
                }
            }

            // 时间轴可视化轨道
            GeometryReader { geo in
                let w = geo.size.width
                let splitX = w * 0.66
                let barY: CGFloat = 20

                ZStack(alignment: .topLeading) {
                    // 底部刻度线
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: barY))
                        p.addLine(to: CGPoint(x: w, y: barY))
                    }
                    .stroke(Color.white.opacity(0.12), lineWidth: 2)

                    // 前段轨道 (-4.0s -> 0.0s)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(
                            LinearGradient(
                                colors: [Color.brandOrange.opacity(0.25), Color.brandOrange.opacity(0.75)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(0, splitX - 4), height: 10)
                        .offset(x: 0, y: barY - 5)

                    // 后段轨道 (0.0s -> +2.0s)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(
                            LinearGradient(
                                colors: [Color.neonGreen.opacity(0.75), Color.neonGreen.opacity(0.25)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(0, w - splitX - 4), height: 10)
                        .offset(x: splitX + 4, y: barY - 5)

                    // 0.0s 进球锚点
                    ZStack {
                        Circle()
                            .fill(Color.brandOrange.opacity(0.28))
                            .frame(width: 24, height: 24)
                        Circle()
                            .fill(Color.brandOrange)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                    }
                    .position(x: splitX, y: barY)

                    // 端点标签
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("-4.0s")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundColor(.brandOrange)
                            Text(isCN ? "回溯起跳与出手" : "Lead-in & Shot")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }

                        Spacer()

                        VStack(alignment: .center, spacing: 2) {
                            Text("0.0s · GOAL")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundColor(.white)
                            Text(isCN ? "穿网判定点" : "Made Moment")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }
                        .offset(x: w * 0.16)

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            Text("+2.0s")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundColor(.neonGreen)
                            Text(isCN ? "保留落地庆祝" : "Follow-through")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }
                    }
                    .offset(y: 34)
                }
            }
            .frame(height: 68)
        }
        .padding(14)
        .background(Color.white.opacity(0.035))
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func techPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12))
            .cornerRadius(5)
    }
}

// MARK: - 矢量图 1：2.5D 等轴测磁吸机位示意图

private struct IsometricMountDiagram: View {
    let isCN: Bool

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let w = size.width
                let h = size.height

                // 1. 细微科技点阵底纹
                let step: CGFloat = 18
                for x in stride(from: step, to: w, by: step) {
                    for y in stride(from: step, to: h, by: step) {
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: x, y: y, width: 1.2, height: 1.2)),
                            with: .color(.white.opacity(0.07))
                        )
                    }
                }

                // 2. 地面半场参考线（2.5D 透视）
                var floorPath = Path()
                floorPath.move(to: CGPoint(x: w * 0.12, y: h * 0.84))
                floorPath.addLine(to: CGPoint(x: w * 0.90, y: h * 0.84))
                ctx.stroke(floorPath, with: .color(.white.opacity(0.14)), lineWidth: 1)

                // 3. 相机位于篮下主立柱上，超广角视锥向上包住前上方篮筐、向下覆盖半场
                let poleX = w * 0.18
                let camCenter = CGPoint(x: poleX + 8, y: h * 0.56)
                var cone = Path()
                cone.move(to: CGPoint(x: camCenter.x + 6, y: camCenter.y - 2))
                // 上沿：斜向上掠过前上方篮筐顶部，确保完整拍到篮筐
                cone.addLine(to: CGPoint(x: w * 0.58, y: h * 0.10))
                cone.addLine(to: CGPoint(x: w * 0.92, y: h * 0.10))
                cone.addLine(to: CGPoint(x: w * 0.92, y: h * 0.84))
                // 下沿：向前下方覆盖半场地面
                cone.addLine(to: CGPoint(x: w * 0.42, y: h * 0.84))
                cone.closeSubpath()

                ctx.fill(
                    cone,
                    with: .linearGradient(
                        Gradient(colors: [
                            Color.brandOrange.opacity(0.24),
                            Color.brandOrange.opacity(0.08),
                            Color.brandOrange.opacity(0.02)
                        ]),
                        startPoint: camCenter,
                        endPoint: CGPoint(x: w * 0.90, y: h * 0.52)
                    )
                )

                // 上沿用绿色虚线强调“必须拍到篮筐”
                var upperRay = Path()
                upperRay.move(to: CGPoint(x: camCenter.x + 6, y: camCenter.y - 3))
                upperRay.addLine(to: CGPoint(x: w * 0.58, y: h * 0.10))
                ctx.stroke(
                    upperRay,
                    with: .color(Color.neonGreen.opacity(0.8)),
                    style: StrokeStyle(lineWidth: 1.3, dash: [4, 3])
                )

                var lowerRay = Path()
                lowerRay.move(to: CGPoint(x: camCenter.x + 6, y: camCenter.y + 4))
                lowerRay.addLine(to: CGPoint(x: w * 0.42, y: h * 0.84))
                ctx.stroke(
                    lowerRay,
                    with: .color(Color.brandOrange.opacity(0.55)),
                    style: StrokeStyle(lineWidth: 1.1, dash: [4, 4])
                )

                // 4. 篮球架主立柱与伸臂（立柱加粗突出）
                var mainPole = Path()
                mainPole.move(to: CGPoint(x: poleX, y: h * 0.84))
                mainPole.addLine(to: CGPoint(x: poleX, y: h * 0.24))
                ctx.stroke(mainPole, with: .color(.white.opacity(0.5)), style: StrokeStyle(lineWidth: 5, lineCap: .round))

                var arm = Path()
                arm.move(to: CGPoint(x: poleX, y: h * 0.25))
                arm.addLine(to: CGPoint(x: w * 0.36, y: h * 0.25))
                // 斜撑
                arm.move(to: CGPoint(x: poleX, y: h * 0.36))
                arm.addLine(to: CGPoint(x: w * 0.34, y: h * 0.29))
                ctx.stroke(arm, with: .color(.white.opacity(0.32)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))

                // 5. 2.5D 透视透明篮板（位于立柱前上方）
                let boardTL = CGPoint(x: w * 0.34, y: h * 0.15)
                let boardTR = CGPoint(x: w * 0.44, y: h * 0.20)
                let boardBR = CGPoint(x: w * 0.44, y: h * 0.39)
                let boardBL = CGPoint(x: w * 0.34, y: h * 0.34)

                var board = Path()
                board.move(to: boardTL)
                board.addLine(to: boardTR)
                board.addLine(to: boardBR)
                board.addLine(to: boardBL)
                board.closeSubpath()

                ctx.fill(board, with: .color(.white.opacity(0.06)))
                ctx.stroke(board, with: .color(.white.opacity(0.78)), lineWidth: 1.6)

                // 6. 篮筐（亮橙色椭圆）+ 绿色高亮圈标出“进入视野”
                let rimRect = CGRect(x: w * 0.41, y: h * 0.31, width: w * 0.11, height: h * 0.036)
                var net = Path()
                net.move(to: CGPoint(x: rimRect.minX + 3, y: rimRect.midY))
                net.addLine(to: CGPoint(x: rimRect.minX + 9, y: rimRect.maxY + 20))
                net.addLine(to: CGPoint(x: rimRect.maxX - 9, y: rimRect.maxY + 20))
                net.addLine(to: CGPoint(x: rimRect.maxX - 3, y: rimRect.midY))
                ctx.stroke(net, with: .color(.white.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))

                // 篮筐处绿色锁框提示
                let rimHighlight = rimRect.insetBy(dx: -6, dy: -6)
                ctx.stroke(
                    Path(roundedRect: CGRect(x: rimHighlight.minX, y: rimHighlight.minY, width: rimHighlight.width, height: rimHighlight.height + 16), cornerRadius: 5),
                    with: .color(Color.neonGreen.opacity(0.75)),
                    lineWidth: 1.2
                )
                ctx.stroke(Path(ellipseIn: rimRect), with: .color(.brandOrange), lineWidth: 2.4)

                // 7. 立柱上的相机（高亮焦点 + 光环）
                ctx.fill(
                    Path(ellipseIn: CGRect(x: camCenter.x - 16, y: camCenter.y - 16, width: 32, height: 32)),
                    with: .color(Color.brandOrange.opacity(0.18))
                )
                ctx.stroke(
                    Path(ellipseIn: CGRect(x: camCenter.x - 13, y: camCenter.y - 13, width: 26, height: 26)),
                    with: .color(Color.brandOrange.opacity(0.6)),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 2])
                )

                let camBody = CGRect(x: camCenter.x - 7, y: camCenter.y - 6, width: 15, height: 12)
                ctx.fill(Path(roundedRect: camBody, cornerRadius: 3), with: .color(.brandOrange))
                ctx.stroke(Path(roundedRect: camBody, cornerRadius: 3), with: .color(.white.opacity(0.9)), lineWidth: 1)
                ctx.fill(
                    Path(ellipseIn: CGRect(x: camCenter.x + 2, y: camCenter.y - 2.5, width: 5, height: 5)),
                    with: .color(Color(red: 0.08, green: 0.09, blue: 0.12))
                )

                // 8. 远端极简球员轮廓示意（比例尺）
                let playerX = w * 0.77
                let floorY = h * 0.84
                ctx.stroke(
                    Path(ellipseIn: CGRect(x: playerX - 4.5, y: floorY - 38, width: 9, height: 9)),
                    with: .color(.white.opacity(0.5)),
                    lineWidth: 1.4
                )
                var body = Path()
                body.move(to: CGPoint(x: playerX, y: floorY - 29))
                body.addLine(to: CGPoint(x: playerX, y: floorY - 12))
                body.move(to: CGPoint(x: playerX, y: floorY - 12))
                body.addLine(to: CGPoint(x: playerX - 5, y: floorY))
                body.move(to: CGPoint(x: playerX, y: floorY - 12))
                body.addLine(to: CGPoint(x: playerX + 5, y: floorY))
                ctx.stroke(body, with: .color(.white.opacity(0.45)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
            }

            // 轻量 HUD 标签叠加
            VStack {
                HStack {
                    Spacer()
                    Text(isCN ? "视野上沿须含篮筐" : "RIM IN UPPER FOV")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(.neonGreen.opacity(0.95))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.neonGreen.opacity(0.14))
                        .cornerRadius(4)
                }
                Spacer()
                HStack {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color.brandOrange)
                            .frame(width: 6, height: 6)
                        Text(isCN ? "篮下立柱固定位" : "Hoop Pole Mount")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.white.opacity(0.85))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.55))
                    .cornerRadius(6)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.brandOrange.opacity(0.4), lineWidth: 0.8)
                    )
                    Spacer()
                }
            }
            .padding(10)
        }
    }
}

// MARK: - 矢量图 2：16:9 理想取景画面 HUD（基于真实 3D 球场投影的篮下第一人称视角）

private struct ViewfinderFramingDiagram: View {
    let isCN: Bool

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let w = size.width
                let h = size.height
                let pad: CGFloat = 12
                let frame = CGRect(x: pad, y: pad, width: w - pad * 2, height: h - pad * 2)
                let horizonY = frame.minY + frame.height * 0.46
                let focal = frame.width * 0.52
                let camY: CGFloat = 2.15
                let camZ: CGFloat = -0.35

                // 3D 针孔相机透视投影（FIBA 标准球场单位：米）
                func project(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CGPoint {
                    let dz = max(0.2, z - camZ)
                    let u = frame.midX + (x / dz) * focal
                    let v = horizonY - ((y - camY) / dz) * focal
                    return CGPoint(x: u, y: v)
                }

                // 在取景框内绘制真实 3D 球场与室内球馆空间
                ctx.drawLayer { layer in
                    layer.clip(to: Path(roundedRect: frame, cornerRadius: 8))

                    // 1. 球馆地面微弱渐变底色
                    let floorRect = CGRect(x: frame.minX, y: horizonY, width: frame.width, height: frame.maxY - horizonY)
                    layer.fill(
                        Path(floorRect),
                        with: .linearGradient(
                            Gradient(colors: [
                                Color.white.opacity(0.02),
                                Color.brandOrange.opacity(0.055),
                                Color.brandOrange.opacity(0.09)
                            ]),
                            startPoint: CGPoint(x: frame.midX, y: horizonY),
                            endPoint: CGPoint(x: frame.midX, y: frame.maxY)
                        )
                    )

                    // 2. 室内球馆两侧墙面 & 顶棚透视线（强化第一人称纵深）
                    var gymLines = Path()
                    let zNear: CGFloat = 1.6
                    let zFar: CGFloat = 28.0
                    for side in [-1.0, 1.0] as [CGFloat] {
                        let xWall = side * 9.5
                        // 墙脚线
                        gymLines.move(to: project(xWall, 0, zNear))
                        gymLines.addLine(to: project(xWall, 0, zFar))
                        // 顶棚边线
                        gymLines.move(to: project(xWall, 7.0, zNear))
                        gymLines.addLine(to: project(xWall, 7.0, zFar))
                    }
                    // 远端后墙地脚线
                    gymLines.move(to: project(-9.5, 0, zFar))
                    gymLines.addLine(to: project(9.5, 0, zFar))
                    layer.stroke(gymLines, with: .color(.white.opacity(0.08)), lineWidth: 0.9)

                    // 3. 木地板纵向透视纹理线
                    var planks = Path()
                    for gx in stride(from: -6.0 as CGFloat, through: 6.0, by: 1.5) {
                        planks.move(to: project(gx, 0, 1.5))
                        planks.addLine(to: project(gx, 0, 28.0))
                    }
                    layer.stroke(planks, with: .color(.white.opacity(0.035)), lineWidth: 0.7)

                    // 4. 球场边线（x = ±7.5m）与中线（z = 14m）
                    var courtBounds = Path()
                    courtBounds.move(to: project(-7.5, 0, 1.5))
                    courtBounds.addLine(to: project(-7.5, 0, 28.0))
                    courtBounds.move(to: project(7.5, 0, 1.5))
                    courtBounds.addLine(to: project(7.5, 0, 28.0))
                    // 中线
                    courtBounds.move(to: project(-7.5, 0, 14.0))
                    courtBounds.addLine(to: project(7.5, 0, 14.0))
                    layer.stroke(courtBounds, with: .color(.white.opacity(0.22)), lineWidth: 1.1)

                    // 中圈（中心 z = 14m，半径 1.8m）
                    var centerCircle = Path()
                    let circleSteps = 32
                    for i in 0...circleSteps {
                        let angle = CGFloat(i) / CGFloat(circleSteps) * .pi * 2
                        let pt = project(cos(angle) * 1.8, 0, 14.0 + sin(angle) * 1.8)
                        if i == 0 { centerCircle.move(to: pt) } else { centerCircle.addLine(to: pt) }
                    }
                    layer.stroke(centerCircle, with: .color(.white.opacity(0.20)), lineWidth: 1.0)

                    // 远端对面迷你篮架剪影（z = 27.5m，增强空间参照）
                    let farBoardTL = project(-0.9, 3.9, 27.5)
                    let farBoardBR = project(0.9, 2.9, 27.5)
                    let farBoardRect = CGRect(
                        x: farBoardTL.x,
                        y: farBoardTL.y,
                        width: farBoardBR.x - farBoardTL.x,
                        height: farBoardBR.y - farBoardTL.y
                    )
                    layer.stroke(Path(farBoardRect), with: .color(.white.opacity(0.18)), lineWidth: 0.9)
                    var farPole = Path()
                    farPole.move(to: project(0, 2.9, 27.8))
                    farPole.addLine(to: project(0, 0, 27.8))
                    layer.stroke(farPole, with: .color(.white.opacity(0.15)), lineWidth: 1.0)

                    // 5. 三秒区 / 油漆区（x = ±2.45m, z = 1.6m -> 5.8m）+ 淡蓝色块区分
                    var paint = Path()
                    paint.move(to: project(-2.45, 0, 1.4))
                    paint.addLine(to: project(-2.45, 0, 5.8))
                    paint.addLine(to: project(2.45, 0, 5.8))
                    paint.addLine(to: project(2.45, 0, 1.4))
                    paint.closeSubpath()
                    layer.fill(paint, with: .color(Color.neonBlue.opacity(0.10)))
                    layer.stroke(paint, with: .color(.white.opacity(0.32)), lineWidth: 1.2)

                    // 罚球线两侧抢篮板卡位短线
                    var hashMarks = Path()
                    for hz in [2.75, 3.6, 4.45] as [CGFloat] {
                        hashMarks.move(to: project(-2.45, 0, hz))
                        hashMarks.addLine(to: project(-2.65, 0, hz))
                        hashMarks.move(to: project(2.45, 0, hz))
                        hashMarks.addLine(to: project(2.65, 0, hz))
                    }
                    layer.stroke(hashMarks, with: .color(.white.opacity(0.28)), lineWidth: 1.0)

                    // 5.5 合理冲撞区（篮下无撞人半圆：圆心在篮筐正下方，半径 1.25m）
                    let rimCenterZ: CGFloat = 1.575
                    let restrictedR: CGFloat = 1.25
                    var restrictedArea = Path()
                    let restrictedSteps = 30
                    for i in 0...restrictedSteps {
                        let t = CGFloat(i) / CGFloat(restrictedSteps)
                        let ang = .pi * t // 0..π，向球场方向张开
                        let px = cos(ang) * restrictedR
                        let pz = rimCenterZ + sin(ang) * restrictedR
                        let pt = project(px, 0, pz)
                        if i == 0 { restrictedArea.move(to: pt) } else { restrictedArea.addLine(to: pt) }
                    }

                    // 半圆内淡色块 + 高亮弧线
                    var restrictedFill = restrictedArea
                    restrictedFill.addLine(to: project(-restrictedR, 0, rimCenterZ))
                    restrictedFill.closeSubpath()
                    layer.fill(restrictedFill, with: .color(Color.brandOrange.opacity(0.09)))
                    layer.stroke(restrictedArea, with: .color(.brandOrange.opacity(0.8)), lineWidth: 1.5)

                    // 6. 罚球圈（中心 z = 5.8m，半径 1.8m：远半圆实线，近半圆虚线）
                    var ftOuter = Path()
                    var ftInner = Path()
                    for i in 0...24 {
                        let aOuter = CGFloat(i) / 24.0 * .pi // 0..pi -> sin >= 0 -> 更远处
                        let ptO = project(cos(aOuter) * 1.8, 0, 5.8 + sin(aOuter) * 1.8)
                        if i == 0 { ftOuter.move(to: ptO) } else { ftOuter.addLine(to: ptO) }

                        let aInner = -CGFloat(i) / 24.0 * .pi // 近处虚线半圆
                        let ptI = project(cos(aInner) * 1.8, 0, 5.8 + sin(aInner) * 1.8)
                        if i == 0 { ftInner.move(to: ptI) } else { ftInner.addLine(to: ptI) }
                    }
                    layer.stroke(ftOuter, with: .color(.white.opacity(0.30)), lineWidth: 1.1)
                    layer.stroke(ftInner, with: .color(.white.opacity(0.22)), style: StrokeStyle(lineWidth: 1.0, dash: [3, 3]))

                    // 7. 标准三分线（以篮筐 z=1.575m 为圆心、半径 6.75m，完美包住三秒区和罚球圈）
                    var threePt = Path()
                    let hoopZ: CGFloat = 1.575
                    let threeR: CGFloat = 6.75
                    // 左底角直线 -> 圆弧 -> 右底角直线
                    let cornerAngle = asin((2.99 - hoopZ) / threeR)
                    threePt.move(to: project(-6.6, 0, 1.5))
                    let arcSteps = 44
                    for i in 0...arcSteps {
                        let t = CGFloat(i) / CGFloat(arcSteps)
                        // 从左侧 (pi - cornerAngle) 扫到右侧 (cornerAngle)
                        let ang = (.pi - cornerAngle) - t * (.pi - 2 * cornerAngle)
                        let px = cos(ang) * threeR
                        let pz = hoopZ + sin(ang) * threeR
                        threePt.addLine(to: project(px, 0, pz))
                    }
                    threePt.addLine(to: project(6.6, 0, 1.5))
                    layer.stroke(threePt, with: .color(.brandOrange.opacity(0.65)), lineWidth: 1.5)

                    // 中心轴极淡参考虚线
                    var centerAxis = Path()
                    centerAxis.move(to: CGPoint(x: frame.midX, y: frame.minY + 6))
                    centerAxis.addLine(to: CGPoint(x: frame.midX, y: frame.maxY - 6))
                    layer.stroke(centerAxis, with: .color(.white.opacity(0.06)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                }

                // 8. 顶部居中：露出小半截透明篮板（自然贴顶边裁切）+ 篮筐连接座 + 橙色篮筐 + 交叉篮网
                ctx.drawLayer { topLayer in
                    topLayer.clip(to: Path(roundedRect: frame, cornerRadius: 8))

                    let boardTopY = frame.minY - 2
                    let boardBottomY = frame.minY + 10

                    // 透明玻璃篮板：仅露出下沿一小截（贴顶自然裁切）
                    var backboard = Path()
                    backboard.move(to: CGPoint(x: frame.midX - 52, y: boardTopY))
                    backboard.addLine(to: CGPoint(x: frame.midX + 52, y: boardTopY))
                    backboard.addLine(to: CGPoint(x: frame.midX + 48, y: boardBottomY))
                    backboard.addLine(to: CGPoint(x: frame.midX - 48, y: boardBottomY))
                    backboard.closeSubpath()
                    topLayer.fill(
                        backboard,
                        with: .linearGradient(
                            Gradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.04)]),
                            startPoint: CGPoint(x: frame.midX, y: boardTopY),
                            endPoint: CGPoint(x: frame.midX, y: boardBottomY)
                        )
                    )
                    topLayer.stroke(backboard, with: .color(.white.opacity(0.38)), lineWidth: 1.1)

                    // 篮板底部加厚防撞底边（这一截最关键的下沿）
                    var bottomPad = Path()
                    bottomPad.move(to: CGPoint(x: frame.midX - 48, y: boardBottomY))
                    bottomPad.addLine(to: CGPoint(x: frame.midX + 48, y: boardBottomY))
                    topLayer.stroke(bottomPad, with: .color(.white.opacity(0.75)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))

                    // 篮筐连接支架小底座
                    let bracket = CGRect(x: frame.midX - 7, y: boardBottomY - 4, width: 14, height: 5)
                    topLayer.fill(Path(roundedRect: bracket, cornerRadius: 1.5), with: .color(Color.brandOrange.opacity(0.85)))
                }

                let rimW: CGFloat = 34
                let rimY = frame.minY + 11
                let rimRect = CGRect(x: frame.midX - rimW / 2, y: rimY, width: rimW, height: 10)
                // 精致交叉篮网
                var net = Path()
                let netBottomY = rimRect.maxY + 17
                net.move(to: CGPoint(x: rimRect.minX + 2, y: rimRect.midY))
                net.addLine(to: CGPoint(x: rimRect.minX + 8, y: netBottomY))
                net.addLine(to: CGPoint(x: rimRect.maxX - 8, y: netBottomY))
                net.addLine(to: CGPoint(x: rimRect.maxX - 2, y: rimRect.midY))
                // 交叉网线
                net.move(to: CGPoint(x: rimRect.minX + 8, y: rimRect.maxY))
                net.addLine(to: CGPoint(x: rimRect.midX + 4, y: netBottomY))
                net.move(to: CGPoint(x: rimRect.maxX - 8, y: rimRect.maxY))
                net.addLine(to: CGPoint(x: rimRect.midX - 4, y: netBottomY))
                ctx.stroke(net, with: .color(.white.opacity(0.45)), lineWidth: 0.9)

                ctx.stroke(Path(ellipseIn: rimRect), with: .color(.brandOrange), lineWidth: 2.3)

                // 9. AI 锁定绿框（与检测页真实绿色锁定框完全呼应，紧贴篮板下沿起框）
                let lockBox = CGRect(x: frame.midX - 27, y: rimY - 1, width: 54, height: 34)
                ctx.fill(Path(roundedRect: lockBox, cornerRadius: 5), with: .color(Color.neonGreen.opacity(0.10)))
                ctx.stroke(Path(roundedRect: lockBox, cornerRadius: 5), with: .color(.neonGreen), lineWidth: 1.6)

                // 10. 四角取景器 L 型角标
                let cornerLen: CGFloat = 12
                var corners = Path()
                corners.move(to: CGPoint(x: frame.minX, y: frame.minY + cornerLen))
                corners.addLine(to: CGPoint(x: frame.minX, y: frame.minY))
                corners.addLine(to: CGPoint(x: frame.minX + cornerLen, y: frame.minY))
                corners.move(to: CGPoint(x: frame.maxX - cornerLen, y: frame.minY))
                corners.addLine(to: CGPoint(x: frame.maxX, y: frame.minY))
                corners.addLine(to: CGPoint(x: frame.maxX, y: frame.minY + cornerLen))
                corners.move(to: CGPoint(x: frame.minX, y: frame.maxY - cornerLen))
                corners.addLine(to: CGPoint(x: frame.minX, y: frame.maxY))
                corners.addLine(to: CGPoint(x: frame.minX + cornerLen, y: frame.maxY))
                corners.move(to: CGPoint(x: frame.maxX - cornerLen, y: frame.maxY))
                corners.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY))
                corners.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY - cornerLen))
                ctx.stroke(corners, with: .color(.white.opacity(0.45)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            }

            // 取景器顶部和底部 HUD 文本
            VStack {
                HStack {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 5, height: 5)
                        Text("16:9")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundColor(.white.opacity(0.75))
                    }
                    Spacer()
                    Text(isCN ? "已锁筐" : "RIM LOCKED")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundColor(.neonGreen)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.neonGreen.opacity(0.14))
                        .cornerRadius(4)
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)

                Spacer()

                HStack(spacing: 8) {
                    // 合理冲撞区图例
                    HStack(spacing: 4) {
                        Capsule()
                            .fill(Color.brandOrange.opacity(0.8))
                            .frame(width: 12, height: 1.6)
                        Text(isCN ? "合理冲撞区" : "Restricted Area")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.65))
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.45))
                    .cornerRadius(4)

                    Spacer()

                    Text(isCN ? "篮下向外 · 半场全景" : "UNDER-RIM VIEW · HALF COURT")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(.white.opacity(0.55))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.45))
                        .cornerRadius(4)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            }
        }
    }
}

// MARK: - 矢量图 3：进球 vs 误判轨迹对比

private struct GoalTrajectoryDiagram: View {
    let isValid: Bool
    let isCN: Bool

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let w = size.width
                let h = size.height

                // 1. 居中线框篮板
                let boardRect = CGRect(x: w * 0.28, y: h * 0.16, width: w * 0.44, height: h * 0.34)
                ctx.fill(Path(roundedRect: boardRect, cornerRadius: 3), with: .color(.white.opacity(0.04)))
                ctx.stroke(Path(roundedRect: boardRect, cornerRadius: 3), with: .color(.white.opacity(0.45)), lineWidth: 1.4)

                // 2. 篮筐横杠 + 漏斗判定区
                let rimY = boardRect.maxY - 6
                let rimLeft = w * 0.40
                let rimRight = w * 0.60

                var funnel = Path()
                funnel.move(to: CGPoint(x: rimLeft + 2, y: rimY))
                funnel.addLine(to: CGPoint(x: rimLeft + 10, y: rimY + 46))
                funnel.addLine(to: CGPoint(x: rimRight - 10, y: rimY + 46))
                funnel.addLine(to: CGPoint(x: rimRight - 2, y: rimY))
                funnel.closeSubpath()

                let funnelColor: Color = isValid ? .neonGreen : Color(red: 1.0, green: 0.36, blue: 0.36)
                ctx.fill(funnel, with: .color(funnelColor.opacity(0.08)))
                ctx.stroke(funnel, with: .color(funnelColor.opacity(0.55)), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))

                // 篮筐橙色横线
                var rim = Path()
                rim.move(to: CGPoint(x: rimLeft, y: rimY))
                rim.addLine(to: CGPoint(x: rimRight, y: rimY))
                ctx.stroke(rim, with: .color(.brandOrange), style: StrokeStyle(lineWidth: 3, lineCap: .round))

                if isValid {
                    // 轨迹 A：空心穿网（绿）
                    var swish = Path()
                    swish.move(to: CGPoint(x: w * 0.18, y: h * 0.28))
                    swish.addQuadCurve(
                        to: CGPoint(x: w * 0.50, y: rimY + 6),
                        control: CGPoint(x: w * 0.36, y: h * 0.04)
                    )
                    swish.addLine(to: CGPoint(x: w * 0.50, y: rimY + 58))
                    ctx.stroke(swish, with: .color(.neonGreen), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))

                    // 轨迹 B：擦框滚入（橙）
                    var bounce = Path()
                    bounce.move(to: CGPoint(x: w * 0.82, y: h * 0.32))
                    bounce.addQuadCurve(
                        to: CGPoint(x: rimRight - 4, y: rimY - 2),
                        control: CGPoint(x: w * 0.72, y: h * 0.12)
                    )
                    bounce.addQuadCurve(
                        to: CGPoint(x: w * 0.52, y: rimY + 52),
                        control: CGPoint(x: w * 0.54, y: rimY + 10)
                    )
                    ctx.stroke(bounce, with: .color(.brandOrange.opacity(0.85)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, dash: [4, 3]))

                    // 穿出球体标记
                    let ballRect = CGRect(x: w * 0.50 - 7, y: rimY + 50, width: 14, height: 14)
                    ctx.fill(Path(ellipseIn: ballRect), with: .color(.neonGreen))
                    ctx.stroke(Path(ellipseIn: ballRect), with: .color(.white), lineWidth: 1.2)
                } else {
                    let red = Color(red: 1.0, green: 0.36, blue: 0.36)

                    // 轨迹 A：砸铁横弹飞走
                    var miss = Path()
                    miss.move(to: CGPoint(x: w * 0.20, y: h * 0.30))
                    miss.addQuadCurve(
                        to: CGPoint(x: rimLeft + 3, y: rimY - 2),
                        control: CGPoint(x: w * 0.32, y: h * 0.08)
                    )
                    miss.addQuadCurve(
                        to: CGPoint(x: w * 0.16, y: rimY + 42),
                        control: CGPoint(x: w * 0.24, y: rimY - 4)
                    )
                    ctx.stroke(miss, with: .color(red), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 3]))

                    // 轨迹 B：筐底自下而上顶网
                    var bottomHit = Path()
                    bottomHit.move(to: CGPoint(x: w * 0.70, y: rimY + 62))
                    bottomHit.addLine(to: CGPoint(x: w * 0.54, y: rimY + 12))
                    ctx.stroke(bottomHit, with: .color(red.opacity(0.75)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, dash: [3, 3]))

                    // 干扰球
                    let distractor = CGRect(x: w * 0.80, y: h * 0.42, width: 12, height: 12)
                    ctx.stroke(Path(ellipseIn: distractor), with: .color(.white.opacity(0.35)), style: StrokeStyle(lineWidth: 1.2, dash: [2, 2]))
                }
            }

            VStack {
                Spacer()
                HStack(spacing: 8) {
                    if isValid {
                        legendDot(color: .neonGreen, text: isCN ? "空心穿网" : "Swish")
                        legendDot(color: .brandOrange, text: isCN ? "擦框滚入" : "Rim-in")
                    } else {
                        legendDot(color: Color(red: 1.0, green: 0.36, blue: 0.36), text: isCN ? "砸铁 / 顶网" : "Miss / Bottom")
                        legendDot(color: .white.opacity(0.45), text: isCN ? "远处干扰球" : "Distant Ball")
                    }
                }
                .padding(.bottom, 10)
            }
        }
    }

    private func legendDot(color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 10.5))
                .foregroundColor(.white.opacity(0.75))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.black.opacity(0.45))
        .cornerRadius(5)
    }
}
