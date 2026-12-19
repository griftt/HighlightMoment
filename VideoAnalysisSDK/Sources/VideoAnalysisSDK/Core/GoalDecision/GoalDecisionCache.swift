//
//  GoalDecisionCache.swift
//  VideoAnalysisSDK
//
//  基于内容 SHA256 + 策略指纹的线程安全持久化缓存
//

import CryptoKit
import Foundation

public final class GoalDecisionCache: @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()
    private var entries: [String: GoalDecisionAnswer] = [:]

    public init(directory: URL? = nil) {
        let baseDir = directory ?? Self.defaultDirectory()
        self.fileURL = baseDir.appendingPathComponent("goal_decision_cache.json")
        self.entries = Self.load(from: fileURL)
    }

    public static func defaultDirectory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("VideoAnalysisSDK/GoalDecision", isDirectory: true)
    }

    public static func sha256Hex(data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func makeKey(mediaDigest: String, strategyFingerprint: String) -> String {
        let combined = Data("\(mediaDigest)|\(strategyFingerprint)".utf8)
        return sha256Hex(data: combined)
    }

    public static func digest(for media: GoalDecisionMedia) throws -> String {
        switch media {
        case .videoClip(let url, _):
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            return sha256Hex(data: data)
        case .keyframeGrid(let data, _, _):
            return sha256Hex(data: data)
        case .keyframeSequence(let frames, _):
            var hasher = SHA256()
            for frame in frames {
                hasher.update(data: frame)
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }
    }

    public func get(key: String) -> GoalDecisionAnswer? {
        lock.lock()
        defer { lock.unlock() }
        return entries[key]
    }

    public func put(key: String, answer: GoalDecisionAnswer) {
        lock.lock()
        entries[key] = answer
        let snapshot = entries
        lock.unlock()
        persist(snapshot)
    }

    private static func load(from url: URL) -> [String: GoalDecisionAnswer] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: GoalDecisionAnswer].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func persist(_ snapshot: [String: GoalDecisionAnswer]) {
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // 缓存写入失败不阻断主流程
        }
    }
}
