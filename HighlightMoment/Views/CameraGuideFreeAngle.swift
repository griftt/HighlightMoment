//
//  CameraGuideFreeAngle.swift
//  HighlightMoment
//
//  拍摄指南 · 自由机位页：任意固定角度 + 手动框选篮筐也能识别
//

import SwiftUI

struct FreeAngleGuidePage: View {
    let isCN: Bool

    var body: some View {
        VStack(spacing: 16) {
            diagramCard

            HStack(spacing: 12) {
                stepCard(
                    number: "1",
                    title: isCN ? "固定机位" : "Fixed Mount",
                    detail: isCN
                        ? "三脚架或立杆，任意位置都可以；不要手持跟拍"
                        : "Tripod or pole at any spot; no handheld panning"
                )
                stepCard(
                    number: "2",
                    title: isCN ? "开启手动标注" : "Manual Rim Mark",
                    detail: isCN
                        ? "导入向导 →「画面」→ 打开「手动标注篮筐」"
                        : "Import wizard → Framing → “Mark the hoop manually”"
                )
                stepCard(
                    number: "3",
                    title: isCN ? "框住篮筐" : "Box the Rim",
                    detail: isCN
                        ? "在至少 3 帧画面只框篮筐，不用框篮网，再开始分析"
                        : "Box only the rim (not the net) on at least 3 frames, then start"
                )
            }

            cautionBar
        }
    }

    // MARK: - 示意图卡片

    private var diagramCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("03")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(.brandOrange)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.brandOrange.opacity(0.16))
                    .cornerRadius(5)

                Text(isCN ? "自由机位" : "Any Fixed Angle")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)

                Spacer()
            }

            FreeAngleDiagram(isCN: isCN)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(red: 0.06, green: 0.07, blue: 0.09))
                .cornerRadius(12)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 6) {
                Text(isCN
                     ? "三脚架或立杆固定在任意角度，导入时手动框选篮筐即可识别"
                     : "Mount anywhere on a tripod or pole, then box the rim manually when importing")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.65))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(isCN
                     ? "条件允许时，仍优先篮下立柱机位"
                     : "When possible, still prefer the hoop pole mount")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.035))
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
        .frame(maxHeight: .infinity)
    }

    // MARK: - 步骤卡片

    private func stepCard(number: String, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Text(number)
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundColor(.brandOrange)
                    .frame(width: 18, height: 18)
                    .background(Color.brandOrange.opacity(0.16))
                    .clipShape(Circle())

                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
            }

            Text(detail)
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
        .padding(12)
        .background(Color.white.opacity(0.035))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - 注意事项

    private var cautionBar: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundColor(.brandOrange)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(isCN
                     ? "取景时篮筐和篮网完整入画 · 整场保持机位不动 · 篮筐被遮挡会漏检"
                     : "Frame full rim + net · Never move the camera · Occlusion causes misses")
                    .font(.system(size: 11.5))
                    .foregroundColor(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.brandOrange.opacity(0.06))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.brandOrange.opacity(0.22), lineWidth: 1)
        )
    }
}

// MARK: - 矢量图：任意机位 + 画面框选篮筐

private struct FreeAngleDiagram: View {
    let isCN: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Canvas { ctx, size in
                    draw(&ctx, size: size)
                }

                // 取景框角标：说明右框是机位拍到的画面（替代跨图连线）
                viewfinderBadge
                    .position(x: geo.size.width * 0.775, y: geo.size.height * 0.065)

                // 机位标签（放在右前方机位附近）
                pill(isCN ? "任意固定位置" : "ANY FIXED SPOT", color: .brandOrange)
                    .position(x: geo.size.width * 0.40, y: geo.size.height * 0.90)

                // 框选标签：标注只框篮筐，不需要框到篮网
                pill(isCN ? "只框篮筐，不用框网" : "RIM ONLY · NOT THE NET", color: .brandOrange)
                    .position(x: geo.size.width * 0.77, y: geo.size.height * 0.86)
            }
        }
    }

    private func pill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.black.opacity(0.6))
            .cornerRadius(5)
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(color.opacity(0.4), lineWidth: 0.8)
            )
            .fixedSize()
    }

    /// 取景框角标：相机图标 + 「此机位画面」
    private var viewfinderBadge: some View {
        HStack(spacing: 5) {
            Image(systemName: "camera.fill")
                .font(.system(size: 9, weight: .semibold))
            Text(isCN ? "此机位拍到的画面" : "VIEW FROM THIS SPOT")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
        }
        .foregroundColor(.white.opacity(0.75))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color.white.opacity(0.06))
        .cornerRadius(5)
        .fixedSize()
    }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize) {
        let w = size.width
        let h = size.height

        // 1. 点阵底纹
        let step: CGFloat = 18
        for x in stride(from: step, to: w, by: step) {
            for y in stride(from: step, to: h, by: step) {
                ctx.fill(
                    Path(ellipseIn: CGRect(x: x, y: y, width: 1.2, height: 1.2)),
                    with: .color(.white.opacity(0.07))
                )
            }
        }

        // 2. 真实球场坐标 + 等轴测投影（单位：米）
        //    x：左右，y：高度，z：纵深（0 = 底线，14 = 中线）
        //    篮筐在近端（左下），中线延伸到右上；机位放在近端边线外（画面下方）
        let s = w * 0.028
        let originX = w * 0.17
        let originY = h * 0.62

        func project(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CGPoint {
            CGPoint(
                x: originX + (x + z) * 0.62 * s,
                y: originY + (x - z) * 0.33 * s - y * s * 0.9
            )
        }
        func ground(_ x: CGFloat, _ z: CGFloat) -> CGPoint { project(x, 0, z) }

        func line(_ points: [CGPoint], _ color: Color, _ width: CGFloat = 1, dash: [CGFloat] = []) {
            guard points.count > 1 else { return }
            var path = Path()
            path.move(to: points[0])
            for p in points.dropFirst() { path.addLine(to: p) }
            ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineJoin: .round, dash: dash))
        }

        // 3. 半场地板：x ∈ [-7.5, 7.5]，z ∈ [0, 14]
        var floor = Path()
        floor.move(to: ground(-7.5, 0))
        floor.addLine(to: ground(7.5, 0))
        floor.addLine(to: ground(7.5, 14))
        floor.addLine(to: ground(-7.5, 14))
        floor.closeSubpath()
        ctx.fill(floor, with: .color(.white.opacity(0.03)))
        ctx.stroke(floor, with: .color(.white.opacity(0.22)), lineWidth: 1.1)

        // 边线木纹（很淡的纵线，强化纵深）
        var planks = Path()
        for x in stride(from: -6.0 as CGFloat, through: 6.0, by: 1.5) {
            planks.move(to: ground(x, 0))
            planks.addLine(to: ground(x, 14))
        }
        ctx.stroke(planks, with: .color(.white.opacity(0.035)), lineWidth: 0.7)

        // 4. 三秒区 + 罚球线 + 罚球圈
        let key = [
            ground(-2.45, 0), ground(2.45, 0),
            ground(2.45, 5.8), ground(-2.45, 5.8)
        ]
        var keyPath = Path()
        keyPath.move(to: key[0])
        for p in key.dropFirst() { keyPath.addLine(to: p) }
        keyPath.closeSubpath()
        ctx.fill(keyPath, with: .color(Color.neonBlue.opacity(0.08)))
        ctx.stroke(keyPath, with: .color(.white.opacity(0.22)), lineWidth: 1)

        // 罚球圈（圆心 (0, 5.8)，半径 1.8）
        var circle = Path()
        for i in 0...40 {
            let a = CGFloat(i) / 40 * .pi * 2
            let p = ground(cos(a) * 1.8, 5.8 + sin(a) * 1.8)
            if i == 0 { circle.move(to: p) } else { circle.addLine(to: p) }
        }
        ctx.stroke(circle, with: .color(.white.opacity(0.18)), lineWidth: 1)

        // 5. 三分线（圆心 (0, 1.575)，半径 6.75；角位走直线）
        var threePoint = Path()
        var started = false
        for i in 0...80 {
            let a = CGFloat(i) / 80 * .pi
            let x = cos(a) * 6.75
            let z = 1.575 + sin(a) * 6.75
            let p = ground(x, z)
            if !started { threePoint.move(to: p); started = true } else { threePoint.addLine(to: p) }
        }
        ctx.stroke(threePoint, with: .color(.white.opacity(0.22)), lineWidth: 1.1)
        // 底角直线段
        for side: CGFloat in [-1, 1] {
            line([ground(side * 6.75, 0), ground(side * 6.75, 1.575)], .white.opacity(0.22), 1.1)
        }

        // 6. 篮架：底座 + 立柱 + 伸臂 + 篮板 + 篮筐 + 篮网
        // 立柱在底线后方 z = -1.0，篮板 z = 1.2，篮筐 z = 1.575
        let poleBottom = project(0, 0, -1.0)
        let poleTop = project(0, 3.5, -1.0)
        line([poleBottom, poleTop], .white.opacity(0.5), 3)

        // 底座（T 形）
        let baseLeft = project(-0.6, 0, -1.6)
        let baseRight = project(0.6, 0, -1.6)
        let baseFront = project(0, 0, -0.6)
        line([baseLeft, baseRight], .white.opacity(0.4), 3)
        line([baseLeft, baseFront, baseRight], .white.opacity(0.3), 2)

        // 伸臂：立柱顶 → 篮板后
        let armStart = project(0, 3.4, -1.0)
        let armEnd = project(0, 3.3, 1.2)
        line([armStart, armEnd], .white.opacity(0.4), 2)
        // 斜撑
        line([project(0, 2.6, -1.0), project(0, 3.05, 1.2)], .white.opacity(0.25), 1.4)

        // 篮板（1.8m 宽 × 1.05m 高，下沿 2.9m，z = 1.2）
        let boardTL = project(-0.9, 3.95, 1.2)
        let boardTR = project(0.9, 3.95, 1.2)
        let boardBR = project(0.9, 2.9, 1.2)
        let boardBL = project(-0.9, 2.9, 1.2)
        var board = Path()
        board.move(to: boardTL)
        board.addLine(to: boardTR)
        board.addLine(to: boardBR)
        board.addLine(to: boardBL)
        board.closeSubpath()
        ctx.fill(board, with: .color(.white.opacity(0.08)))
        ctx.stroke(board, with: .color(.white.opacity(0.8)), lineWidth: 1.4)

        // 篮板内小方框（0.59m 宽 × 0.45m 高，下沿即篮筐高度 3.05m）
        let innerTL = project(-0.295, 3.5, 1.2)
        let innerTR = project(0.295, 3.5, 1.2)
        let innerBR = project(0.295, 3.05, 1.2)
        let innerBL = project(-0.295, 3.05, 1.2)
        line([innerTL, innerTR, innerBR, innerBL, innerTL], .white.opacity(0.55), 1)

        // 篮筐：水平圆环（半径 0.225m，高 3.05m，z = 1.575）
        let rimY: CGFloat = 3.05
        let rimZ: CGFloat = 1.575
        var rim = Path()
        for i in 0...48 {
            let a = CGFloat(i) / 48 * .pi * 2
            let p = project(cos(a) * 0.225, rimY, rimZ + sin(a) * 0.225)
            if i == 0 { rim.move(to: p) } else { rim.addLine(to: p) }
        }
        ctx.stroke(rim, with: .color(.brandOrange), lineWidth: 2.2)

        // 篮网：从筐沿下垂 0.4m，梯形网格
        let netBottomY = rimY - 0.4
        for i in 0..<12 {
            let a = CGFloat(i) / 12 * .pi * 2
            let top = project(cos(a) * 0.225, rimY, rimZ + sin(a) * 0.225)
            let bottom = project(cos(a) * 0.13, netBottomY, rimZ + sin(a) * 0.13)
            line([top, bottom], .white.opacity(0.28), 0.7)
        }
        var netBottom = Path()
        for i in 0...24 {
            let a = CGFloat(i) / 24 * .pi * 2
            let p = project(cos(a) * 0.13, netBottomY, rimZ + sin(a) * 0.13)
            if i == 0 { netBottom.move(to: p) } else { netBottom.addLine(to: p) }
        }
        ctx.stroke(netBottom, with: .color(.white.opacity(0.25)), style: StrokeStyle(lineWidth: 0.8, dash: [2, 2]))

        // 篮筐处橙色辅助框：这是「手动框选」的对象
        let rimFront = project(0, rimY, rimZ + 0.225)
        let rimBack = project(0, rimY, rimZ - 0.225)
        let rimLeft = project(-0.225, rimY, rimZ)
        let rimRight = project(0.225, rimY, rimZ)
        let rimBox = CGRect(
            x: rimLeft.x - 6,
            y: rimBack.y - 6,
            width: (rimRight.x - rimLeft.x) + 12,
            height: (rimFront.y - rimBack.y) + 16
        )
        ctx.stroke(
            Path(roundedRect: rimBox, cornerRadius: 4),
            with: .color(Color.brandOrange.opacity(0.75)),
            style: StrokeStyle(lineWidth: 1.2, dash: [3, 2])
        )

        // 7. 两个场外机位：近端边线 45° 与底线斜后方（画面下方，不压半场）
        let rimCenter = project(0, rimY, rimZ)
        let solidGround = ground(9.0, 2.0)
        let ghostGround = ground(9.0, 7.5)
        let solidCam = project(9.0, 2.0, 2.0)
        let ghostCam = project(9.0, 2.0, 7.5)

        drawCamera(&ctx, at: solidCam, ground: solidGround, dashed: false)
        drawCamera(&ctx, at: ghostCam, ground: ghostGround, dashed: true)

        line([solidCam, rimCenter], Color.brandOrange.opacity(0.5), 1.1, dash: [4, 4])
        line([ghostCam, rimCenter], Color.brandOrange.opacity(0.3), 1.1, dash: [4, 4])

        // 8. 右侧取景框 + 手动框选
        // 不跨图连线（会穿过半场读成杂散线）；改用取景框角标说明「这是机位拍到的画面」
        let frameRect = CGRect(x: w * 0.60, y: h * 0.12, width: w * 0.35, height: h * 0.64)

        ctx.fill(Path(roundedRect: frameRect, cornerRadius: 8), with: .color(.black.opacity(0.35)))
        ctx.stroke(Path(roundedRect: frameRect, cornerRadius: 8), with: .color(.white.opacity(0.2)), lineWidth: 1)

        // 取景框内的球场透视线（读成「画面」而不是空框）
        let horizonY = frameRect.minY + frameRect.height * 0.62
        var courtLines = Path()
        courtLines.move(to: CGPoint(x: frameRect.minX + 6, y: horizonY))
        courtLines.addLine(to: CGPoint(x: frameRect.maxX - 6, y: horizonY))
        // 三分弧：圆心放在篮板下方，避免弧线穿过篮板
        var arc = Path()
        arc.addArc(
            center: CGPoint(x: frameRect.midX, y: frameRect.maxY + frameRect.height * 0.16),
            radius: frameRect.width * 0.34,
            startAngle: .degrees(200),
            endAngle: .degrees(340),
            clockwise: false
        )
        ctx.stroke(arc, with: .color(.white.opacity(0.10)), lineWidth: 1)
        // 三秒区
        var paint = Path()
        paint.move(to: CGPoint(x: frameRect.midX - frameRect.width * 0.10, y: horizonY + 2))
        paint.addLine(to: CGPoint(x: frameRect.midX - frameRect.width * 0.17, y: frameRect.maxY - 6))
        paint.move(to: CGPoint(x: frameRect.midX + frameRect.width * 0.10, y: horizonY + 2))
        paint.addLine(to: CGPoint(x: frameRect.midX + frameRect.width * 0.17, y: frameRect.maxY - 6))
        courtLines.addPath(paint)
        ctx.stroke(courtLines, with: .color(.white.opacity(0.12)), lineWidth: 1)

        // 取景框内的篮板与篮筐
        let innerBoard = CGRect(
            x: frameRect.midX - frameRect.width * 0.16,
            y: frameRect.minY + frameRect.height * 0.16,
            width: frameRect.width * 0.32,
            height: frameRect.height * 0.34
        )
        ctx.fill(Path(innerBoard), with: .color(.white.opacity(0.07)))
        ctx.stroke(Path(innerBoard), with: .color(.white.opacity(0.7)), lineWidth: 1.2)

        let innerRim = CGRect(
            x: innerBoard.midX - innerBoard.width * 0.42,
            y: innerBoard.maxY - 2,
            width: innerBoard.width * 0.84,
            height: frameRect.height * 0.055
        )
        ctx.stroke(Path(ellipseIn: innerRim), with: .color(.brandOrange), lineWidth: 1.8)

        var innerNet = Path()
        innerNet.move(to: CGPoint(x: innerRim.minX + 2, y: innerRim.midY))
        innerNet.addLine(to: CGPoint(x: innerRim.minX + 5, y: innerRim.maxY + frameRect.height * 0.10))
        innerNet.addLine(to: CGPoint(x: innerRim.maxX - 5, y: innerRim.maxY + frameRect.height * 0.10))
        innerNet.addLine(to: CGPoint(x: innerRim.maxX - 2, y: innerRim.midY))
        ctx.stroke(innerNet, with: .color(.white.opacity(0.3)), style: StrokeStyle(lineWidth: 0.9, dash: [2, 2]))

        // 橙色虚线选框 + 四角把手：贴住篮筐即可，不要求把篮网框进去
        let box = innerRim.insetBy(dx: -frameRect.width * 0.06, dy: -frameRect.height * 0.015)
        ctx.stroke(
            Path(roundedRect: box, cornerRadius: 3),
            with: .color(Color.brandOrange),
            style: StrokeStyle(lineWidth: 1.3, dash: [3, 2])
        )
        let handle: CGFloat = 4
        for corner in [
            CGPoint(x: box.minX, y: box.minY),
            CGPoint(x: box.maxX, y: box.minY),
            CGPoint(x: box.minX, y: box.maxY),
            CGPoint(x: box.maxX, y: box.maxY)
        ] {
            ctx.fill(
                Path(roundedRect: CGRect(x: corner.x - handle / 2, y: corner.y - handle / 2, width: handle, height: handle), cornerRadius: 1),
                with: .color(Color.brandOrange)
            )
        }
    }

    private func drawCamera(_ ctx: inout GraphicsContext, at center: CGPoint, ground: CGPoint, dashed: Bool) {
        let opacity: Double = dashed ? 0.55 : 1.0

        ctx.fill(
            Path(ellipseIn: CGRect(x: center.x - 15, y: center.y - 15, width: 30, height: 30)),
            with: .color(Color.brandOrange.opacity(dashed ? 0.08 : 0.16))
        )
        ctx.stroke(
            Path(ellipseIn: CGRect(x: center.x - 12, y: center.y - 12, width: 24, height: 24)),
            with: .color(Color.brandOrange.opacity(0.55 * opacity)),
            style: StrokeStyle(lineWidth: 1, dash: [3, 2])
        )

        let body = CGRect(x: center.x - 7, y: center.y - 6, width: 15, height: 12)
        if dashed {
            ctx.stroke(
                Path(roundedRect: body, cornerRadius: 3),
                with: .color(Color.brandOrange.opacity(0.75)),
                style: StrokeStyle(lineWidth: 1.2, dash: [2, 2])
            )
        } else {
            ctx.fill(Path(roundedRect: body, cornerRadius: 3), with: .color(Color.brandOrange))
            ctx.stroke(Path(roundedRect: body, cornerRadius: 3), with: .color(.white.opacity(0.9)), lineWidth: 1)
            ctx.fill(
                Path(ellipseIn: CGRect(x: center.x + 2, y: center.y - 2.5, width: 5, height: 5)),
                with: .color(Color(red: 0.08, green: 0.09, blue: 0.12))
            )
        }

        // 三脚架：机位是架在地上的，不是悬浮的
        var tripod = Path()
        let topY = center.y + 7
        tripod.move(to: CGPoint(x: center.x, y: topY))
        tripod.addLine(to: CGPoint(x: ground.x - 9, y: ground.y))
        tripod.move(to: CGPoint(x: center.x, y: topY))
        tripod.addLine(to: CGPoint(x: ground.x + 9, y: ground.y))
        tripod.move(to: CGPoint(x: center.x, y: topY))
        tripod.addLine(to: ground)
        ctx.stroke(
            tripod,
            with: .color(.white.opacity(0.40 * opacity)),
            style: StrokeStyle(lineWidth: 1.2, lineCap: .round)
        )
    }
}
