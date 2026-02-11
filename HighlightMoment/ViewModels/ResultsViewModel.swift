//
//  ResultsViewModel.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/1/19.
//

import Foundation
import SwiftUI
import Combine

class ResultsViewModel: ObservableObject {
    @Published var clips: [HighlightClip] = []
    private let clipManager = ClipManager.shared
    private var cancellables = Set<AnyCancellable>()
    
    init() {
        // 监听clipManager的变化
        clips = clipManager.clips
        setupObserver()
    }
    
    private func setupObserver() {
        // 实时监听 ClipManager 的 clips 变化
        clipManager.$clips
            .receive(on: RunLoop.main)
            .sink { [weak self] newClips in
                self?.clips = newClips
            }
            .store(in: &cancellables)
    }
    
    func loadClips() {
        // 强制重新扫描磁盘，确保显示最新的文件
        clipManager.reloadClips()
        
        // 同步当前状态
        if clips != clipManager.clips {
            clips = clipManager.clips
        }
    }
}

// 扩展ClipManager以支持观察
extension ClipManager {
    func addClipObserver(_ observer: AnyObject, handler: @escaping () -> Void) {
        // 这里可以添加观察者机制，但现在我们使用简单的刷新方法
    }
}