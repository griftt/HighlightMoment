#if os(iOS)
//
//  IOSMemoryGuard.swift
//  HighlightMomentIOS
//
//  监听 iOS 内存警告通知，统一释放 CoreML 缓存模型与缩略图/头像/URL 内存缓存。
//

import Combine
import Foundation
import UIKit
import VideoAnalysisSDK

/// 线程安全的缩略图内存缓存（NSCache 驱动，响应内存告警全量释放）
final class IOSThumbnailCache: @unchecked Sendable {
    static let shared = IOSThumbnailCache()

    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.name = "com.highlightmoment.ios.thumbnailCache"
        c.countLimit = 120
        c.totalCostLimit = 48 * 1024 * 1024
        return c
    }()

    private init() {}

    func image(forRelativePath path: String) -> UIImage? {
        cache.object(forKey: path as NSString)
    }

    func setImage(_ image: UIImage, forRelativePath path: String) {
        let cost = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
        cache.setObject(image, forKey: path as NSString, cost: max(1, cost))
    }

    func removeAll() {
        cache.removeAllObjects()
    }

    static func image(forRelativePath path: String) -> UIImage? {
        shared.image(forRelativePath: path)
    }

    static func setImage(_ image: UIImage, forRelativePath path: String) {
        shared.setImage(image, forRelativePath: path)
    }

    static func removeAll() {
        shared.removeAll()
    }
}

/// 线程安全的球员头像内存缓存（NSCache 驱动，响应内存告警全量释放）
final class IOSAvatarImageCache: @unchecked Sendable {
    static let shared = IOSAvatarImageCache()

    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.name = "com.highlightmoment.ios.avatarCache"
        c.countLimit = 60
        c.totalCostLimit = 16 * 1024 * 1024
        return c
    }()

    private init() {}

    func image(forRelativePath path: String) -> UIImage? {
        cache.object(forKey: path as NSString)
    }

    func setImage(_ image: UIImage, forRelativePath path: String) {
        let cost = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
        cache.setObject(image, forKey: path as NSString, cost: max(1, cost))
    }

    func removeAll() {
        cache.removeAllObjects()
    }

    static func image(forRelativePath path: String) -> UIImage? {
        shared.image(forRelativePath: path)
    }

    static func setImage(_ image: UIImage, forRelativePath path: String) {
        shared.setImage(image, forRelativePath: path)
    }

    static func removeAll() {
        shared.removeAll()
    }
}

/// iOS 内存警告守护器：监听 `UIApplication.didReceiveMemoryWarningNotification`，
/// 调用 `VideoAnalysisSDK.clearModelCache()` 并清理缩略图/头像/URL 内存缓存。
final class IOSMemoryGuard: ObservableObject, @unchecked Sendable {
    static let shared = IOSMemoryGuard()

    @Published private(set) var lastMemoryWarningDate: Date?
    @Published private(set) var memoryWarningCount: Int = 0

    private let notificationCenter: NotificationCenter
    private let clearModelCacheHandler: () -> Void
    private let clearImageCachesHandler: () -> Void
    private let lock = NSLock()
    private var observer: NSObjectProtocol?

    init(
        notificationCenter: NotificationCenter = .default,
        clearModelCache: @escaping () -> Void = { VideoAnalysisSDK.clearModelCache() },
        clearImageCaches: @escaping () -> Void = {
            IOSThumbnailCache.removeAll()
            IOSAvatarImageCache.removeAll()
            AvatarImageCache.removeAll()
            URLCache.shared.removeAllCachedResponses()
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    ClipManager.shared.clearThumbnailMemoryCache()
                }
            } else {
                Task { @MainActor in
                    ClipManager.shared.clearThumbnailMemoryCache()
                }
            }
        }
    ) {
        self.notificationCenter = notificationCenter
        self.clearModelCacheHandler = clearModelCache
        self.clearImageCachesHandler = clearImageCaches
    }

    deinit {
        stop()
    }

    var isObserving: Bool {
        lock.lock()
        defer { lock.unlock() }
        return observer != nil
    }

    /// 开始监听系统内存警告通知（幂等）
    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard observer == nil else { return }
        observer = notificationCenter.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.handleMemoryWarning()
        }
    }

    /// 停止监听系统内存警告通知
    func stop() {
        lock.lock()
        let token = observer
        observer = nil
        lock.unlock()
        if let token {
            notificationCenter.removeObserver(token)
        }
    }

    /// 立即执行内存警告清理流程
    func handleMemoryWarning() {
        clearModelCacheHandler()
        clearImageCachesHandler()
        let now = Date()
        if Thread.isMainThread {
            lastMemoryWarningDate = now
            memoryWarningCount += 1
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.lastMemoryWarningDate = now
                self?.memoryWarningCount += 1
            }
        }
    }
}
#endif
