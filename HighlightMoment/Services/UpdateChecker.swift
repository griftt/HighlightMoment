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
    static let repositorySlug = "griftt/HighlightMoment"

    /// 版本清单地址，支持两种格式：
    /// 1) GitHub Releases API（`.../releases/latest`，优先取 `.dmg` 资产）
    /// 2) 自定义 JSON：`{ "version": "1.0.0", "downloadURL": "https://...", "notes": "..." }`
    static let defaultManifestURL = URL(string: "https://api.github.com/repos/\(repositorySlug)/releases/latest")!

    /// API 兜底：GitHub 的 Atom feed 不受 60 次/小时匿名配额限制
    static let defaultReleaseFeedURL = URL(string: "https://github.com/\(repositorySlug)/releases.atom")!

    /// 发布脚本固定产物名：HighlightMoment-<version>.dmg
    static let assetNamePrefix = "HighlightMoment"

    /// 本地调试 / 内测时可以覆盖清单地址（正式使用不会写入该 key）
    static let manifestURLOverrideKey = "update.manifestURL"

    static let requestTimeout: TimeInterval = 6
    static let fallbackRequestTimeout: TimeInterval = 6
    static let headRequestTimeout: TimeInterval = 4
    /// 整条链路（API → Atom → HEAD 探测）的总预算
    static let totalTimeout: TimeInterval = requestTimeout + fallbackRequestTimeout + headRequestTimeout + 2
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

    /// Atom feed 兜底入口：资产名可推导且 HEAD 探测通过才直连下载，否则退回发布页
    static func fromFeed(
        entry: ReleaseFeedEntry,
        repository: String,
        directDownloadAvailable: Bool
    ) -> UpdateManifest {
        if directDownloadAvailable,
           let direct = directDownloadURL(tag: entry.tag, repository: repository) {
            return UpdateManifest(
                version: entry.tag,
                downloadURL: direct,
                notes: nil,
                isDirectDownload: true
            )
        }
        return UpdateManifest(
            version: entry.tag,
            downloadURL: entry.htmlURL,
            notes: nil,
            isDirectDownload: false
        )
    }

    /// 按发布脚本的命名规则推导 DMG 地址
    static func directDownloadURL(tag: String, repository: String) -> URL? {
        var version = tag
        if version.first == "v" || version.first == "V" {
            version.removeFirst()
        }
        guard !version.isEmpty, VersionNumber(version) != nil else { return nil }

        let raw = "https://github.com/\(repository)/releases/download/\(tag)/\(UpdateConfig.assetNamePrefix)-\(version).dmg"
        guard let url = URL(string: raw), url.scheme == "https" else { return nil }
        return url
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

// MARK: - Atom feed

/// GitHub Releases Atom feed 中的一条发布记录
struct ReleaseFeedEntry: Equatable {
    let tag: String
    let htmlURL: URL
}

enum ReleaseFeedParser {
    /// 只取 feed 里的第一条 entry（最新发布）
    static func latestEntry(from data: Data) -> ReleaseFeedEntry? {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { return nil }
        return delegate.entry
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        private(set) var entry: ReleaseFeedEntry?
        private var isInsideFirstEntry = false
        private var alternateLink: String?

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            guard entry == nil else { return }

            if elementName == "entry" {
                isInsideFirstEntry = true
            } else if elementName == "link",
                      isInsideFirstEntry,
                      attributeDict["rel"] == "alternate" {
                alternateLink = attributeDict["href"]
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            guard elementName == "entry", isInsideFirstEntry, entry == nil else { return }
            isInsideFirstEntry = false

            guard let alternateLink,
                  let url = URL(string: alternateLink),
                  url.scheme == "https" else { return }

            // https://github.com/<owner>/<repo>/releases/tag/v0.2.1
            let tag = url.lastPathComponent
            guard !tag.isEmpty else { return }
            entry = ReleaseFeedEntry(tag: tag, htmlURL: url)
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
    /// 总预算覆盖「API → Atom → HEAD 探测」整条链路。
    private static func loadManifest(from url: URL, userAgentVersion: String) async -> UpdateManifest? {
        await withTaskGroup(of: UpdateManifest?.self) { group in
            group.addTask {
                await fetchManifest(from: url, userAgentVersion: userAgentVersion)
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(UpdateConfig.totalTimeout * 1_000_000_000))
                return nil
            }
            let manifest = await group.next() ?? nil
            group.cancelAll()
            return manifest
        }
    }

    /// 先走 GitHub API；限流（403）、无网络或响应异常时退回 Atom feed。
    /// 匿名 API 只有 60 次/小时，多个客户端共用一个出口 IP 时很容易被限流。
    private static func fetchManifest(from url: URL, userAgentVersion: String) async -> UpdateManifest? {
        if let manifest = await fetchAPIManifest(from: url, userAgentVersion: userAgentVersion) {
            return manifest
        }
        // 自定义清单（本地调试/内测）失败时不回退，避免拿到官方版本干扰验收
        guard url == UpdateConfig.defaultManifestURL else { return nil }
        return await fetchFeedManifest(userAgentVersion: userAgentVersion)
    }

    private static func fetchAPIManifest(from url: URL, userAgentVersion: String) async -> UpdateManifest? {
        guard let data = await fetchData(
            from: url,
            accept: "application/vnd.github+json",
            timeout: UpdateConfig.requestTimeout,
            userAgentVersion: userAgentVersion
        ) else {
            return nil
        }
        return UpdateManifest.decode(from: data)
    }

    private static func fetchFeedManifest(userAgentVersion: String) async -> UpdateManifest? {
        guard let data = await fetchData(
            from: UpdateConfig.defaultReleaseFeedURL,
            accept: "application/atom+xml",
            timeout: UpdateConfig.fallbackRequestTimeout,
            userAgentVersion: userAgentVersion
        ), let entry = ReleaseFeedParser.latestEntry(from: data) else {
            return nil
        }

        var directAvailable = false
        if let direct = UpdateManifest.directDownloadURL(
            tag: entry.tag,
            repository: UpdateConfig.repositorySlug
        ) {
            directAvailable = await canDownload(direct, userAgentVersion: userAgentVersion)
        }

        return UpdateManifest.fromFeed(
            entry: entry,
            repository: UpdateConfig.repositorySlug,
            directDownloadAvailable: directAvailable
        )
    }

    private static func fetchData(
        from url: URL,
        accept: String,
        timeout: TimeInterval,
        userAgentVersion: String
    ) async -> Data? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout + 2
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration)

        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("\(UpdateConfig.userAgent)/\(userAgentVersion)", forHTTPHeaderField: "User-Agent")

        defer { session.invalidateAndCancel() }

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            return nil
        }
        return data
    }

    /// 确认兜底推导出的 DMG 地址真实存在，避免把用户送到 404
    private static func canDownload(_ url: URL, userAgentVersion: String) async -> Bool {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = UpdateConfig.headRequestTimeout
        configuration.timeoutIntervalForResource = UpdateConfig.headRequestTimeout + 1
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration)

        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = UpdateConfig.headRequestTimeout
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("\(UpdateConfig.userAgent)/\(userAgentVersion)", forHTTPHeaderField: "User-Agent")

        defer { session.invalidateAndCancel() }

        guard let (_, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else {
            return false
        }
        return (200..<300).contains(http.statusCode)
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
