//
//  GoalFlightGeometry.swift
//  HighlightMoment
//
//  进球抓拍卡从实时预览画面飞入审核台托盘的纯几何（二次贝塞尔 + 尺寸/旋转插值）
//

import Foundation
import CoreGraphics

struct GoalFlightPose: Equatable {
    let center: CGPoint
    let size: CGSize
    let rotation: Double
}

/// 飞入动效三拍节奏参数：0.25s 起飞蓄力 + 1.30s 长弧滑行 + 落位弹簧
enum GoalFlightTiming {
    static let liftOffDuration: TimeInterval = 0.25
    static let flightDuration: TimeInterval = 1.30
    static let totalDuration: TimeInterval = liftOffDuration + flightDuration
    static let staggerDelay: TimeInterval = 0.35
    static let trailSpan: CGFloat = 0.22
    static let landingSpringResponse: Double = 0.50
    static let landingSpringDamping: Double = 0.80

    /// 三次贝塞尔缓动，对应 timingCurve(0.22, 0.0, 0.18, 1.0)
    static func arcEase(_ t: CGFloat) -> CGFloat {
        let x = max(0, min(1, t))
        guard x > 0, x < 1 else { return x }
        var low: CGFloat = 0
        var high: CGFloat = 1
        for _ in 0..<20 {
            let mid = (low + high) * 0.5
            let sample = cubicBezierSample(mid, p1: 0.22, p2: 0.18)
            if sample < x {
                low = mid
            } else {
                high = mid
            }
        }
        let s = (low + high) * 0.5
        return max(0, min(1, cubicBezierSample(s, p1: 0.0, p2: 1.0)))
    }

    private static func cubicBezierSample(_ t: CGFloat, p1: CGFloat, p2: CGFloat) -> CGFloat {
        let u = 1 - t
        return 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t
    }
}

enum GoalFlightGeometry {

    /// 向上拱起的默认控制点偏移（负值 = 屏幕坐标向上）
    static func defaultLift(distance: CGFloat) -> CGFloat {
        -min(220, max(120, distance * 0.22))
    }

    static func controlPoint(from start: CGPoint, to end: CGPoint, lift: CGFloat) -> CGPoint {
        let dx = end.x - start.x
        return CGPoint(
            x: (start.x + end.x) * 0.5 + dx * 0.06,
            y: (start.y + end.y) * 0.5 + lift
        )
    }

    static func point(from start: CGPoint, control: CGPoint, to end: CGPoint, t: CGFloat) -> CGPoint {
        let clamped = max(0, min(1, t))
        let u = 1 - clamped
        return CGPoint(
            x: u * u * start.x + 2 * u * clamped * control.x + clamped * clamped * end.x,
            y: u * u * start.y + 2 * u * clamped * control.y + clamped * clamped * end.y
        )
    }

    /// progress 0 → 1 的飞行姿态：起点精确等于预览画面矩形，终点精确等于托盘落点矩形
    static func pose(
        t: CGFloat,
        startRect: CGRect,
        endRect: CGRect,
        lift: CGFloat,
        direction: CGFloat
    ) -> GoalFlightPose {
        let clamped = max(0, min(1, t))
        let p0 = CGPoint(x: startRect.midX, y: startRect.midY)
        let p2 = CGPoint(x: endRect.midX, y: endRect.midY)
        let ctrl = controlPoint(from: p0, to: p2, lift: lift)
        let center = point(from: p0, control: ctrl, to: p2, t: clamped)

        let width = startRect.width + (endRect.width - startRect.width) * clamped
        let height = startRect.height + (endRect.height - startRect.height) * clamped
        // 中段轻微「被抓起」膨胀
        let bump = 1.0 + 0.05 * CGFloat(sin(Double.pi * Double(clamped)))
        let rotation = Double(direction) * 5.0 * Double(1 - clamped)

        return GoalFlightPose(
            center: center,
            size: CGSize(width: width * bump, height: height * bump),
            rotation: rotation
        )
    }
}
