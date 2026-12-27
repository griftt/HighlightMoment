//
//  LiveVisionModels.swift
//  HighlightMoment
//
//  实时识别可视化纯模型：画面适配、进球抓拍卡片与事件/片段归并规则（跨端可编译，不依赖 AppKit）
//

import Foundation
import CoreGraphics
import VideoAnalysisSDK

// MARK: - 画面适配（aspect-fit letterbox 坐标换算）

enum AspectFit {
    /// 将任意尺寸视频按 aspect-fit 放入容器后的实际绘制矩形
    static func rect(videoSize: CGSize, in container: CGSize) -> CGRect {
        guard videoSize.width > 0, videoSize.height > 0,
              container.width > 0, container.height > 0 else {
            return .zero
        }
        let scale = min(container.width / videoSize.width, container.height / videoSize.height)
        let width = videoSize.width * scale
        let height = videoSize.height * scale
        return CGRect(
            x: (container.width - width) * 0.5,
            y: (container.height - height) * 0.5,
            width: width,
            height: height
        )
    }

    /// 按宽高比计算 aspect-fit 矩形
    static func rect(videoAspect: CGFloat, in container: CGSize) -> CGRect {
        guard videoAspect > 0, videoAspect.isFinite,
              container.width > 0, container.height > 0 else {
            return .zero
        }
        let containerAspect = container.width / container.height
        if videoAspect >= containerAspect {
            let width = container.width
            let height = width / videoAspect
            return CGRect(x: 0, y: (container.height - height) * 0.5, width: width, height: height)
        } else {
            let height = container.height
            let width = height * videoAspect
            return CGRect(x: (container.width - width) * 0.5, y: 0, width: width, height: height)
        }
    }

    /// 归一化（左上原点）矩形 → 实际像素矩形
    static func pixelRect(normalized: CGRect, in fitRect: CGRect) -> CGRect {
        CGRect(
            x: fitRect.minX + normalized.minX * fitRect.width,
            y: fitRect.minY + normalized.minY * fitRect.height,
            width: normalized.width * fitRect.width,
            height: normalized.height * fitRect.height
        )
    }

    /// 归一化（左上原点）点 → 实际像素点
    static func pixelPoint(normalized: CGPoint, in fitRect: CGRect) -> CGPoint {
        CGPoint(
            x: fitRect.minX + normalized.x * fitRect.width,
            y: fitRect.minY + normalized.y * fitRect.height
        )
    }
}

// MARK: - 抓拍卡片模型

enum GoalClipState: Equatable {
    case capturing
    case exporting
    case ready(URL, TimeInterval)
    case failed

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}

struct CapturedGoalItem: Identifiable {
    let id: UUID
    let key: String
    let index: Int?
    let timestamp: TimeInterval
    var verdict: GoalVerdict
    var frame: PlatformImage?
    var clipURL: URL?
    var clipDuration: TimeInterval?
    var state: GoalClipState
    /// 是否已完成飞入落位（由 HUD 飞入层在落点/降级时置 true）
    var isLanded: Bool

    init(
        id: UUID = UUID(),
        key: String,
        index: Int?,
        timestamp: TimeInterval,
        verdict: GoalVerdict,
        frame: PlatformImage? = nil,
        clipURL: URL? = nil,
        clipDuration: TimeInterval? = nil,
        state: GoalClipState = .exporting,
        isLanded: Bool = false
    ) {
        self.id = id
        self.key = key
        self.index = index
        self.timestamp = timestamp
        self.verdict = verdict
        self.frame = frame
        self.clipURL = clipURL
        self.clipDuration = clipDuration
        self.state = state
        self.isLanded = isLanded
    }
}

// MARK: - 抓拍 / 事件 / 片段归并（纯 reducer，便于单测）

enum GoalCaptureReducer {

    static func makeKey(index: Int?, timestamp: TimeInterval) -> String {
        if let index {
            return "idx-\(index)"
        }
        return String(format: "ts-%.3f", timestamp)
    }

    /// SDK 抓拍先到（本地模式）：插入或升级已有卡片
    static func upsertCapture(_ items: inout [CapturedGoalItem], capture: GoalCapturedFrame) {
        let key = makeKey(index: capture.index, timestamp: capture.timestamp)
        let image = capture.image.map { PlatformImage.from(cgImage: $0) }

        if let idx = items.firstIndex(where: { $0.key == key || $0.index == capture.index }) {
            items[idx].verdict = capture.verdict
            if let image {
                items[idx].frame = image
            }
            if case .capturing = items[idx].state {
                items[idx].state = .exporting
            }
            return
        }

        let item = CapturedGoalItem(
            key: key,
            index: capture.index,
            timestamp: capture.timestamp,
            verdict: capture.verdict,
            frame: image,
            state: .exporting,
            isLanded: false
        )
        items.insert(item, at: 0)
    }

    /// `.eventDetected` 到达：命中同 index 抓拍项则合并；AI 模式无抓拍时按时间戳兜底新建
    static func upsertEvent(
        _ items: inout [CapturedGoalItem],
        index: Int?,
        timestamp: TimeInterval,
        verdict: GoalVerdict,
        fallbackImage: PlatformImage?
    ) {
        let key = makeKey(index: index, timestamp: timestamp)

        let matchIndex = items.firstIndex { item in
            if item.key == key { return true }
            if let index, item.index == index { return true }
            if index == nil, abs(item.timestamp - timestamp) <= 0.01 { return true }
            return false
        }

        if let idx = matchIndex {
            items[idx].verdict = verdict
            if items[idx].frame == nil, let fallbackImage {
                items[idx].frame = fallbackImage
            }
            if case .capturing = items[idx].state {
                items[idx].state = .exporting
            }
            return
        }

        let item = CapturedGoalItem(
            key: key,
            index: index,
            timestamp: timestamp,
            verdict: verdict,
            frame: fallbackImage,
            state: .exporting,
            isLanded: false
        )
        items.insert(item, at: 0)
    }

    /// 片段导出完成：优先 index 精确匹配，其次时间戳容差，最后兜底最早未就绪项
    static func attachClip(_ items: inout [CapturedGoalItem], clip: ClipResult) {
        var idx = items.firstIndex { $0.index == clip.index && !$0.state.isReady }
        if idx == nil {
            idx = items.firstIndex { abs($0.timestamp - clip.timestamp) <= 0.01 && !$0.state.isReady }
        }
        if idx == nil {
            idx = items.firstIndex { !$0.state.isReady }
        }
        guard let idx else { return }
        items[idx].clipURL = clip.url
        items[idx].clipDuration = clip.duration
        items[idx].state = .ready(clip.url, clip.duration)
    }

    /// 批次结束 / 停止 / 出错：仍未就绪的卡片标记失败，避免永远「剪辑中」
    static func markFailedUnresolved(_ items: inout [CapturedGoalItem]) {
        for idx in items.indices where !items[idx].state.isReady && !items[idx].state.isFailed {
            items[idx].state = .failed
        }
    }
}
