//
//  LivePreviewModel.swift
//  HighlightMoment
//
//  实时预览帧隔离容器：只有实时舞台与叠加层订阅，避免 10fps 帧触发根视图重绘
//

import Foundation
import Combine
import CoreGraphics
import VideoAnalysisSDK

final class LivePreviewModel: ObservableObject {
    @Published private(set) var latest: LivePreviewFrame?
    @Published private(set) var latestReceivedAt: Date?

    /// 页面不可见或暂停刷新时可临时关闭入库
    var isEnabled: Bool = true

    func ingest(_ frame: LivePreviewFrame) {
        guard isEnabled else { return }
        latest = frame
        latestReceivedAt = Date()
    }

    func reset() {
        latest = nil
        latestReceivedAt = nil
    }
}
