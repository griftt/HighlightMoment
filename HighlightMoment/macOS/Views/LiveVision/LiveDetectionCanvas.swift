//
//  LiveDetectionCanvas.swift
//  HighlightMoment
//
//  实时检测舞台叠加层（原创 SwiftUI Canvas 编排）：
//  纯几何四角准星检测框 + 篮球渐变拖尾 + 橡皮筋预测弧 +
//  锁定篮筐标尺 + 入筐/穿网触发区脉冲 + GOAL 双冲击波与印章（无任何文字标签）
//

import SwiftUI
import VideoAnalysisSDK

// MARK: - 平滑轨道模型

private struct LiveBoxTrack {
    let key: String
    let objectClass: LivePreviewObjectClass
    var previousBox: CGRect
    var targetBox: CGRect
    var confidence: Float
    var firstSeenAt: CFTimeInterval
    var lastSeenAt: CFTimeInterval
    var updatedAt: CFTimeInterval
}

private struct TrailPoint {
    let point: CGPoint
    let timestamp: TimeInterval
}

// MARK: - 叠加层

struct LiveDetectionCanvas: View {
    let frame: LivePreviewFrame
    let fitRect: CGRect
    let containerSize: CGSize
    let isPaused: Bool
    let goalFlashToken: Int
    let showPerson: Bool

    @EnvironmentObject private var localization: LocalizationManager
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var tracks: [String: LiveBoxTrack] = [:]
    @State private var ballTrail: [TrailPoint] = []
    @State private var lastSequence: Int = -1
    @State private var lastTimestamp: TimeInterval = -1
    @State private var lastRimConfidence: Float?
    @State private var flashStart: Date?

    private let rimTeal = Color(red: 0.20, green: 0.82, blue: 0.72)
    private let shadowColor = Color.black
    private let goalFlashDuration: TimeInterval = 1.10
    private let ballDampingTau: CFTimeInterval = 0.04
    private let defaultDampingTau: CFTimeInterval = 0.085

    var body: some View {
        // 跟随显示器原生刷新率（60/120Hz ProMotion）驱动平滑框、拖尾与冲击波
        TimelineView(.animation(paused: isPaused || !appearsActive || reduceMotion)) { timeline in
            Canvas { context, _ in
                draw(context: &context, now: timeline.date)
            }
        }
        .onAppear { ingest(frame) }
        .onChange(of: frame.sequence) { _, _ in ingest(frame) }
        .onChange(of: goalFlashToken) { _, _ in
            flashStart = Date()
        }
    }

    // MARK: - 帧入库（平滑轨道、拖尾）

    private func ingest(_ frame: LivePreviewFrame) {
        let wall = CFAbsoluteTimeGetCurrent()

        if frame.sequence <= lastSequence || frame.timestamp + 0.001 < lastTimestamp {
            tracks.removeAll()
            ballTrail.removeAll()
            lastRimConfidence = nil
            flashStart = nil
        }
        lastSequence = frame.sequence
        lastTimestamp = frame.timestamp

        var updated = tracks
        var matchedKeys = Set<String>()
        var detections = frame.detections
        if !showPerson {
            detections.removeAll { $0.objectClass == .person }
        }

        for (index, detection) in detections.enumerated() {
            if detection.objectClass == .rim {
                lastRimConfidence = max(lastRimConfidence ?? 0, detection.confidence)
            }
            let box = detection.boundingBox
            let center = CGPoint(x: box.midX, y: box.midY)

            let candidates = updated.filter { key, track in
                !matchedKeys.contains(key) && track.objectClass == detection.objectClass
            }
            let best = candidates.min { lhs, rhs in
                let lc = CGPoint(x: lhs.value.targetBox.midX, y: lhs.value.targetBox.midY)
                let rc = CGPoint(x: rhs.value.targetBox.midX, y: rhs.value.targetBox.midY)
                return hypot(lc.x - center.x, lc.y - center.y) < hypot(rc.x - center.x, rc.y - center.y)
            }

            if let best,
               hypot(best.value.targetBox.midX - center.x, best.value.targetBox.midY - center.y) <= 0.10 {
                matchedKeys.insert(best.key)
                var track = best.value
                track.previousBox = renderedBox(track, now: wall)
                track.targetBox = box
                track.confidence = detection.confidence
                track.updatedAt = wall
                track.lastSeenAt = wall
                updated[best.key] = track
            } else {
                let key = "\(detection.objectClass.rawValue)-\(frame.sequence)-\(index)"
                matchedKeys.insert(key)
                updated[key] = LiveBoxTrack(
                    key: key,
                    objectClass: detection.objectClass,
                    previousBox: box,
                    targetBox: box,
                    confidence: detection.confidence,
                    firstSeenAt: wall,
                    lastSeenAt: wall,
                    updatedAt: wall
                )
            }
        }

        updated = updated.filter { wall - $0.value.lastSeenAt <= 0.4 }
        tracks = updated

        if let ball = detections
            .filter({ $0.objectClass == .ball })
            .max(by: { $0.confidence < $1.confidence }) {
            let center = CGPoint(x: ball.boundingBox.midX, y: ball.boundingBox.midY)
            ballTrail.removeAll { frame.timestamp - $0.timestamp > 1.2 || $0.timestamp > frame.timestamp + 0.05 }
            ballTrail.append(TrailPoint(point: center, timestamp: frame.timestamp))
            if ballTrail.count > 16 {
                ballTrail.removeFirst(ballTrail.count - 16)
            }
        } else if let last = ballTrail.last, frame.timestamp - last.timestamp > 0.5 {
            ballTrail.removeAll()
        }

        if frame.stage == .confirmed {
            flashStart = Date()
        }
    }

    // MARK: - 绘制主入口

    private func draw(context: inout GraphicsContext, now: Date) {
        guard fitRect.width > 1, fitRect.height > 1 else { return }
        let nowAbs = now.timeIntervalSinceReferenceDate
        let reduce = reduceMotion
        let pulse = reduce ? 0.5 : 0.5 + 0.5 * CGFloat(sin(nowAbs * 5.2))
        let stage = frame.stage

        // 1. 远景锁定篮筐 ROI 边界（淡显示）
        if let roi = frame.roiRect {
            let rect = AspectFit.pixelRect(normalized: roi, in: fitRect)
            let path = Path(roundedRect: rect, cornerRadius: 3)
            context.stroke(
                path,
                with: .color(.white.opacity(0.16)),
                style: StrokeStyle(lineWidth: 1, dash: [4, 5])
            )
        }

        // 2. 入筐触发区 / 穿网区（仅几何虚线脉冲，无文字标签）
        if frame.isCalibrated {
            if let entry = frame.rimEntryZone {
                let rect = AspectFit.pixelRect(normalized: entry, in: fitRect).intersection(fitRect)
                drawZoneVisual(
                    context: &context,
                    rect: rect,
                    color: .neonGreen,
                    active: stage == .rimEntry,
                    pulse: pulse
                )
            }
            if let net = frame.netExitZone {
                let rect = AspectFit.pixelRect(normalized: net, in: fitRect).intersection(fitRect)
                drawZoneVisual(
                    context: &context,
                    rect: rect,
                    color: rimTeal,
                    active: stage == .netPass,
                    pulse: pulse
                )
            }
        }

        // 3. 锁定篮筐 + 标尺刻度（无 LOCK 药丸）
        if let locked = frame.lockedRimBox {
            let rect = AspectFit.pixelRect(normalized: locked, in: fitRect)
            if rect.width > 4, rect.height > 4 {
                drawLockedRimVisual(context: &context, rect: rect, pulse: pulse)
            }
        }

        // 4. 检测框（person → hoop → rim → ball 顺序叠放，纯几何括号）
        let orderedTracks = tracks.values.sorted { classOrder($0.objectClass) < classOrder($1.objectClass) }
        let renderedTracks: [(track: LiveBoxTrack, rect: CGRect)] = orderedTracks.compactMap { track in
            let box = renderedBox(track, now: nowAbs)
            let rect = AspectFit.pixelRect(normalized: box, in: fitRect).intersection(fitRect.insetBy(dx: -2, dy: -2))
            guard rect.width > 2, rect.height > 2 else { return nil }
            return (track, rect)
        }
        for item in renderedTracks {
            drawTrackBox(context: &context, track: item.track, rect: item.rect, now: nowAbs)
        }

        // 5. 篮球渐变拖尾
        drawBallTrail(context: &context, now: nowAbs, pulse: pulse)

        // 6. 橡皮筋预测弧
        drawRubberBand(context: &context, now: nowAbs, pulse: pulse)

        // 7. 仅保留球员 / 篮筐的极简玻璃微标签（防重叠，其余类别保持纯几何）
        drawMicroLabels(context: &context, renderedTracks: renderedTracks, now: nowAbs)

        // 8. GOAL 冲击波 + 印章（唯一保留的文字动效）
        if let flashStart {
            let elapsed = nowAbs - flashStart.timeIntervalSinceReferenceDate
            if elapsed >= 0, elapsed < goalFlashDuration {
                drawGoalFlash(context: &context, elapsed: elapsed, now: nowAbs)
            }
        }
    }

    // MARK: - 区域与锁定框

    private func drawZoneVisual(
        context: inout GraphicsContext,
        rect: CGRect,
        color: Color,
        active: Bool,
        pulse: CGFloat
    ) {
        guard rect.width > 2, rect.height > 2 else { return }
        let path = Path(roundedRect: rect, cornerRadius: 4)

        let fillOpacity: Double = active ? 0.12 + 0.14 * Double(pulse) : 0.05
        context.fill(path, with: .color(color.opacity(fillOpacity)))
        context.stroke(
            path,
            with: .color(color.opacity(active ? 0.95 : 0.58)),
            style: StrokeStyle(lineWidth: active ? 2.0 : 1.2, dash: [5, 4])
        )
    }

    private func drawLockedRimVisual(context: inout GraphicsContext, rect: CGRect, pulse: CGFloat) {
        let path = Path(roundedRect: rect, cornerRadius: 2.5)
        let glow = 0.60 + 0.32 * Double(pulse)

        // 高对比双层描边（加粗，保持视觉第一优先级）
        context.stroke(path, with: .color(shadowColor.opacity(0.6)), style: StrokeStyle(lineWidth: 4.8, lineCap: .round))
        context.stroke(path, with: .color(.neonGreen.opacity(glow)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))

        // 四角加强准星
        let brackets = bracketPath(for: rect, length: 11)
        context.stroke(brackets, with: .color(shadowColor.opacity(0.65)), style: StrokeStyle(lineWidth: 4.6, lineCap: .round))
        context.stroke(brackets, with: .color(.neonGreen), style: StrokeStyle(lineWidth: 3.0, lineCap: .round))

        // 标尺刻度（顶边 + 底边）
        var ticks = Path()
        let tickCount = 4
        for i in 1..<tickCount {
            let x = rect.minX + rect.width * CGFloat(i) / CGFloat(tickCount)
            let length: CGFloat = i == tickCount / 2 ? 8 : 4
            ticks.move(to: CGPoint(x: x, y: rect.minY - 1))
            ticks.addLine(to: CGPoint(x: x, y: rect.minY - 1 - length))
            ticks.move(to: CGPoint(x: x, y: rect.maxY + 1))
            ticks.addLine(to: CGPoint(x: x, y: rect.maxY + 1 + length))
        }
        context.stroke(ticks, with: .color(.neonGreen.opacity(0.92)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
    }

    // MARK: - 检测框

    private func drawTrackBox(
        context: inout GraphicsContext,
        track: LiveBoxTrack,
        rect: CGRect,
        now: CFTimeInterval
    ) {
        let color = color(for: track.objectClass)
        let age = max(0, now - track.firstSeenAt)
        let drawIn = reduceMotion ? 1.0 : CGFloat(min(1, age / 0.16))
        let isPerson = track.objectClass == .person
        let lineWidth: CGFloat = track.objectClass == .ball ? 2.9 : (isPerson ? 1.3 : 2.3)
        let opacity: Double = isPerson ? 0.78 : 1.0
        let bracketLength: CGFloat = track.objectClass == .ball ? 15 : (isPerson ? 9 : 12)
        let shadowLineWidth: CGFloat = isPerson ? lineWidth + 1.8 : lineWidth + 2.6

        let brackets = bracketPath(for: rect, length: bracketLength)

        // 高对比：黑色底描边 + 彩色主描边（保证缩小到竖屏依然清晰）
        context.stroke(
            brackets,
            with: .color(shadowColor.opacity((isPerson ? 0.34 : 0.58) * opacity)),
            style: StrokeStyle(lineWidth: shadowLineWidth, lineCap: .round)
        )
        context.stroke(
            brackets,
            with: .color(color.opacity(Double(drawIn) * opacity)),
            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
        )

        // 篮球中心十字准星
        if track.objectClass == .ball {
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let arm: CGFloat = 5.5
            var cross = Path()
            cross.move(to: CGPoint(x: center.x - arm, y: center.y))
            cross.addLine(to: CGPoint(x: center.x + arm, y: center.y))
            cross.move(to: CGPoint(x: center.x, y: center.y - arm))
            cross.addLine(to: CGPoint(x: center.x, y: center.y + arm))
            context.stroke(cross, with: .color(shadowColor.opacity(0.6)), style: StrokeStyle(lineWidth: 3.0, lineCap: .round))
            context.stroke(cross, with: .color(.white.opacity(0.95)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
    }

    // MARK: - 篮球拖尾与橡皮筋

    private func ballTrack() -> LiveBoxTrack? {
        tracks.values
            .filter { $0.objectClass == .ball }
            .max(by: { $0.lastSeenAt < $1.lastSeenAt })
    }

    private func rimCenterNormalized() -> CGPoint? {
        if let locked = frame.lockedRimBox {
            return CGPoint(x: locked.midX, y: locked.midY)
        }
        if let rim = tracks.values
            .filter({ $0.objectClass == .rim || $0.objectClass == .hoop })
            .max(by: { $0.lastSeenAt < $1.lastSeenAt }) {
            return CGPoint(x: rim.targetBox.midX, y: rim.targetBox.midY)
        }
        return nil
    }

    private func drawBallTrail(context: inout GraphicsContext, now: CFTimeInterval, pulse: CGFloat) {
        guard ballTrail.count >= 2 else { return }
        var points = ballTrail.map { AspectFit.pixelPoint(normalized: $0.point, in: fitRect) }
        // 拖尾头部跟随指数阻尼后的篮球平滑位置，避免与检测框脱节跳动
        if let ball = ballTrack(), !points.isEmpty {
            let smoothBox = renderedBox(ball, now: now)
            points[points.count - 1] = AspectFit.pixelPoint(
                normalized: CGPoint(x: smoothBox.midX, y: smoothBox.midY),
                in: fitRect
            )
        }
        let count = points.count
        let reduce = reduceMotion

        for i in 1..<count {
            let ratio = CGFloat(i) / CGFloat(count - 1)
            let p0 = points[i - 1]
            let p1 = points[i]
            let alpha = Double(0.10 + 0.82 * ratio) * (reduce ? 0.7 : 1.0)
            let width = 1.2 + 3.2 * ratio

            var segment = Path()
            segment.move(to: p0)
            segment.addLine(to: p1)

            // 暗底提高亮场可读性
            context.stroke(
                segment,
                with: .color(shadowColor.opacity(alpha * 0.35)),
                style: StrokeStyle(lineWidth: width + 2.8, lineCap: .round)
            )
            context.stroke(
                segment,
                with: .color(.brandOrange.opacity(alpha)),
                style: StrokeStyle(lineWidth: width, lineCap: .round)
            )
            if ratio > 0.55 {
                context.stroke(
                    segment,
                    with: .color(Color.white.opacity(alpha * 0.45)),
                    style: StrokeStyle(lineWidth: max(0.8, width * 0.32), lineCap: .round)
                )
            }
        }

        if let head = points.last {
            let radius: CGFloat = 4.8 + (reduce ? 0 : 0.8 * pulse)
            let outer = CGRect(x: head.x - radius, y: head.y - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: outer), with: .color(shadowColor.opacity(0.55)))
            context.fill(Path(ellipseIn: outer.insetBy(dx: 1, dy: 1)), with: .color(.brandOrange))
            let inner = outer.insetBy(dx: 2.7, dy: 2.7)
            context.fill(Path(ellipseIn: inner), with: .color(.white))
        }
    }

    private func drawRubberBand(context: inout GraphicsContext, now: CFTimeInterval, pulse: CGFloat) {
        guard let track = ballTrack(), let rimN = rimCenterNormalized() else { return }
        let ballBox = renderedBox(track, now: now)
        let ballN = CGPoint(x: ballBox.midX, y: ballBox.midY)
        let dist = hypot(ballN.x - rimN.x, ballN.y - rimN.y)
        let stageActive = frame.stage == .rimEntry || frame.stage == .netPass
        guard frame.isCalibrated, dist < 0.30 || stageActive else { return }

        let start = AspectFit.pixelPoint(normalized: ballN, in: fitRect)
        let end = AspectFit.pixelPoint(normalized: rimN, in: fitRect)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let distance = hypot(dx, dy)
        guard distance > 6 else { return }

        let control = CGPoint(
            x: (start.x + end.x) * 0.5 + dx * 0.10,
            y: min(start.y, end.y) - max(22, distance * 0.30)
        )

        var arc = Path()
        arc.move(to: start)
        arc.addQuadCurve(to: end, control: control)

        // 底部暗描边 + 醒目虚线 + 流动 dashPhase
        context.stroke(arc, with: .color(shadowColor.opacity(0.45)), style: StrokeStyle(lineWidth: 4.2, lineCap: .round))
        let dashPhase: CGFloat = reduceMotion ? 0 : -CGFloat(now.truncatingRemainder(dividingBy: 0.55) / 0.55 * 24)
        context.stroke(
            arc,
            with: .color(.brandOrange.opacity(stageActive ? 0.98 : 0.86)),
            style: StrokeStyle(
                lineWidth: stageActive ? 2.6 : 2.1,
                lineCap: .round,
                dash: [7, 5],
                dashPhase: dashPhase
            )
        )

        // 篮筐锁定准星（四向短线 + 中心点）
        let reticle = min(max(10, min(fitRect.width, fitRect.height) * 0.028), 18)
        var marks = Path()
        marks.move(to: CGPoint(x: end.x - reticle, y: end.y))
        marks.addLine(to: CGPoint(x: end.x - reticle * 0.45, y: end.y))
        marks.move(to: CGPoint(x: end.x + reticle * 0.45, y: end.y))
        marks.addLine(to: CGPoint(x: end.x + reticle, y: end.y))
        marks.move(to: CGPoint(x: end.x, y: end.y - reticle))
        marks.addLine(to: CGPoint(x: end.x, y: end.y - reticle * 0.45))
        marks.move(to: CGPoint(x: end.x, y: end.y + reticle * 0.45))
        marks.addLine(to: CGPoint(x: end.x, y: end.y + reticle))
        context.stroke(marks, with: .color(.white.opacity(0.92)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        let dot = CGRect(x: end.x - 2, y: end.y - 2, width: 4, height: 4)
        context.fill(Path(ellipseIn: dot), with: .color(.brandOrange))
    }

    // MARK: - GOAL 冲击波与印章

    private func drawGoalFlash(context: inout GraphicsContext, elapsed: TimeInterval, now: CFTimeInterval) {
        let centerNormalized: CGPoint
        if let locked = frame.lockedRimBox {
            centerNormalized = CGPoint(x: locked.midX, y: locked.midY)
        } else if let rim = tracks.values
            .filter({ $0.objectClass == .rim || $0.objectClass == .hoop })
            .max(by: { $0.lastSeenAt < $1.lastSeenAt }) {
            centerNormalized = CGPoint(x: rim.targetBox.midX, y: rim.targetBox.midY)
        } else if let ball = ballTrack() {
            centerNormalized = CGPoint(x: ball.targetBox.midX, y: ball.targetBox.midY)
        } else {
            centerNormalized = CGPoint(x: 0.5, y: 0.45)
        }
        let center = AspectFit.pixelPoint(normalized: centerNormalized, in: fitRect)
        let baseRadius = max(26, min(fitRect.width, fitRect.height) * 0.10)

        // 双层冲击波：延长至 ~1.1s，cubic easeOut 扩散 + 柔顺淡出
        let ringDuration: TimeInterval = 0.98
        for ring in 0..<2 {
            let delay = Double(ring) * 0.10
            let local = (elapsed - delay) / ringDuration
            guard local >= 0, local <= 1 else { continue }
            let easeOut = 1 - pow(1 - local, 3.0)
            let radius = baseRadius * (0.45 + 1.85 * easeOut)
            let alpha = pow(1 - local, 1.6) * (ring == 0 ? 0.92 : 0.70)
            let ringRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            let ringPath = Path(ellipseIn: ringRect)
            let color: Color = ring == 0 ? .brandOrange : .white
            let lineWidth = max(0.8, 3.6 - local * 2.6)
            context.stroke(
                ringPath,
                with: .color(shadowColor.opacity(alpha * 0.32)),
                style: StrokeStyle(lineWidth: lineWidth + 2.8)
            )
            context.stroke(ringPath, with: .color(color.opacity(alpha)), style: StrokeStyle(lineWidth: lineWidth))
        }

        // GOAL +1 印章：0.30s 柔顺弹起（cubic easeOut + 轻微回弹）→ 缓慢上浮 → 0.40s 平滑淡出
        let popT = min(1, elapsed / 0.30)
        let popEase = 1 - pow(1 - popT, 3.0)
        let overshoot = 1 + 0.07 * sin(Double.pi * popT)
        let scale = (0.68 + 0.32 * popEase) * overshoot
        let fadeStart: TimeInterval = 0.70
        let fadeP = min(1, max(0, (elapsed - fadeStart) / max(0.01, goalFlashDuration - fadeStart)))
        let fade = 1 - (fadeP * fadeP * (3 - 2 * fadeP))
        let rise = -16 * (1 - pow(1 - min(1, elapsed / 1.0), 3.0))

        let stampText = localization.t("live_vision_goal_stamp")
        let baseFontSize: CGFloat = max(13, min(20, fitRect.width * 0.028))
        let fontSize = baseFontSize * CGFloat(scale)
        let size = pillSize(stampText, fontSize: fontSize)
        let centerY = fitRect.minY + max(size.height * 0.5 + 6, center.y - fitRect.minY - baseRadius * 0.85 + CGFloat(rise))
        let topLeft = CGPoint(x: center.x - size.width * 0.5, y: centerY - size.height * 0.5)

        let pillRect = CGRect(origin: topLeft, size: size)
        let pillPath = Path(roundedRect: pillRect, cornerRadius: size.height * 0.42)
        context.fill(pillPath, with: .color(shadowColor.opacity(0.55 * fade)))
        let glowRect = pillRect.insetBy(dx: -1, dy: -1)
        let glowPath = Path(roundedRect: glowRect, cornerRadius: size.height * 0.42 + 1)
        context.fill(glowPath, with: .color(.brandOrange.opacity(0.55 * fade)))
        context.fill(pillPath, with: .color(.brandOrange.opacity(0.96 * fade)))
        context.stroke(pillPath, with: .color(.white.opacity(0.9 * fade)), style: StrokeStyle(lineWidth: 1.6))

        let resolved = context.resolve(
            Text(stampText)
                .font(.system(size: fontSize, weight: .heavy, design: .rounded))
                .foregroundColor(.white.opacity(fade))
        )
        context.draw(resolved, at: CGPoint(x: pillRect.midX, y: pillRect.midY), anchor: .center)
    }

    // MARK: - 几何与样式辅助

    private func renderedBox(_ track: LiveBoxTrack, now: CFTimeInterval) -> CGRect {
        if reduceMotion { return track.targetBox }
        // 指数阻尼：篮球用更紧的 0.04s 时间常数贴合高速运动；球员/篮筐保持 0.085s 柔顺
        let elapsed = max(0, now - track.updatedAt)
        let tau = track.objectClass == .ball ? ballDampingTau : defaultDampingTau
        let alpha = CGFloat(1 - exp(-elapsed / tau))
        return lerpRect(track.previousBox, track.targetBox, alpha)
    }

    private func lerpRect(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(
            x: a.minX + (b.minX - a.minX) * t,
            y: a.minY + (b.minY - a.minY) * t,
            width: a.width + (b.width - a.width) * t,
            height: a.height + (b.height - a.height) * t
        )
    }

    private func classOrder(_ cls: LivePreviewObjectClass) -> Int {
        switch cls {
        case .person: return 0
        case .hoop: return 1
        case .rim: return 2
        case .ball: return 3
        }
    }

    private func color(for cls: LivePreviewObjectClass) -> Color {
        switch cls {
        case .ball: return .brandOrange
        case .rim: return .neonGreen
        case .hoop: return rimTeal
        case .person: return .neonBlue
        }
    }

    private func className(_ cls: LivePreviewObjectClass) -> String {
        switch cls {
        case .ball: return localization.t("live_vision_class_ball")
        case .rim: return localization.t("live_vision_class_rim")
        case .hoop: return localization.t("live_vision_class_hoop")
        case .person: return localization.t("live_vision_class_person")
        }
    }

    // MARK: - 球员 / 篮筐极简微标签（防重叠）

    /// 将标签安置在检测框外侧空位：优先上方居中 / 左 / 右，其次下方，再次左右两侧
    private func microLabelCandidates(for rect: CGRect, size: CGSize) -> [CGPoint] {
        let gap: CGFloat = 4
        let minX = fitRect.minX + 3
        let maxX = max(minX, fitRect.maxX - size.width - 3)
        let minY = fitRect.minY + 3
        let maxY = max(minY, fitRect.maxY - size.height - 3)
        let aboveY = rect.minY - size.height - gap
        let belowY = rect.maxY + gap
        let centeredX = rect.midX - size.width * 0.5
        let midY = rect.midY - size.height * 0.5
        let raw: [CGPoint] = [
            CGPoint(x: centeredX, y: aboveY),
            CGPoint(x: rect.minX, y: aboveY),
            CGPoint(x: rect.maxX - size.width, y: aboveY),
            CGPoint(x: rect.minX, y: belowY),
            CGPoint(x: centeredX, y: belowY),
            CGPoint(x: rect.maxX - size.width, y: belowY),
            CGPoint(x: rect.maxX + gap, y: midY),
            CGPoint(x: rect.minX - size.width - gap, y: midY)
        ]
        return raw.map { point in
            CGPoint(
                x: min(max(point.x, minX), maxX),
                y: min(max(point.y, minY), maxY)
            )
        }
    }

    private func drawMicroLabels(
        context: inout GraphicsContext,
        renderedTracks: [(track: LiveBoxTrack, rect: CGRect)],
        now: CFTimeInterval
    ) {
        var targets: [(
            cls: LivePreviewObjectClass,
            rect: CGRect,
            confidence: Float?,
            firstSeenAt: CFTimeInterval?,
            isLockedFallback: Bool
        )] = []

        let rimTracks = renderedTracks.filter { $0.track.objectClass == .rim }
        for item in rimTracks {
            targets.append((.rim, item.rect, item.track.confidence, item.track.firstSeenAt, false))
        }
        if let locked = frame.lockedRimBox {
            let lockedRect = AspectFit.pixelRect(normalized: locked, in: fitRect)
            if lockedRect.width > 4, lockedRect.height > 4 {
                // 固定机位/当前帧无活跃篮筐检测时，锁定篮筐仍显示微胶囊（复用最后已知置信度）
                targets.append((.rim, lockedRect, lastRimConfidence, nil, true))
            }
        }
        for item in renderedTracks where item.track.objectClass == .person {
            targets.append((.person, item.rect, item.track.confidence, item.track.firstSeenAt, false))
        }
        guard !targets.isEmpty else { return }

        // 预留全部检测框与锁定篮筐区域，保证标签既不互叠也不盖住框体
        var reserved: [CGRect] = renderedTracks.map { $0.rect.insetBy(dx: -1, dy: -1) }
        if let locked = frame.lockedRimBox {
            let lockedRect = AspectFit.pixelRect(normalized: locked, in: fitRect)
            if lockedRect.width > 4, lockedRect.height > 4 {
                reserved.append(lockedRect.insetBy(dx: -1, dy: -1))
            }
        }

        var didPlaceRimLabel = false
        for target in targets {
            let isRim = target.cls == .rim
            if target.isLockedFallback, didPlaceRimLabel { continue }

            let color = color(for: target.cls)
            let fontSize: CGFloat = isRim ? 9.5 : 9.0
            let dotDiameter: CGFloat = 4.0
            let name = className(target.cls)
            let text: String
            if let confidence = target.confidence {
                text = "\(name) \(String(format: "%.2f", confidence))"
            } else {
                text = name
            }
            let size = pillSize(text, fontSize: fontSize, dotDiameter: dotDiameter)
            let candidates = microLabelCandidates(for: target.rect, size: size)
            guard let origin = candidates.first(where: { candidate in
                let candidateRect = CGRect(origin: candidate, size: size)
                return !reserved.contains { existing in
                    existing.insetBy(dx: -2.5, dy: -2.5).intersects(candidateRect)
                }
            }) else {
                continue
            }
            reserved.append(CGRect(origin: origin, size: size))
            if isRim { didPlaceRimLabel = true }

            let drawIn: Double
            if reduceMotion {
                drawIn = 1.0
            } else if let firstSeenAt = target.firstSeenAt {
                drawIn = Double(min(1, max(0, now - firstSeenAt) / 0.16))
            } else {
                drawIn = 1.0
            }
            drawLabelPill(
                context: &context,
                text: text,
                topLeft: origin,
                fontSize: fontSize,
                fill: Color.black.opacity(0.64 * drawIn),
                border: color.opacity(0.58 * drawIn),
                textColor: Color.white.opacity(0.95 * drawIn),
                dotColor: color.opacity(drawIn),
                dotDiameter: dotDiameter,
                borderWidth: 0.8,
                fontWeight: isRim ? .semibold : .medium
            )
        }
    }

    private func bracketPath(for rect: CGRect, length: CGFloat) -> Path {
        let l = min(length, min(rect.width, rect.height) * 0.32)
        var path = Path()
        // 左上
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + l))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + l, y: rect.minY))
        // 右上
        path.move(to: CGPoint(x: rect.maxX - l, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + l))
        // 右下
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - l))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - l, y: rect.maxY))
        // 左下
        path.move(to: CGPoint(x: rect.minX + l, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - l))
        return path
    }

    private func pillSize(_ text: String, fontSize: CGFloat, dotDiameter: CGFloat = 0) -> CGSize {
        var width: CGFloat = 0
        for scalar in text.unicodeScalars {
            width += scalar.value > 0x2E80 ? fontSize : fontSize * 0.62
        }
        let dotPart: CGFloat = dotDiameter > 0 ? dotDiameter + 4 : 0
        let height = fontSize + 6
        return CGSize(width: ceil(width + 12 + dotPart), height: ceil(height))
    }

    private func drawLabelPill(
        context: inout GraphicsContext,
        text: String,
        topLeft: CGPoint,
        fontSize: CGFloat,
        fill: Color,
        border: Color,
        textColor: Color,
        dotColor: Color,
        dotDiameter: CGFloat,
        borderWidth: CGFloat,
        fontWeight: Font.Weight
    ) {
        let size = pillSize(text, fontSize: fontSize, dotDiameter: dotDiameter)
        let rect = CGRect(origin: topLeft, size: size)
        let path = Path(roundedRect: rect, cornerRadius: 4.5)
        context.fill(path, with: .color(fill))
        context.stroke(path, with: .color(border), style: StrokeStyle(lineWidth: borderWidth))
        let dotRect = CGRect(
            x: rect.minX + 5,
            y: rect.midY - dotDiameter * 0.5,
            width: dotDiameter,
            height: dotDiameter
        )
        context.fill(Path(ellipseIn: dotRect), with: .color(dotColor))
        let resolved = context.resolve(
            Text(text)
                .font(.system(size: fontSize, weight: fontWeight, design: .rounded).monospacedDigit())
                .foregroundColor(textColor)
        )
        context.draw(resolved, at: CGPoint(x: rect.minX + 5 + dotDiameter + 3, y: rect.midY), anchor: .leading)
    }
}
