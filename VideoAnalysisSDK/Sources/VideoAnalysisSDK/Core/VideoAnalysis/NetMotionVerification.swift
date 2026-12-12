import CoreGraphics
import CoreVideo
import Foundation

/// 篮网正下方区域的一帧运动采样。
struct NetMotionSample: Equatable, Sendable {
    let timestamp: TimeInterval
    /// 未被球框遮挡的像素中，帧差超过阈值的比例（0–1）。
    let activeFraction: Double
    /// 未被球框遮挡的像素的平均帧差（0–255）。
    let meanDifference: Double
}

enum NetMotionDecision: Equatable {
    case pass
    case reject
    /// 采样不足（视频太短、球占满 ROI、方向不支持等），按通过处理，避免误伤真球。
    case insufficientData
}

/// 一次篮球检测的位置记录，供「升级为确认进球」前的球位置检查使用。
struct BallSighting: Equatable, Sendable {
    let timestamp: TimeInterval
    let center: CGPoint
}

enum NetMotionGate {
    /// 确认进球后，观察篮网残余运动的窗口。
    static let postWindowStart: TimeInterval = 0.30
    static let postWindowEnd: TimeInterval = 0.90
    static let minimumSamples = 5

    /// 球穿网瞬间的短时强运动窗口（相对事件锚点）。
    /// 部分球场（例如用户视频 0167）的篮网偏硬，球落网后 0.3s 内运动就衰减完，
    /// 沿用「进球后 0.30–0.90s」窗口会漏掉真球；这里改为检查穿网那一刻的峰值。
    /// 真球实测峰值 0.12–0.19；常见假球峰值在 0.10 以下。
    static let transientWindowStart: TimeInterval = -0.10
    static let transientWindowEnd: TimeInterval = 0.35
    static let transientPeakThreshold: Double = 0.12

    /// 待确认事件升级前的球位置检查窗口（相对事件锚点）。
    /// 锚点是「最后一次在筐口高度附近看到球」的时刻；真进球通常在这个时刻之后
    /// 从篮网下方重新出现，而球员走动/机位抖动造成的假篮网运动不会伴随球重新出现。
    static let promotionReappearStart: TimeInterval = 0.05
    static let promotionReappearEnd: TimeInterval = 1.60
    /// 球心低于筐底下沿多少（筐高的倍数）才算进入篮网下方。
    static let promotionReappearBelowFactor: CGFloat = 0.30
    /// 允许的横向范围（筐宽的倍数，自筐中心算起）。
    static let promotionReappearHalfWidthFactor: CGFloat = 1.0

    /// 球在筐口附近允许的横向范围（自筐中心算起，筐宽的倍数）。
    /// 放宽到 1.5 倍，因为侧向抛投/吊球在穿筐那几帧常常检测丢失，
    /// 最后一帧可见位置可能已经在筐口外。
    static let promotionCrossingHalfWidthFactor: CGFloat = 1.50
    /// 判定「静止假球」的位置容差与时间跨度：位移不超过容差且持续这么久，就不作为升级证据。
    static let staticSightingRadius: CGFloat = 0.004
    static let staticSightingSpan: TimeInterval = 0.50

    /// 升级前检查：事件锚点之后，球是否重新出现在篮网下方、且横向仍在筐口附近。
    static func ballReappearsBelowRim(
        anchor: TimeInterval,
        rimBox: CGRect,
        sightings: [BallSighting]
    ) -> Bool {
        let belowY = rimBox.maxY + rimBox.height * promotionReappearBelowFactor
        let halfWidth = rimBox.width * promotionReappearHalfWidthFactor
        return sightings.contains { sighting in
            sighting.timestamp > anchor + promotionReappearStart &&
            sighting.timestamp <= anchor + promotionReappearEnd &&
            sighting.center.y >= belowY &&
            abs(sighting.center.x - rimBox.midX) <= halfWidth
        }
    }

    /// 升级前检查（加强版）：球必须在锚点前位于筐口范围内，并在之后落到篮网下方。
    /// 只适用于完整出现在画面内的篮筐；贴边的篮筐（1124 那种）看不到球从上方进入，
    /// 退回只看「筐下重新出现」，避免误伤。
    static func ballCrossesRimDownward(
        anchor: TimeInterval,
        rimBox: CGRect,
        sightings: [BallSighting]
    ) -> Bool {
        guard rimBox.minY > 0.05, rimBox.maxY < 0.95 else {
            return ballReappearsBelowRim(anchor: anchor, rimBox: rimBox, sightings: sightings)
        }

        let moving = sightings.filter { !isStatic($0, among: sightings) }
        let openingHalfWidth = rimBox.width * promotionCrossingHalfWidthFactor
        let nearRim = moving
            .filter { sighting in
                sighting.timestamp >= anchor - 0.60 &&
                sighting.timestamp <= anchor + 0.25 &&
                sighting.center.y <= rimBox.maxY + rimBox.height * 0.50 &&
                abs(sighting.center.x - rimBox.midX) <= openingHalfWidth
            }
            .min { abs($0.timestamp - anchor) < abs($1.timestamp - anchor) }
        guard let nearRim else { return false }

        let belowY = rimBox.maxY + rimBox.height * promotionReappearBelowFactor
        let belowHalfWidth = rimBox.width * promotionReappearHalfWidthFactor
        return moving.contains { sighting in
            sighting.timestamp > nearRim.timestamp + promotionReappearStart &&
            sighting.timestamp <= nearRim.timestamp + promotionReappearEnd &&
            sighting.center.y >= belowY &&
            abs(sighting.center.x - rimBox.midX) <= belowHalfWidth
        }
    }

    /// 同一个小范围内停留超过 `staticSightingSpan` 的检测视为静止假球，
    /// 例如锁在篮筐/篮网上的固定误检，不能作为「球穿网」的证据。
    static func isStatic(
        _ sighting: BallSighting,
        among sightings: [BallSighting]
    ) -> Bool {
        var minTimestamp = sighting.timestamp
        var maxTimestamp = sighting.timestamp
        for other in sightings {
            guard hypot(
                other.center.x - sighting.center.x,
                other.center.y - sighting.center.y
            ) <= staticSightingRadius else { continue }
            minTimestamp = min(minTimestamp, other.timestamp)
            maxTimestamp = max(maxTimestamp, other.timestamp)
        }
        return maxTimestamp - minTimestamp >= staticSightingSpan
    }

    /// 锚点前球是否整体向下运动（Vision 坐标 y 增大）。
    /// 真进球是球从上往下穿网；从篮筐下方往上弹的假球（反弹/补篮干扰）不满足。
    /// 观测不足时返回 true，避免误伤。
    static func ballDescendsBeforeAnchor(
        anchor: TimeInterval,
        sightings: [BallSighting]
    ) -> Bool {
        let window = sightings
            .filter { $0.timestamp >= anchor - 0.45 && $0.timestamp <= anchor + 0.10 }
            .sorted { $0.timestamp < $1.timestamp }
        guard let first = window.first, let last = window.last,
              last.timestamp - first.timestamp >= 0.10 else { return true }
        return last.center.y >= first.center.y
    }

    /// 观察窗口内的平均活动像素比例；样本不足时返回 nil。
    static func averageActivity(
        eventTimestamp: TimeInterval,
        samples: [NetMotionSample]
    ) -> (mean: Double, sampleCount: Int)? {
        let window = samples.filter {
            $0.timestamp >= eventTimestamp + postWindowStart &&
            $0.timestamp <= eventTimestamp + postWindowEnd
        }
        guard window.count >= minimumSamples else { return nil }
        let mean = window.reduce(0.0) { $0 + $1.activeFraction } / Double(window.count)
        return (mean, window.count)
    }

    /// 球穿网瞬间（锚点前后）的最大活动像素比例；样本不足时返回 nil。
    /// 用于篮网偏硬、运动很快衰减的机位：残余运动窗口读不到时，看穿网那一刻的峰值。
    static func transientPeak(
        eventTimestamp: TimeInterval,
        samples: [NetMotionSample]
    ) -> Double? {
        let window = samples.filter {
            $0.timestamp >= eventTimestamp + transientWindowStart &&
            $0.timestamp <= eventTimestamp + transientWindowEnd
        }
        guard window.count >= minimumSamples else { return nil }
        return window.map(\.activeFraction).max()
    }

    static func decide(
        eventTimestamp: TimeInterval,
        samples: [NetMotionSample],
        threshold: Double
    ) -> NetMotionDecision {
        guard let activity = averageActivity(eventTimestamp: eventTimestamp, samples: samples) else {
            return .insufficientData
        }
        return activity.mean >= threshold ? .pass : .reject
    }
}

/// 从解码后的 NV12 帧里，取篮筐正下方的窄条区域做逐帧差分。
/// 球框会被遮掉，只保留篮网 / 篮板的残余运动。
final class NetMotionSampler {
    private let outputWidth = 80
    private let outputHeight = 60
    private let diffThreshold = 18
    private let minimumVisibleRatio = 0.25

    private var previousPixels: [UInt8]?
    private var previousMask: [Bool]?
    private var previousTimestamp: TimeInterval?
    private var previousRimBox: CGRect?

    func reset() {
        previousPixels = nil
        previousMask = nil
        previousTimestamp = nil
        previousRimBox = nil
    }

    func sample(
        pixelBuffer: CVPixelBuffer,
        timestamp: TimeInterval,
        rimBox: CGRect,
        rotate180: Bool,
        ballBoxes: [CGRect]
    ) -> NetMotionSample? {
        guard rimBox.width > 0.001, rimBox.height > 0.001 else { return nil }
        guard CVPixelBufferGetPlaneCount(pixelBuffer) > 0 else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let baseAddress = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else { return nil }
        let bufferWidth = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let bufferHeight = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        guard bufferWidth > 0, bufferHeight > 0 else { return nil }

        let rim = rotate180 ? Self.flip(rimBox) : rimBox
        let balls = ballBoxes.map { rotate180 ? Self.flip($0) : $0 }
        guard let region = Self.pixelRegion(for: rim, width: bufferWidth, height: bufferHeight) else { return nil }

        if let previousRimBox,
           abs(previousRimBox.minX - rim.minX) > 0.002 ||
           abs(previousRimBox.minY - rim.minY) > 0.002 ||
           abs(previousRimBox.width - rim.width) > 0.002 {
            reset()
        }
        previousRimBox = rim

        let plane = baseAddress.assumingMemoryBound(to: UInt8.self)
        let regionWidth = region.x1 - region.x0
        let regionHeight = region.y1 - region.y0
        var pixels = [UInt8](repeating: 0, count: outputWidth * outputHeight)
        var mask = [Bool](repeating: false, count: outputWidth * outputHeight)

        for outputY in 0..<outputHeight {
            let sourceY = min(bufferHeight - 1,
                              region.y0 + Int((Double(outputY) + 0.5) * Double(regionHeight) / Double(outputHeight)))
            let normalizedY = (CGFloat(sourceY) + 0.5) / CGFloat(bufferHeight)
            for outputX in 0..<outputWidth {
                let sourceX = min(bufferWidth - 1,
                                  region.x0 + Int((Double(outputX) + 0.5) * Double(regionWidth) / Double(outputWidth)))
                let index = outputY * outputWidth + outputX
                pixels[index] = plane[sourceY * bytesPerRow + sourceX]

                let normalizedX = (CGFloat(sourceX) + 0.5) / CGFloat(bufferWidth)
                let point = CGPoint(x: normalizedX, y: normalizedY)
                mask[index] = balls.contains { box in
                    box.insetBy(dx: -box.width * 0.2, dy: -box.height * 0.2).contains(point)
                }
            }
        }

        let previousPixels = self.previousPixels
        let previousMask = self.previousMask
        let previousTimestamp = self.previousTimestamp
        self.previousPixels = pixels
        self.previousMask = mask
        self.previousTimestamp = timestamp

        guard let previousPixels,
              let previousMask,
              let previousTimestamp,
              timestamp > previousTimestamp,
              timestamp - previousTimestamp <= 0.2 else {
            return nil
        }

        var active = 0
        var totalDifference = 0
        var counted = 0
        let pixelCount = pixels.count
        for index in 0..<pixelCount where !mask[index] && !previousMask[index] {
            let difference = abs(Int(pixels[index]) - Int(previousPixels[index]))
            totalDifference += difference
            if difference > diffThreshold { active += 1 }
            counted += 1
        }
        guard Double(counted) >= Double(pixelCount) * minimumVisibleRatio else { return nil }

        if ProcessInfo.processInfo.environment["NET_MOTION_DEBUG"] == "1" {
            let activeFraction = Double(active) / Double(counted)
            let meanDifference = Double(totalDifference) / Double(counted)
            FileHandle.standardError.write(Data(String(
                format: "NETSAMPLE t=%.2f active=%.4f mean=%.1f counted=%.2f\n",
                timestamp, activeFraction, meanDifference, Double(counted) / Double(pixelCount)
            ).utf8))
        }

        return NetMotionSample(
            timestamp: timestamp,
            activeFraction: Double(active) / Double(counted),
            meanDifference: Double(totalDifference) / Double(counted)
        )
    }

    private static func flip(_ rect: CGRect) -> CGRect {
        CGRect(x: 1 - rect.maxX, y: 1 - rect.maxY, width: rect.width, height: rect.height)
    }

    /// 篮筐正下方的窄条：宽度 = 筐宽，从篮筐下沿向下 2.5 倍筐高（至少 4% 画面高）。
    private static func pixelRegion(
        for rim: CGRect,
        width: Int,
        height: Int
    ) -> (x0: Int, y0: Int, x1: Int, y1: Int)? {
        let x0 = max(0, min(width - 1, Int(floor(rim.minX * CGFloat(width)))))
        let x1 = max(x0 + 1, min(width, Int(ceil(rim.maxX * CGFloat(width)))))
        let y0 = max(0, min(height - 1, Int(floor(rim.maxY * CGFloat(height)))))
        let regionHeight = max(0.04, rim.height * 2.5)
        let y1 = max(y0 + 1, min(height, Int(ceil((rim.maxY + regionHeight) * CGFloat(height)))))
        guard x1 > x0, y1 > y0 else { return nil }
        return (x0, y0, x1, y1)
    }
}
