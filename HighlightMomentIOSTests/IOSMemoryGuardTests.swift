import Foundation
import Testing
import UIKit
import VideoAnalysisSDK
@testable import HighlightMomentIOS

struct IOSMemoryGuardTests {
    @Test("收到系统内存警告通知时触发模型缓存清理与缩略图/头像缓存清理回调")
    func memoryWarningTriggersModelAndImageCacheClear() {
        let center = NotificationCenter()
        var modelClearCount = 0
        var imageClearCount = 0

        let guardInstance = IOSMemoryGuard(
            notificationCenter: center,
            clearModelCache: {
                VideoAnalysisSDK.clearModelCache()
                modelClearCount += 1
            },
            clearImageCaches: {
                imageClearCount += 1
            }
        )

        #expect(guardInstance.isObserving == false)
        guardInstance.start()
        guardInstance.start() // 重复调用保持幂等
        #expect(guardInstance.isObserving == true)

        center.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        #expect(modelClearCount == 1)
        #expect(imageClearCount == 1)

        guardInstance.stop()
        #expect(guardInstance.isObserving == false)

        center.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        #expect(modelClearCount == 1)
        #expect(imageClearCount == 1)
    }

    @Test("App 启动后共享 IOSMemoryGuard 已自动挂载并可安全响应默认清理")
    func sharedMemoryGuardIsActiveAtAppLaunch() {
        #expect(IOSMemoryGuard.shared.isObserving == true)

        // 验证默认清理路径（含 VideoAnalysisSDK.clearModelCache 与 AvatarImageCache/ClipManager 清理）可安全执行
        let center = NotificationCenter()
        var sdkClearExecuted = false
        let defaultLikeGuard = IOSMemoryGuard(
            notificationCenter: center,
            clearModelCache: {
                VideoAnalysisSDK.clearModelCache()
                sdkClearExecuted = true
            }
        )
        defaultLikeGuard.start()
        center.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        defaultLikeGuard.stop()

        #expect(sdkClearExecuted == true)
    }
}
