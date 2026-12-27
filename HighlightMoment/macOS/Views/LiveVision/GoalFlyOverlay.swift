//
//  GoalFlyOverlay.swift
//  HighlightMoment
//
//  进球抓拍卡起飞动画：预览画面（拍立得抬升）→ 二次贝塞尔弧线飞行 + 拖尾 →
//  落入右侧复核托盘落点（由托盘侧播放弹簧与橙色扩散环）
//

import SwiftUI

struct GoalFlyOverlay: View {
    let items: [CapturedGoalItem]
    let startRect: CGRect
    let endRect: CGRect
    let enabled: Bool
    let onLanded: (UUID) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flights: [GoalFlight] = []
    @State private var scheduledIDs: Set<UUID> = []
    @State private var didBootstrap = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                ForEach(flights) { flight in
                    FlyingGoalCard(flight: flight, canvasSize: geo.size) { id in
                        finish(id)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .allowsHitTesting(false)
        .onAppear { bootstrap() }
        .onChange(of: items.map(\.id)) { _, _ in scheduleNewItems() }
        .onChange(of: enabled) { _, isOn in
            if !isOn {
                cancelInFlightFlights()
            }
            scheduleNewItems()
        }
    }

    // MARK: - 调度

    /// 关闭飞入/切回经典布局时，进行中的卡片立即落位，避免悬空
    private func cancelInFlightFlights() {
        let ids = flights.map(\.id)
        guard !ids.isEmpty else { return }
        flights.removeAll()
        for id in ids {
            onLanded(id)
        }
    }

    private func bootstrap() {
        guard !didBootstrap else { return }
        didBootstrap = true
        scheduledIDs = Set(items.map(\.id))
        // 首帧已存在的卡片（例如切回标签页）直接落位，不重播起飞动画
        for item in items where !item.isLanded {
            onLanded(item.id)
        }
    }

    private func scheduleNewItems() {
        let currentIDs = Set(items.map(\.id))
        scheduledIDs.formIntersection(currentIDs)
        flights.removeAll { !currentIDs.contains($0.id) }

        let pending = items.filter { !scheduledIDs.contains($0.id) && !$0.isLanded }
        guard !pending.isEmpty else { return }

        for item in pending {
            scheduledIDs.insert(item.id)

            let validRects = startRect.width > 2
                && startRect.height > 2
                && endRect.width > 2
                && endRect.height > 2
            if !enabled || reduceMotion || !validRects {
                onLanded(item.id)
                continue
            }

            let delay = Double(flights.count) * GoalFlightTiming.staggerDelay
            let distance = hypot(endRect.midX - startRect.midX, endRect.midY - startRect.midY)
            let lift = GoalFlightGeometry.defaultLift(distance: distance)
            let direction: CGFloat = endRect.midX >= startRect.midX ? 1 : -1

            flights.append(
                GoalFlight(
                    id: item.id,
                    item: item,
                    startRect: startRect,
                    endRect: endRect,
                    lift: lift,
                    direction: direction,
                    delay: delay
                )
            )
        }
    }

    private func finish(_ id: UUID) {
        flights.removeAll { $0.id == id }
        withAnimation(
            .spring(
                response: GoalFlightTiming.landingSpringResponse,
                dampingFraction: GoalFlightTiming.landingSpringDamping
            )
        ) {
            onLanded(id)
        }
    }
}

// MARK: - 飞行任务

private struct GoalFlight: Identifiable {
    let id: UUID
    let item: CapturedGoalItem
    let startRect: CGRect
    let endRect: CGRect
    let lift: CGFloat
    let direction: CGFloat
    let delay: Double
}

// MARK: - 单张飞行卡（TimelineView 原生刷新率驱动，固定基准帧 + 纯 GPU 变换）

private struct FlyingGoalCard: View {
    let flight: GoalFlight
    let canvasSize: CGSize
    let onFinished: (UUID) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt: Date?
    @State private var didStart = false

    private var baseSize: CGSize {
        CGSize(width: max(2, flight.startRect.width), height: max(2, flight.startRect.height))
    }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || startedAt == nil)) { timeline in
            let elapsed = elapsedTime(at: timeline.date)
            let frame = FlightFrame(elapsed: elapsed, flight: flight, baseSize: baseSize)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    guard !reduceMotion else { return }
                    drawTrail(context: &context, frame: frame)
                }
                .frame(width: canvasSize.width, height: canvasSize.height)

                if frame.visible {
                    FlyingGoalCardContent(item: flight.item, bloom: frame.bloom)
                        .frame(width: baseSize.width, height: baseSize.height)
                        .scaleEffect(x: frame.scaleX, y: frame.scaleY, anchor: .center)
                        .rotationEffect(.degrees(frame.pose.rotation))
                        .position(x: frame.pose.center.x, y: frame.pose.center.y)
                        .opacity(frame.opacity)
                }
            }
            .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
        }
        .onAppear { startIfNeeded() }
    }

    private func elapsedTime(at date: Date) -> TimeInterval {
        guard let startedAt else { return -flight.delay }
        return date.timeIntervalSince(startedAt) - flight.delay
    }

    private func startIfNeeded() {
        guard !didStart else { return }
        didStart = true
        startedAt = Date()
        let finishDelay = flight.delay + GoalFlightTiming.totalDuration + 0.02
        DispatchQueue.main.asyncAfter(deadline: .now() + finishDelay) {
            onFinished(flight.id)
        }
    }

    // MARK: - 拖尾：原生刷新率 Canvas 渐变收尖丝带

    private func drawTrail(context: inout GraphicsContext, frame: FlightFrame) {
        let alpha = frame.trailAlpha
        guard alpha > 0.01, frame.flightT > 0 else { return }
        let end = frame.flightEased
        let start = max(0, end - GoalFlightTiming.trailSpan)
        guard end - start > 0.002 else { return }

        let steps = 18
        var centers: [CGPoint] = []
        centers.reserveCapacity(steps + 1)
        for i in 0...steps {
            let t = start + (end - start) * CGFloat(i) / CGFloat(steps)
            let pose = GoalFlightGeometry.pose(
                t: t,
                startRect: flight.startRect,
                endRect: flight.endRect,
                lift: flight.lift,
                direction: flight.direction
            )
            centers.append(pose.center)
        }
        drawRibbon(context: &context, centers: centers, alpha: alpha)
    }

    private func drawRibbon(context: inout GraphicsContext, centers: [CGPoint], alpha: Double) {
        guard let tail = centers.first, let head = centers.last, centers.count >= 2 else { return }

        let glow = ribbonPath(centers: centers, maxHalfWidth: 6.4)
        context.fill(
            glow,
            with: .linearGradient(
                Gradient(colors: [
                    Color.black.opacity(0),
                    Color.black.opacity(0.30 * alpha)
                ]),
                startPoint: tail,
                endPoint: head
            )
        )

        let core = ribbonPath(centers: centers, maxHalfWidth: 4.1)
        context.fill(
            core,
            with: .linearGradient(
                Gradient(colors: [
                    Color.brandOrange.opacity(0),
                    Color.brandOrange.opacity(0.55 * alpha),
                    Color.brandOrange.opacity(0.94 * alpha)
                ]),
                startPoint: tail,
                endPoint: head
            )
        )

        let highlight = ribbonPath(centers: centers, maxHalfWidth: 1.5)
        context.fill(
            highlight,
            with: .linearGradient(
                Gradient(colors: [
                    Color.white.opacity(0),
                    Color.white.opacity(0.58 * alpha)
                ]),
                startPoint: tail,
                endPoint: head
            )
        )
    }

    private func ribbonPath(centers: [CGPoint], maxHalfWidth: CGFloat) -> Path {
        let count = centers.count
        var upper: [CGPoint] = []
        var lower: [CGPoint] = []
        upper.reserveCapacity(count)
        lower.reserveCapacity(count)
        for i in 0..<count {
            let ratio = CGFloat(i) / CGFloat(max(1, count - 1))
            let point = centers[i]
            let prev = centers[max(0, i - 1)]
            let next = centers[min(count - 1, i + 1)]
            var tx = next.x - prev.x
            var ty = next.y - prev.y
            let length = max(0.001, hypot(tx, ty))
            tx /= length
            ty /= length
            let nx = -ty
            let ny = tx
            let halfWidth = maxHalfWidth * pow(ratio, 1.25)
            upper.append(CGPoint(x: point.x + nx * halfWidth, y: point.y + ny * halfWidth))
            lower.append(CGPoint(x: point.x - nx * halfWidth, y: point.y - ny * halfWidth))
        }
        var path = Path()
        path.move(to: upper[0])
        for point in upper.dropFirst() {
            path.addLine(to: point)
        }
        for point in lower.reversed() {
            path.addLine(to: point)
        }
        path.closeSubpath()
        return path
    }
}

// MARK: - 三拍飞行帧计算

private struct FlightFrame {
    let visible: Bool
    let flightT: CGFloat
    let flightEased: CGFloat
    let pose: GoalFlightPose
    let scaleX: CGFloat
    let scaleY: CGFloat
    let bloom: CGFloat
    let opacity: Double
    let trailAlpha: Double

    init(elapsed rawElapsed: TimeInterval, flight: GoalFlight, baseSize: CGSize) {
        let elapsed = max(0, rawElapsed)
        // Beat 1: 0.25s 起飞蓄力（scale 1.0 → 1.05，边缘光晕绽放）
        let liftRaw = CGFloat(max(0, min(1, elapsed / GoalFlightTiming.liftOffDuration)))
        let liftEase = 1 - pow(1 - liftRaw, 3)

        // Beat 2: 1.30s 贝塞尔长弧滑行，timingCurve(0.22, 0.0, 0.18, 1.0)
        let flightRaw = CGFloat(max(0, min(1, (elapsed - GoalFlightTiming.liftOffDuration) / GoalFlightTiming.flightDuration)))
        let flightEased = GoalFlightTiming.arcEase(flightRaw)
        let pose = GoalFlightGeometry.pose(
            t: flightEased,
            startRect: flight.startRect,
            endRect: flight.endRect,
            lift: flight.lift,
            direction: flight.direction
        )

        let releaseRaw = CGFloat(max(0, min(1, flightRaw / 0.22)))
        let releaseEase = releaseRaw * releaseRaw * (3 - 2 * releaseRaw)
        let liftScale = 1 + 0.05 * liftEase * (1 - releaseEase)
        let baseW = max(1, baseSize.width)
        let baseH = max(1, baseSize.height)

        let bloomRaw = CGFloat(max(0, min(1, flightRaw / 0.36)))
        let bloomEase = bloomRaw * bloomRaw * (3 - 2 * bloomRaw)

        let appear = CGFloat(max(0, min(1, elapsed / 0.06)))
        let fadeIn = min(1.0, Double(flightRaw) / 0.06)
        let fadeOut = min(1.0, Double(1 - flightRaw) / 0.12)

        self.visible = rawElapsed >= 0
        self.flightT = flightRaw
        self.flightEased = flightEased
        self.pose = pose
        self.scaleX = (pose.size.width / baseW) * liftScale
        self.scaleY = (pose.size.height / baseH) * liftScale
        self.bloom = liftEase * (1 - bloomEase)
        self.opacity = Double(appear)
        self.trailAlpha = max(0, min(1, fadeIn) * min(1, fadeOut))
    }
}

// MARK: - 拍立得卡片内容

private struct FlyingGoalCardContent: View {
    let item: CapturedGoalItem
    let bloom: CGFloat

    @EnvironmentObject private var localization: LocalizationManager

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                imageView
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()

                LinearGradient(
                    colors: [Color.black.opacity(0.0), Color.black.opacity(0.08), Color.black.opacity(0.6)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                HStack(alignment: .top, spacing: 4) {
                    Text(indexText)
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Color.black.opacity(0.72))
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8)
                        )
                    Spacer(minLength: 2)
                    HStack(spacing: 3) {
                        Image(systemName: "basketball.fill")
                            .font(.system(size: 8.5, weight: .bold))
                        Text(localization.t("live_vision_goal_stamp"))
                            .font(.system(size: 9.5, weight: .heavy, design: .rounded))
                            .lineLimit(1)
                    }
                    .foregroundColor(.black.opacity(0.92))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(Color.brandOrange.opacity(0.96))
                    .clipShape(Capsule())
                }
                .padding(8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.90 + Double(0.10 * bloom)),
                            Color.brandOrange.opacity(0.90 + Double(0.10 * bloom)),
                            Color.white.opacity(0.72 + Double(0.20 * bloom))
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 2.4 + 1.6 * bloom
                )
        )
        .shadow(
            color: Color.brandOrange.opacity(0.52 + 0.40 * Double(bloom)),
            radius: 16 + 14 * CGFloat(bloom),
            x: 0,
            y: 6 + 2 * CGFloat(bloom)
        )
        .shadow(color: Color.black.opacity(0.55), radius: 14, x: 0, y: 10)
    }

    @ViewBuilder
    private var imageView: some View {
        if let image = item.frame {
            Image(platformImage: image)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                LinearGradient(
                    colors: [Color.brandOrange.opacity(0.4), Color.black.opacity(0.88)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "basketball.fill")
                    .font(.system(size: 36, weight: .regular))
                    .foregroundColor(.white.opacity(0.55))
            }
        }
    }

    private var indexText: String {
        if let index = item.index {
            return String(format: "#%02d", index)
        }
        return "GOAL"
    }
}
