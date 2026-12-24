//
//  SecurityScopedBookmarkStore.swift
//  HighlightMoment
//
//  macOS App Sandbox 安全作用域书签管理：
//  用于持久化用户通过 NSOpenPanel 授权的目录/文件访问权限，避免重启 App 后失去读写权限。
//  在非沙盒（官网 DMG）构建下也能安全运行，不会阻断正常文件访问。
//

import Foundation

final class SecurityScopedBookmarkStore {
    static let shared = SecurityScopedBookmarkStore()

    /// 自定义导出目录书签键
    static let outputDirectoryKey = "security_bookmark.custom_output_directory"

    private let defaults: UserDefaults
    private let lock = NSLock()
    private var activeURLs: [String: URL] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// 保存用户通过 NSOpenPanel 选择的 URL 的安全作用域书签，并保持当前会话访问权限
    @discardableResult
    func saveBookmark(for url: URL, key: String) -> Bool {
        #if os(macOS)
        do {
            let data = try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            defaults.set(data, forKey: key)
            replaceActiveURL(url, forKey: key)
            return true
        } catch {
            // 非沙盒环境或某些临时卷可能不支持 .withSecurityScope，静默降级
            print("⚠️ SecurityScopedBookmarkStore 保存书签失败 (\(key)): \(error.localizedDescription)")
            return false
        }
        #else
        return false
        #endif
    }

    /// 恢复已保存的安全作用域书签并开启访问权限（通常在 App 启动读取目录前调用）
    @discardableResult
    func restoreBookmark(forKey key: String) -> URL? {
        #if os(macOS)
        guard let data = defaults.data(forKey: key) else { return nil }
        var isStale = false
        do {
            let url = try URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            replaceActiveURL(url, forKey: key)
            if isStale {
                _ = saveBookmark(for: url, key: key)
            }
            return url
        } catch {
            print("⚠️ SecurityScopedBookmarkStore 恢复书签失败 (\(key)): \(error.localizedDescription)")
            return nil
        }
        #else
        return nil
        #endif
    }

    /// 清除书签并释放安全作用域访问权限
    func clearBookmark(forKey key: String) {
        defaults.removeObject(forKey: key)
        lock.lock()
        let previous = activeURLs.removeValue(forKey: key)
        lock.unlock()
        previous?.stopAccessingSecurityScopedResource()
    }

    /// 在单次闭包内临时开启安全作用域访问，结束后自动释放
    func withScopedAccess<T>(to url: URL, _ body: () throws -> T) rethrows -> T {
        let granted = url.startAccessingSecurityScopedResource()
        defer {
            if granted {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return try body()
    }

    private func replaceActiveURL(_ url: URL, forKey key: String) {
        let granted = url.startAccessingSecurityScopedResource()
        lock.lock()
        let previous = activeURLs[key]
        if granted {
            activeURLs[key] = url
        } else {
            activeURLs.removeValue(forKey: key)
        }
        lock.unlock()
        if let previous, previous != url {
            previous.stopAccessingSecurityScopedResource()
        }
    }
}
