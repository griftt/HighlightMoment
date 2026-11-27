//
//  RimMarkSet.swift
//  HighlightMoment
//
//  多帧篮筐标注集合：逐帧记录、中位数合并、一致性检查、质量分级。
//

import Foundation
import CoreGraphics

struct RimMarkSet: Equatable {

    struct Mark: Equatable {
        let time: TimeInterval
        let box: RimMarkBox
    }

    /// 标注质量等级
    enum Tier: Int, Comparable {
        case none = 0
        case usable = 1
        case standard = 2
        case excellent = 3
        case perfect = 4

        static func < (lhs: Tier, rhs: Tier) -> Bool { lhs.rawValue < rhs.rawValue }

        /// 进入该等级所需的标注张数
        var threshold: Int {
            switch self {
            case .none: return 0
            case .usable: return 1
            case .standard: return RimMarkSet.standardCount
            case .excellent: return RimMarkSet.excellentCount
            case .perfect: return RimMarkSet.perfectCount
            }
        }
    }

    // 质量门槛（标注张数）：达到标准档才允许继续
    static let standardCount = 3
    static let excellentCount = 8
    static let perfectCount = 12
    /// 手动标注页提供的候选帧数量
    static let suggestedFrames = 16

    /// 一致性容忍：各帧框中心偏离中位中心超过该比例即视为标注差异过大
    static let consistencyTolerance: CGFloat = 0.05

    private(set) var marks: [Mark] = []

    var count: Int { marks.count }
    var isEmpty: Bool { marks.isEmpty }

    mutating func set(_ box: RimMarkBox, at time: TimeInterval) {
        if let index = index(for: time) {
            marks[index] = Mark(time: time, box: box)
        } else {
            marks.append(Mark(time: time, box: box))
        }
    }

    mutating func remove(at time: TimeInterval) {
        guard let index = index(for: time) else { return }
        marks.remove(at: index)
    }

    /// 丢弃区间外的标注（用户缩小分析范围后调用）
    mutating func prune(to range: ClosedRange<TimeInterval>) {
        marks.removeAll { !range.contains($0.time) }
    }

    func box(at time: TimeInterval) -> RimMarkBox? {
        guard let index = index(for: time) else { return nil }
        return marks[index].box
    }

    var tier: Tier {
        if count == 0 { return .none }
        if count < Self.standardCount { return .usable }
        if count < Self.excellentCount { return .standard }
        if count < Self.perfectCount { return .excellent }
        return .perfect
    }

    /// 下一等级；已完美返回 nil
    var nextTier: Tier? {
        switch tier {
        case .none, .usable: return .standard
        case .standard: return .excellent
        case .excellent: return .perfect
        case .perfect: return nil
        }
    }

    /// 距下一等级还差几张；已完美返回 0
    var marksToNextTier: Int {
        guard let target = nextTier else { return 0 }
        return max(0, target.threshold - count)
    }

    /// 所有标注逐边取中位数合并成一个框
    var mergedBox: RimMarkBox? {
        guard !marks.isEmpty else { return nil }
        let minX = median(marks.map { $0.box.rect.minX })
        let minY = median(marks.map { $0.box.rect.minY })
        let maxX = median(marks.map { $0.box.rect.maxX })
        let maxY = median(marks.map { $0.box.rect.maxY })
        let rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        return RimMarkBox(rect: rect)
    }

    /// 各帧框中心是否都靠近中位中心
    var isConsistent: Bool {
        guard count >= 2, let merged = mergedBox else { return true }
        let cx = merged.rect.midX
        let cy = merged.rect.midY
        return marks.allSatisfy { mark in
            hypot(mark.box.rect.midX - cx, mark.box.rect.midY - cy) <= Self.consistencyTolerance
        }
    }

    private func index(for time: TimeInterval) -> Int? {
        marks.firstIndex { abs($0.time - time) < 0.01 }
    }

    private func median(_ values: [CGFloat]) -> CGFloat {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count % 2 == 0 {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }
}
