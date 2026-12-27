#if os(iOS)
//
//  IOSThermalThrottleMonitor.swift
//  HighlightMoment
//

import Foundation
import Combine

/// 监听设备热状态变化，并在高温降频时提供推荐跳帧与节流状态
@MainActor
final class IOSThermalThrottleMonitor: ObservableObject {
    static let shared = IOSThermalThrottleMonitor()

    @Published private(set) var level: IOSThermalLevel
    @Published private(set) var isThrottling: Bool

    private var observer: NSObjectProtocol?
    private let processInfo: ProcessInfo
    private let notificationCenter: NotificationCenter
    private let thermalStateProvider: () -> ProcessInfo.ThermalState

    init(
        processInfo: ProcessInfo = .processInfo,
        notificationCenter: NotificationCenter = .default,
        thermalStateProvider: (() -> ProcessInfo.ThermalState)? = nil
    ) {
        self.processInfo = processInfo
        self.notificationCenter = notificationCenter
        let resolvedProvider = thermalStateProvider ?? { processInfo.thermalState }
        self.thermalStateProvider = resolvedProvider
        let initial = IOSThermalLevel(processThermalState: resolvedProvider())
        self.level = initial
        self.isThrottling = initial.isThrottling

        let observedObject: Any? = thermalStateProvider == nil ? processInfo : nil
        self.observer = notificationCenter.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: observedObject,
            queue: nil
        ) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.refresh()
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.refresh()
                }
            }
        }
    }

    deinit {
        if let observer {
            notificationCenter.removeObserver(observer)
        }
    }

    func refresh() {
        let updated = IOSThermalLevel(processThermalState: thermalStateProvider())
        if updated != level {
            level = updated
        }
        let throttling = updated.isThrottling
        if throttling != isThrottling {
            isThrottling = throttling
        }
    }

    func recommendedFrameSkip(base: Int) -> Int {
        level.recommendedFrameSkip(base: base)
    }
}
#endif
