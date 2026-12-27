//
//  SessionGroupingCoordinator.swift
//  HighlightMoment
//
//  全局进球人识别互斥锁：任意线程/页面切换下同一时间最多只有 1 个识别任务运行。
//

import Foundation

final class SessionGroupingCoordinator: @unchecked Sendable {
    static let shared = SessionGroupingCoordinator()
    private let lock = NSLock()
    private var isRunning = false

    func tryAcquire() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !isRunning else { return false }
        isRunning = true
        return true
    }

    func release() {
        lock.lock()
        isRunning = false
        lock.unlock()
    }
}
