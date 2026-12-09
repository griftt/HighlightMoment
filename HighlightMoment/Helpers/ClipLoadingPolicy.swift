//
//  ClipLoadingPolicy.swift
//  HighlightMoment
//
//  加载策略：限制启动时的缩略图预取数量，避免 1000 片段一次性解码。
//

import Foundation

enum ClipLoadingPolicy {
    static let thumbnailLimit = 24

    static func prefetchThumbnailCount(for total: Int) -> Int {
        min(thumbnailLimit, max(0, total))
    }
}
