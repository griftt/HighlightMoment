//
//  UpdateChecker.swift
//  HighlightMoment
//
//  轻量更新检查：读取本机 CFBundleShortVersionString，请求版本清单，
//  比对后暴露「有新版本 / 下载中 / 已下载」等状态。应用未上架 App Store，
//  因此更新提示与下载都由应用自己完成。
//

import Foundation
import AppKit
import Combine

// MARK: - 配置

enum UpdateConfig {
    /// 版本清单地址，支持两种格式：
    /// 1) GitHub Releases API（`.../releases/latest`，优先取 `.dmg` 资产）
    /// 2) 自定义 JSON：`{ "version": "1.0.0", "downloadURL": "https://...", "notes": "..." }`
    static let defaultManifestURL = URL(string: "https://api.github.com/repos/griftt/HighlightMoment/releases/latest")!

    /// 本地调试 / 内测时可以覆盖清单地址（正式使用不会写入该 key）
    static let manifestURLOverrideKey = "update.manifestURL"

    static let requestTimeout: TimeInterval = 10
    static let userAgent = "HighlightMoment"
}

// MARK: - 版本号比对

/// 只关心数字段的版本号，`v1.2.0`、`1.2`、`1.2.0-beta.3` 都能比较。
struct VersionNumber: Comparable, Equatable {
    private let components: [Int]

    init?(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.first == "v" || text.first == "V" {
            text.removeFirst()
        }
        // 忽略预发布/构建后缀：1.2.0-beta.3 → 1.2.0
        if let cut = text.firstIndex(where: { $0 == "-" || $0 == "+" }) {
            text = String(text[text.startIndex..<cut])
        }
        guard !text.isEmpty else { return nil }

        var parts: [Int] = []
        for component in text.split(separator: ".") {
            let digits = component.prefix { $0.isNumber }
            guard !digits.isEmpty, let value = Int(digits) else { return nil }
            parts.append(value)
        }
        while parts.count > 1, parts.last == 0 {
            parts.removeLast()
        }
        components = parts
    }

    static func < (lhs: VersionNumber, rhs: VersionNumber) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for index in 0..<count {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right { return left < right }
        }
        return false
    }
}

// MARK: - 版本清单

struct UpdateManifest: Equatable, Sendable {
    let version: String
    let downloadURL: URL
    let notes: String?
    /// 为 false 时说明拿到的只是发布页地址，点击应打开浏览器而不是下载文件
    let isDirectDownload: Bool

    static func decode(from data: Data) -> UpdateManifest? {
        guard let dto = try? JSONDecoder().decode(ManifestDTO.self, from: data) else {
            return nil
        }

        let rawVersion = dto.version ?? dto.tagName
        guard let version = rawVersion?.trimmingCharacters(in: .whitespacesAndNewlines),
              !version.isEmpty else {
            return nil
        }

        let asset = dto.assets?.first { $0.name.lowercased().hasSuffix(".dmg") } ?? dto.assets?.first
        let directLink = dto.downloadURL ?? asset?.browserDownloadURL
        let link = directLink ?? dto.htmlURL

        guard let link,
              let url = URL(string: link),
              url.scheme == "https" else {
            return nil
        }

        return UpdateManifest(
            version: version,
            downloadURL: url,
            notes: dto.notes ?? dto.body,
            isDirectDownload: directLink != nil
        )
    }

    private struct ManifestDTO: Decodable {
        let version: String?
        let downloadURL: String?
        let notes: String?
        let body: String?
        let tagName: String?
        let htmlURL: String?
        let assets: [Asset]?

        struct Asset: Decodable {
            let name: String
            let browserDownloadURL: String

            enum CodingKeys: String, CodingKey {
                case name
                case browserDownloadURL = "browser_download_url"
            }
        }

        enum CodingKeys: String, CodingKey {
            case version
            case downloadURL
            case notes
            case body
            case assets
            case tagName = "tag_name"
            case htmlURL = "html_url"
        }
    }
}

// MARK: - 检查器

@MainActor
final class UpdateChecker: ObservableObject {

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(UpdateManifest)
        case downloading(UpdateManifest, progress: Double?)
        case downloaded(UpdateManifest, fileURL: URL)
        case failed
    }

    static let shared = UpdateChecker()

    @Published private(set) var state: State = .idle

    let currentVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    let currentBuild: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"

    private var checkTask: Task<Void, Never>?
    private var downloadSession: URLSession?
    private var downloadDelegate: DownloadDelegate?

    private var manifestURL: URL {
        if let raw = UserDefaults.standard.string(forKey: UpdateConfig.manifestURLOverrideKey),
           let url = URL(string: raw), url.scheme == "https" {
            return url
        }
        return UpdateConfig.defaultManifestURL
    }

    /// 有新版本（含下载中、已下载）时返回对应清单
    var manifest: UpdateManifest? {
        switch state {
        case .available(let manifest),
             .downloading(let manifest, _),
             .downloaded(let manifest, _):
            return manifest
        default:
            return nil
        }
    }

    // MARK: 检查

    func checkIfNeeded() {
        #if DEBUG
        // 本地验收用：HM_UPDATE_STATE=available|downloading|downloaded 可强制展示对应状态
        if let forced = Self.debugForcedState {
            state = forced
            return
        }
        #endif
        guard case .idle = state else { return }
        checkForUpdates()
    }

    #if DEBUG
    private static var debugForcedState: State? {
        guard let raw = ProcessInfo.processInfo.environment["HM_UPDATE_STATE"]?.lowercased() else {
            return nil
        }
        let manifest = UpdateManifest(
            version: "0.1.0",
            downloadURL: URL(string: "https://example.com/HighlightMoment-0.1.0.dmg")!,
            notes: nil,
            isDirectDownload: true
        )
        switch raw {
        case "available": return .available(manifest)
        case "downloading": return .downloading(manifest, progress: 0.42)
        case "downloaded":
            return .downloaded(manifest, fileURL: URL(fileURLWithPath: "/tmp/HighlightMoment-0.1.0.dmg"))
        default: return nil
        }
    }
    #endif

    func checkForUpdates() {
        switch state {
        case .checking, .downloading, .downloaded:
            return
        default:
            break
        }

        checkTask?.cancel()
        state = .checking

        let localVersion = currentVersion
        let url = manifestURL
        checkTask = Task { [weak self] in
            let manifest = await Self.loadManifest(from: url, userAgentVersion: localVersion)
            guard !Task.isCancelled, let self else { return }
            self.checkTask = nil

            guard let manifest,
                  let remote = VersionNumber(manifest.version),
                  let local = VersionNumber(localVersion) else {
                self.state = .failed
                return
            }
            self.state = remote > local ? .available(manifest) : .upToDate
        }
    }

    /// 兜底超时：DNS/连接卡住时 URLSession 自身的 timeout 不一定能及时生效，
    /// 这里用任务组和 sleep 竞速，保证界面不会一直停在「检查中」。
    private static func loadManifest(from url: URL, userAgentVersion: String) async -> UpdateManifest? {
        await withTaskGroup(of: UpdateManifest?.self) { group in
            group.addTask {
                await fetchManifest(from: url, userAgentVersion: userAgentVersion)
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(UpdateConfig.requestTimeout * 1_000_000_000))
                return nil
            }
            let manifest = await group.next() ?? nil
            group.cancelAll()
            return manifest
        }
    }

    private static func fetchManifest(from url: URL, userAgentVersion: String) async -> UpdateManifest? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = UpdateConfig.requestTimeout
        configuration.timeoutIntervalForResource = UpdateConfig.requestTimeout + 2
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration)

        var request = URLRequest(url: url)
        request.timeoutInterval = UpdateConfig.requestTimeout
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("\(UpdateConfig.userAgent)/\(userAgentVersion)", forHTTPHeaderField: "User-Agent")

        defer { session.invalidateAndCancel() }

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            return nil
        }
        return UpdateManifest.decode(from: data)
    }

    // MARK: 下载

    func downloadUpdate() {
        guard case .available(let manifest) = state else { return }

        // 只有发布页地址时交给浏览器处理
        guard manifest.isDirectDownload else {
            NSWorkspace.shared.open(manifest.downloadURL)
            return
        }

        state = .downloading(manifest, progress: 0)

        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60 * 30

        let delegate = DownloadDelegate(
            version: manifest.version,
            onProgress: { [weak self] progress in
                Task { @MainActor in
                    guard let self, case .downloading(let current, _) = self.state else { return }
                    self.state = .downloading(current, progress: progress)
                }
            },
            onFinish: { [weak self] result in
                Task { @MainActor in
                    guard let self else { return }
                    self.downloadSession = nil
                    self.downloadDelegate = nil
                    switch result {
                    case .success(let fileURL):
                        self.state = .downloaded(manifest, fileURL: fileURL)
                    case .failure:
                        self.state = .available(manifest)
                    }
                }
            }
        )

        downloadDelegate = delegate
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        downloadSession = session
        session.downloadTask(with: manifest.downloadURL).resume()
    }

    func openDownloadedFile() {
        guard case .downloaded(_, let fileURL) = state else { return }
        NSWorkspace.shared.open(fileURL)
    }
}

// MARK: - 下载代理

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let version: String
    private let onProgress: @Sendable (Double?) -> Void
    private let onFinish: @Sendable (Result<URL, Error>) -> Void

    private var movedFileURL: URL?
    private var moveError: Error?

    init(
        version: String,
        onProgress: @escaping @Sendable (Double?) -> Void,
        onFinish: @escaping @Sendable (Result<URL, Error>) -> Void
    ) {
        self.version = version
        self.onProgress = onProgress
        self.onFinish = onFinish
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else {
            onProgress(nil)
            return
        }
        let progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        onProgress(min(max(progress, 0), 1))
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // 系统会在本方法返回后删除临时文件，必须同步搬走
        do {
            let destination = try Self.destinationURL(for: downloadTask, version: version)
            let manager = FileManager.default
            if manager.fileExists(atPath: destination.path) {
                try manager.removeItem(at: destination)
            }
            try manager.moveItem(at: location, to: destination)
            movedFileURL = destination
        } catch {
            moveError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        if let error {
            onFinish(.failure(error))
        } else if let movedFileURL {
            onFinish(.success(movedFileURL))
        } else {
            onFinish(.failure(moveError ?? URLError(.cannotCreateFile)))
        }
    }

    private static func destinationURL(for task: URLSessionDownloadTask, version: String) throws -> URL {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")

        var ext = task.originalRequest?.url?.pathExtension ?? ""
        if ext.isEmpty {
            ext = task.response?.suggestedFilename?.split(separator: ".").last.map(String.init) ?? "dmg"
        }
        let safeVersion = version.replacingOccurrences(of: "/", with: "-")
        return downloads.appendingPathComponent("HighlightMoment-\(safeVersion).\(ext)")
    }
}
