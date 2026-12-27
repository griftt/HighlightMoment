import Foundation
import Testing
@testable import HighlightMomentIOS

@MainActor
struct ThermalThrottleMonitorTests {
    @Test("模拟 .nominal -> .serious -> .critical -> .fair 切换，节流档位正确降级与恢复")
    func thermalStateTransitionsDowngradeAndRecover() {
        let center = NotificationCenter()
        var simulatedState: ProcessInfo.ThermalState = .nominal

        let monitor = IOSThermalThrottleMonitor(
            notificationCenter: center,
            thermalStateProvider: { simulatedState }
        )

        // 1. 初始 .nominal：不节流，保持基础跳帧
        #expect(monitor.level == .nominal)
        #expect(monitor.isThrottling == false)
        #expect(monitor.recommendedFrameSkip(base: 2) == 2)

        // 2. 升温至 .serious：进入降频节流，跳帧 +1
        simulatedState = .serious
        center.post(name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        #expect(monitor.level == .serious)
        #expect(monitor.isThrottling == true)
        #expect(monitor.recommendedFrameSkip(base: 2) == 3)

        // 3. 升温至 .critical：重度节流，跳帧 +2
        simulatedState = .critical
        center.post(name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        #expect(monitor.level == .critical)
        #expect(monitor.isThrottling == true)
        #expect(monitor.recommendedFrameSkip(base: 2) == 4)

        // 4. 降温恢复至 .fair：解除节流，恢复基础跳帧
        simulatedState = .fair
        center.post(name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        #expect(monitor.level == .fair)
        #expect(monitor.isThrottling == false)
        #expect(monitor.recommendedFrameSkip(base: 2) == 2)
    }

    @Test("热状态严重度排序与基础跳帧下限保护")
    func thermalLevelSeverityAndBaseFrameSkipFloor() {
        #expect(IOSThermalLevel.nominal < IOSThermalLevel.fair)
        #expect(IOSThermalLevel.fair < IOSThermalLevel.serious)
        #expect(IOSThermalLevel.serious < IOSThermalLevel.critical)

        // base <= 0 时自动钳位到 1
        #expect(IOSThermalLevel.nominal.recommendedFrameSkip(base: 0) == 1)
        #expect(IOSThermalLevel.serious.recommendedFrameSkip(base: 0) == 2)
        #expect(IOSThermalLevel.critical.recommendedFrameSkip(base: -3) == 3)
    }
}
