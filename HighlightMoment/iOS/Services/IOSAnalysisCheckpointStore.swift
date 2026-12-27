#if os(iOS)
//
//  IOSAnalysisCheckpointStore.swift
//  HighlightMoment
//

import Foundation

/// 持久化未完成的分析断点（原子写入 + 相对路径解析 + 启动文件存在性校验）
final class IOSAnalysisCheckpointStore {
    static let shared = IOSAnalysisCheckpointStore()

    private let fileURL: URL
    private let lock = NSLock()
    private let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return enc
    }()
    private let decoder: JSONDecoder = {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }()

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? IOSAppPaths.appSupportRoot.appendingPathComponent("checkpoint.json", isDirectory: false)
    }

    func save(_ checkpoint: IOSAnalysisCheckpoint) {
        lock.lock()
        defer { lock.unlock() }
        do {
            let parent = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let data = try encoder.encode(checkpoint)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            // 断点保存失败不中断主分析流程
        }
    }

    func load() -> IOSAnalysisCheckpoint? {
        lock.lock()
        defer { lock.unlock() }

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }

        do {
            let data = try Data(contentsOf: fileURL)
            var checkpoint = try decoder.decode(IOSAnalysisCheckpoint.self, from: data)

            guard !checkpoint.segments.isEmpty,
                  checkpoint.currentSegmentIndex >= 0,
                  checkpoint.currentSegmentIndex < checkpoint.segments.count else {
                try? FileManager.default.removeItem(at: fileURL)
                return nil
            }

            // 校验从当前断点起的源视频分段是否仍然存在；若缺失则丢弃失效断点
            let remainingSegments = checkpoint.segments[checkpoint.currentSegmentIndex..<checkpoint.segments.count]
            let allRemainingExist = remainingSegments.allSatisfy { segment in
                FileManager.default.fileExists(atPath: IOSAppPaths.resolve(relativePath: segment.relativePath).path)
            }
            guard allRemainingExist else {
                try? FileManager.default.removeItem(at: fileURL)
                return nil
            }

            // 过滤保留仍然存在于磁盘的已导出切片相对路径
            checkpoint.exportedClipRelativePaths = checkpoint.exportedClipRelativePaths.filter { relPath in
                FileManager.default.fileExists(atPath: IOSAppPaths.resolve(relativePath: relPath).path)
            }

            return checkpoint
        } catch {
            try? FileManager.default.removeItem(at: fileURL)
            return nil
        }
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }
}
#endif
