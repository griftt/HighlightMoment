//
//  ResultsViewModel.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/1/19.
//

import Foundation
import SwiftUI

class ResultsViewModel: ObservableObject {
    @Published var clips: [HighlightClip] = []
    private let clipManager = ClipManager.shared
    
    init() {
        // 监听clipManager的变化
        clips = clipManager.clips
        setupObserver()
    }
    
    private func setupObserver() {
        // 监听clipManager的clips变化
        // 由于SwiftUI的@Published机制，这将在clips数组变化时自动更新
    }
    
    func loadClips() {
        DispatchQueue.main.async {
            self.clips = self.clipManager.clips
        }
    }
}

// 扩展ClipManager以支持观察
extension ClipManager {
    func addClipObserver(_ observer: AnyObject, handler: @escaping () -> Void) {
        // 这里可以添加观察者机制，但现在我们使用简单的刷新方法
    }
}