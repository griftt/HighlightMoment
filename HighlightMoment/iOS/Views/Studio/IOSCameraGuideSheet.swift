#if os(iOS)
//
//  IOSCameraGuideSheet.swift
//  HighlightMoment
//
//  拍摄机位与画质指南（Owner 定稿：大图上下机位排布 + 1080p/4K 清晰度三档对比与轮廓示例图 + 2 轻提示）
//

import SwiftUI

struct IOSCameraGuideSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var localization = LocalizationManager.shared

    var body: some View {
        let _ = localization.currentLanguage

        ZStack(alignment: .bottom) {
            IOSObsidianAmbientCanvas(glowIntensity: 0.72)

            VStack(spacing: 0) {
                headerBar

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 12) {
                        fixedModeDiagramCard
                        dynamicModeDiagramCard
                        resolutionQualityCard
                        bottomTipPills
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 96)
                }
            }

            // 底部渐变遮罩 + 纯白胶囊主按钮
            VStack(spacing: 0) {
                Button {
                    IOSHaptics.light()
                    dismiss()
                } label: {
                    Text(IOSLocalization.t("ios_v3_guide_got_it"))
                }
                .buttonStyle(.iosAction(.primary, expandsHorizontally: true))
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 16)
            }
            .background(
                LinearGradient(
                    stops: [
                        .init(color: IOSDesign.obsidianBg.opacity(0), location: 0.0),
                        .init(color: IOSDesign.obsidianBg.opacity(0.92), location: 0.36),
                        .init(color: IOSDesign.obsidianBg, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea(edges: .bottom)
            )
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Sheet Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(IOSLocalization.t("ios_v3_guide_title"))
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(IOSDesign.textPrimary)
                Text(IOSLocalization.t("ios_v3_guide_sub"))
                    .font(.system(size: 12))
                    .foregroundStyle(IOSDesign.textSecondary)
            }

            Spacer(minLength: 8)

            IOSGlassCircleButton(
                systemImage: "xmark",
                accessibilityLabel: IOSLocalization.t("ios_common_close"),
                visualDiameter: 32
            ) {
                dismiss()
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    // MARK: - Large Stacked Diagram 1: Fixed Mount (Recommended)

    private var fixedModeDiagramCard: some View {
        IOSSmokedGlassCard(cornerRadius: 17, padding: 0, highlighted: true) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    diagramBackdrop
                    FixedCameraDiagramCanvas()
                        .frame(height: 114)

                    diagramBadge(IOSLocalization.t("ios_v3_guide_fixed_tag"), isRecommended: true)
                        .padding(9)
                }

                Divider().background(IOSDesign.hairline)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(IOSLocalization.t("ios_v3_guide_fixed_title"))
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(IOSDesign.textPrimary)
                        Spacer()
                        Text(IOSLocalization.t("ios_v3_guide_fixed_badge"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(IOSDesign.themeOrangeWarm)
                    }

                    Text(IOSLocalization.t("ios_v3_guide_fixed_desc"))
                        .font(.system(size: 12))
                        .foregroundStyle(IOSDesign.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 11)
            }
        }
    }

    // MARK: - Large Stacked Diagram 2: Dynamic Mount (Supported)

    private var dynamicModeDiagramCard: some View {
        IOSSmokedGlassCard(cornerRadius: 17, padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    diagramBackdrop
                    DynamicCameraDiagramCanvas()
                        .frame(height: 114)

                    diagramBadge(IOSLocalization.t("ios_v3_guide_dynamic_tag"), isRecommended: false)
                        .padding(9)
                }

                Divider().background(IOSDesign.hairline)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(IOSLocalization.t("ios_v3_guide_dynamic_title"))
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(IOSDesign.textPrimary)
                        Spacer()
                        Text(IOSLocalization.t("ios_v3_guide_dynamic_badge"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(IOSDesign.textSecondary)
                    }

                    Text(IOSLocalization.t("ios_v3_guide_dynamic_desc"))
                        .font(.system(size: 12))
                        .foregroundStyle(IOSDesign.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 11)
            }
        }
    }

    // MARK: - Quality & Resolution Card (At Least 1080p / Recommended 4K)

    private var resolutionQualityCard: some View {
        IOSSmokedGlassCard(cornerRadius: 17, padding: 12, highlighted: true) {
            VStack(alignment: .leading, spacing: 10) {
                // 3-tier resolution comparison
                HStack(spacing: 8) {
                    resolutionTierTile(
                        value: "4K",
                        subtitle: IOSLocalization.t("ios_v3_guide_res_4k_sub"),
                        tier: .best
                    )
                    resolutionTierTile(
                        value: "1080p",
                        subtitle: IOSLocalization.t("ios_v3_guide_res_1080_sub"),
                        tier: .good
                    )
                    resolutionTierTile(
                        value: "≤720p",
                        subtitle: IOSLocalization.t("ios_v3_guide_res_720_sub"),
                        tier: .avoid
                    )
                }

                // Sharp HD/4K vs Blurry <=720p rim/ball visual comparison
                HStack(spacing: 8) {
                    HStack(spacing: 10) {
                        SharpRimMiniDiagram()
                            .frame(width: 44, height: 36)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(IOSLocalization.t("ios_v3_guide_res_sharp_title"))
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(IOSLocalization.t("ios_v3_guide_res_sharp_sub"))
                                .font(.system(size: 10))
                                .foregroundStyle(IOSDesign.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background(IOSDesign.themeOrange.opacity(0.11), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(IOSDesign.glassBorderHighlight.opacity(0.8), lineWidth: 0.9)
                    )

                    VStack(spacing: 2) {
                        SharpRimMiniDiagram()
                            .frame(width: 30, height: 22)
                            .blur(radius: 1.8)
                            .opacity(0.55)
                        Text(IOSLocalization.t("ios_v3_guide_res_blur_sub"))
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(IOSDesign.textTertiary)
                            .lineLimit(1)
                    }
                    .frame(width: 78)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(IOSDesign.hairline, lineWidth: 0.75)
                    )
                }

                Text(IOSLocalization.t("ios_v3_guide_res_desc"))
                    .font(.system(size: 12))
                    .foregroundStyle(IOSDesign.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private enum ResolutionTier { case best, good, avoid }

    private func resolutionTierTile(value: String, subtitle: String, tier: ResolutionTier) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        return VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 16, weight: .heavy))
                .monospacedDigit()
                .foregroundStyle(
                    tier == .best ? IOSDesign.themeOrangeSoftText :
                    (tier == .good ? .white : IOSDesign.textTertiary)
                )
            Text(subtitle)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(
                    tier == .best ? IOSDesign.themeOrangeWarm :
                    (tier == .good ? Color.white.opacity(0.84) : IOSDesign.textTertiary)
                )
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background {
            switch tier {
            case .best:
                shape.fill(
                    LinearGradient(
                        colors: [IOSDesign.themeOrange.opacity(0.28), IOSDesign.themeOrange.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            case .good:
                shape.fill(IOSDesign.themeOrange.opacity(0.14))
            case .avoid:
                shape.fill(Color.white.opacity(0.04))
            }
        }
        .overlay(
            shape.strokeBorder(
                tier == .best ? IOSDesign.themeOrangeWarm.opacity(0.65) :
                (tier == .good ? IOSDesign.glassBorderHighlight : IOSDesign.hairline),
                lineWidth: 1
            )
        )
    }

    // MARK: - 2 Compact Bottom Tip Pills

    private var bottomTipPills: some View {
        HStack(spacing: 9) {
            compactTipPill(
                icon: "arrow.triangle.2.circlepath",
                title: IOSLocalization.t("ios_v3_guide_tip_flip_title"),
                subtitle: IOSLocalization.t("ios_v3_guide_tip_flip_sub")
            )
            compactTipPill(
                icon: "sun.max",
                title: IOSLocalization.t("ios_v3_guide_tip_light_title"),
                subtitle: IOSLocalization.t("ios_v3_guide_tip_light_sub")
            )
        }
    }

    private func compactTipPill(icon: String, title: String, subtitle: String) -> some View {
        IOSSmokedGlassCard(cornerRadius: 14, padding: 10) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(IOSDesign.themeOrangeWarm)
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(IOSDesign.glassBorder, lineWidth: 0.75)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(IOSDesign.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(IOSDesign.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - Helpers

    private var diagramBackdrop: some View {
        RadialGradient(
            colors: [IOSDesign.themeOrange.opacity(0.22), Color(red: 10.0 / 255.0, green: 9.0 / 255.0, blue: 9.0 / 255.0).opacity(0.92)],
            center: UnitPoint(x: 0.80, y: 0.16),
            startRadius: 6,
            endRadius: 200
        )
    }

    private func diagramBadge(_ text: String, isRecommended: Bool) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(isRecommended ? IOSDesign.themeOrangeSoftText : IOSDesign.textPrimary)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background {
                Capsule(style: .continuous).fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                Capsule(style: .continuous)
                    .fill(isRecommended ? IOSDesign.themeOrange.opacity(0.26) : Color.white.opacity(0.12))
            }
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        isRecommended ? IOSDesign.themeOrangeWarm.opacity(0.55) : Color.white.opacity(0.24),
                        lineWidth: 0.8
                    )
            )
    }
}

// MARK: - Vector Canvas: Fixed Mount Diagram (Tripod + FOV Cone + Locked Rim)

private struct FixedCameraDiagramCanvas: View {
    var body: some View {
        Canvas { ctx, size in
            let sx = size.width / 260.0
            let sy = size.height / 120.0
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * sx, y: y * sy) }

            // 球场底弧
            var baseline = Path()
            baseline.move(to: pt(118, 112))
            baseline.addQuadCurve(to: pt(254, 112), control: pt(188, 76))
            ctx.stroke(baseline, with: .color(.white.opacity(0.12)), lineWidth: 1.4)

            // 橙色半透明视角扇形
            var fov = Path()
            fov.move(to: pt(58, 64))
            fov.addLine(to: pt(218, 16))
            fov.addLine(to: pt(218, 104))
            fov.closeSubpath()
            ctx.fill(
                fov,
                with: .linearGradient(
                    Gradient(colors: [IOSDesign.themeOrange.opacity(0.36), IOSDesign.themeOrange.opacity(0.04)]),
                    startPoint: pt(58, 64),
                    endPoint: pt(218, 60)
                )
            )

            var fovEdges = Path()
            fovEdges.move(to: pt(58, 64)); fovEdges.addLine(to: pt(218, 16))
            fovEdges.move(to: pt(58, 64)); fovEdges.addLine(to: pt(218, 104))
            ctx.stroke(
                fovEdges,
                with: .color(IOSDesign.themeOrangeWarm.opacity(0.45)),
                style: StrokeStyle(lineWidth: 1, dash: [3, 3])
            )

            // 三脚架与固定手机
            let phoneRect = CGRect(x: 44 * sx, y: 54 * sy, width: 16 * sx, height: 22 * sy)
            let phonePath = Path(roundedRect: phoneRect, cornerRadius: 3.5)
            ctx.fill(phonePath, with: .color(Color(red: 29 / 255, green: 27 / 255, blue: 27 / 255)))
            ctx.stroke(phonePath, with: .color(IOSDesign.themeOrangeWarm), lineWidth: 1.8)
            ctx.fill(Path(ellipseIn: CGRect(x: 49.8 * sx, y: 58.8 * sy, width: 4.4 * sx, height: 4.4 * sy)), with: .color(IOSDesign.themeOrangeWarm))

            var tripod = Path()
            tripod.move(to: pt(52, 76)); tripod.addLine(to: pt(52, 90))
            tripod.move(to: pt(52, 88)); tripod.addLine(to: pt(40, 108))
            tripod.move(to: pt(52, 88)); tripod.addLine(to: pt(52, 109))
            tripod.move(to: pt(52, 88)); tripod.addLine(to: pt(64, 108))
            ctx.stroke(tripod, with: .color(.white.opacity(0.68)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))

            // 篮板 + 篮筐 + 篮网
            let board = Path(roundedRect: CGRect(x: 196 * sx, y: 26 * sy, width: 44 * sx, height: 30 * sy), cornerRadius: 2.5)
            ctx.fill(board, with: .color(.white.opacity(0.06)))
            ctx.stroke(board, with: .color(.white.opacity(0.84)), lineWidth: 1.6)

            let inner = Path(CGRect(x: 209 * sx, y: 38 * sy, width: 18 * sx, height: 14 * sy))
            ctx.stroke(inner, with: .color(.white.opacity(0.48)), lineWidth: 1.1)

            var rim = Path()
            rim.move(to: pt(210, 53)); rim.addLine(to: pt(226, 53))
            ctx.stroke(rim, with: .color(IOSDesign.themeOrange), style: StrokeStyle(lineWidth: 3.0, lineCap: .round))

            var net = Path()
            net.move(to: pt(212, 54)); net.addLine(to: pt(214, 66))
            net.move(to: pt(218, 54)); net.addLine(to: pt(218, 67))
            net.move(to: pt(224, 54)); net.addLine(to: pt(222, 66))
            ctx.stroke(net, with: .color(.white.opacity(0.50)), lineWidth: 1.0)

            // 篮筐橙色四角自动锁框
            var lock = Path()
            lock.move(to: pt(202, 45)); lock.addLine(to: pt(202, 41)); lock.addLine(to: pt(206, 41))
            lock.move(to: pt(234, 45)); lock.addLine(to: pt(234, 41)); lock.addLine(to: pt(230, 41))
            lock.move(to: pt(202, 65)); lock.addLine(to: pt(202, 69)); lock.addLine(to: pt(206, 69))
            lock.move(to: pt(234, 65)); lock.addLine(to: pt(234, 69)); lock.addLine(to: pt(230, 69))
            ctx.stroke(lock, with: .color(IOSDesign.themeOrangeWarm), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))

            // 投篮抛物线 + 篮球
            var arc = Path()
            arc.move(to: pt(142, 74))
            arc.addQuadCurve(to: pt(217, 48), control: pt(178, 24))
            ctx.stroke(arc, with: .color(IOSDesign.themeOrangeSoftText.opacity(0.65)), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))

            let ball = Path(ellipseIn: CGRect(x: 170 * sx, y: 34 * sy, width: 12 * sx, height: 12 * sy))
            ctx.fill(ball, with: .color(IOSDesign.themeOrange))
            ctx.stroke(ball, with: .color(.white), lineWidth: 0.9)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Vector Canvas: Dynamic Mount Diagram (Handheld Panning + Tracking Circle)

private struct DynamicCameraDiagramCanvas: View {
    var body: some View {
        Canvas { ctx, size in
            let sx = size.width / 260.0
            let sy = size.height / 120.0
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * sx, y: y * sy) }

            // 摇镜视角锥
            var fov = Path()
            fov.move(to: pt(62, 68))
            fov.addLine(to: pt(214, 18))
            fov.addLine(to: pt(224, 96))
            fov.closeSubpath()
            ctx.fill(
                fov,
                with: .linearGradient(
                    Gradient(colors: [IOSDesign.themeOrangeWarm.opacity(0.30), IOSDesign.themeOrangeWarm.opacity(0.03)]),
                    startPoint: pt(62, 68),
                    endPoint: pt(220, 56)
                )
            )

            // 摇镜弧线箭头
            var panTop = Path()
            panTop.move(to: pt(32, 56))
            panTop.addQuadCurve(to: pt(68, 45), control: pt(48, 39))
            ctx.stroke(panTop, with: .color(IOSDesign.themeOrangeWarm), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))

            var arrowTop = Path()
            arrowTop.move(to: pt(63, 41)); arrowTop.addLine(to: pt(69, 45)); arrowTop.addLine(to: pt(63, 49))
            ctx.stroke(arrowTop, with: .color(IOSDesign.themeOrangeWarm), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))

            var panBot = Path()
            panBot.move(to: pt(74, 90))
            panBot.addQuadCurve(to: pt(36, 92), control: pt(54, 102))
            ctx.stroke(panBot, with: .color(IOSDesign.themeOrangeWarm.opacity(0.62)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))

            // 手持云台手机（微倾）
            ctx.drawLayer { layer in
                layer.translateBy(x: 54 * sx, y: 68 * sy)
                layer.rotate(by: .degrees(-12))
                let phone = Path(roundedRect: CGRect(x: -10 * sx, y: -14 * sy, width: 20 * sx, height: 28 * sy), cornerRadius: 4)
                layer.fill(phone, with: .color(Color(red: 29 / 255, green: 27 / 255, blue: 27 / 255)))
                layer.stroke(phone, with: .color(.white), lineWidth: 1.7)
                layer.fill(Path(ellipseIn: CGRect(x: -2.2 * sx, y: -8 * sy, width: 4.4 * sx, height: 4.4 * sy)), with: .color(IOSDesign.themeOrangeWarm))
                let handle = Path(roundedRect: CGRect(x: -3 * sx, y: 15 * sy, width: 6 * sx, height: 14 * sy), cornerRadius: 2.5)
                layer.fill(handle, with: .color(.white.opacity(0.65)))
            }

            // 运动轨迹 + 残影篮球 + 实心篮球
            var arc = Path()
            arc.move(to: pt(120, 82))
            arc.addQuadCurve(to: pt(216, 49), control: pt(166, 22))
            ctx.stroke(arc, with: .color(IOSDesign.themeOrangeSoftText), lineWidth: 1.6)

            ctx.fill(Path(ellipseIn: CGRect(x: 147 * sx, y: 43 * sy, width: 10 * sx, height: 10 * sy)), with: .color(IOSDesign.themeOrange.opacity(0.35)))
            let ball = Path(ellipseIn: CGRect(x: 168 * sx, y: 33 * sy, width: 12 * sx, height: 12 * sy))
            ctx.fill(ball, with: .color(IOSDesign.themeOrange))
            ctx.stroke(ball, with: .color(.white), lineWidth: 0.9)

            // 篮板 + 篮筐 + 动态虚线追踪环
            let board = Path(roundedRect: CGRect(x: 196 * sx, y: 26 * sy, width: 44 * sx, height: 30 * sy), cornerRadius: 2.5)
            ctx.fill(board, with: .color(.white.opacity(0.06)))
            ctx.stroke(board, with: .color(.white.opacity(0.82)), lineWidth: 1.6)

            var rim = Path()
            rim.move(to: pt(210, 53)); rim.addLine(to: pt(226, 53))
            ctx.stroke(rim, with: .color(IOSDesign.themeOrange), style: StrokeStyle(lineWidth: 3.0, lineCap: .round))

            var net = Path()
            net.move(to: pt(212, 54)); net.addLine(to: pt(214, 66))
            net.move(to: pt(218, 54)); net.addLine(to: pt(218, 67))
            net.move(to: pt(224, 54)); net.addLine(to: pt(222, 66))
            ctx.stroke(net, with: .color(.white.opacity(0.50)), lineWidth: 1.0)

            let trackCircle = Path(ellipseIn: CGRect(x: 200 * sx, y: 36 * sy, width: 36 * sx, height: 36 * sy))
            ctx.stroke(trackCircle, with: .color(IOSDesign.themeOrangeWarm), style: StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
        }
        .accessibilityHidden(true)
    }
}

private struct SharpRimMiniDiagram: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let board = Path(roundedRect: CGRect(x: w * 0.08, y: h * 0.08, width: w * 0.72, height: h * 0.56), cornerRadius: 2)
            ctx.stroke(board, with: .color(.white.opacity(0.86)), lineWidth: 1.4)

            var rim = Path()
            rim.move(to: CGPoint(x: w * 0.30, y: h * 0.62))
            rim.addLine(to: CGPoint(x: w * 0.62, y: h * 0.62))
            ctx.stroke(rim, with: .color(IOSDesign.themeOrange), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))

            var net = Path()
            net.move(to: CGPoint(x: w * 0.34, y: h * 0.64)); net.addLine(to: CGPoint(x: w * 0.39, y: h * 0.92))
            net.move(to: CGPoint(x: w * 0.46, y: h * 0.64)); net.addLine(to: CGPoint(x: w * 0.46, y: h * 0.94))
            net.move(to: CGPoint(x: w * 0.58, y: h * 0.64)); net.addLine(to: CGPoint(x: w * 0.53, y: h * 0.92))
            ctx.stroke(net, with: .color(.white.opacity(0.74)), lineWidth: 1.0)

            let ball = Path(ellipseIn: CGRect(x: w * 0.62, y: h * 0.24, width: w * 0.28, height: w * 0.28))
            ctx.fill(ball, with: .color(IOSDesign.themeOrange))
            ctx.stroke(ball, with: .color(.white), lineWidth: 0.8)
        }
        .accessibilityHidden(true)
    }
}
#endif
