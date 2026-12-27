#if os(iOS)
//
//  IOSPlayerGroupingService.swift
//  HighlightMoment
//
//  iOS V1 端侧进球人识别与聚类分组服务（纯离线 CoreML + 释放内存 + 全局互斥锁）
//

import Foundation
import SwiftUI
import VideoAnalysisSDK

@MainActor
final class IOSPlayerGroupingService: ObservableObject {
    static let shared = IOSPlayerGroupingService()

    @Published private(set) var isRunning: Bool = false
    @Published private(set) var activeSession: String?
    @Published private(set) var progressDone: Int = 0
    @Published private(set) var progressTotal: Int = 0
    @Published private(set) var lastError: String?

    private var activeTask: Task<Void, Never>?
    private var activeRunID: UUID?
    private var tasksByID: [UUID: Task<Void, Never>] = [:]

    private init() {}

    func groupSession(
        _ sessionName: String,
        replaceManual: Bool = false,
        store: IOSLibraryStore? = nil
    ) async {
        let libraryStore = store ?? IOSLibraryStore.shared
        let targetClips = libraryStore.clips(inSession: sessionName)
        guard !targetClips.isEmpty else {
            let message = IOSLocalization.t("ios_grouping_err_no_clips")
            lastError = message
            libraryStore.markGroupingFailed(sessionName: sessionName, message: message)
            return
        }

        guard let detectorURL = Self.resolveBundledModelURL(name: "best"),
              let poseURL = Self.resolveBundledModelURL(name: "yolo11n-pose"),
              let reidURL = Self.resolveBundledModelURL(name: "osnet_x1_0_msmt17") else {
            let message = IOSLocalization.t("ios_grouping_err_model_missing")
            lastError = message
            libraryStore.markGroupingFailed(sessionName: sessionName, message: message)
            return
        }

        let actionModelURL = Self.resolveBundledModelURL(name: "shooting_action")
        let dinoModelURL = Self.resolveBundledModelURL(name: "dinov2_vits14")
        let localStrategy = SettingsService.shared.activeLocalShooterStrategy

        let inputs: [ClipGroupingInput] = Self.makeGroupingInputs(from: targetClips)

        guard !inputs.isEmpty else {
            let message = IOSLocalization.t("ios_grouping_err_no_clips")
            lastError = message
            libraryStore.markGroupingFailed(sessionName: sessionName, message: message)
            return
        }

        lastError = nil
        libraryStore.markGroupingQueued(sessionName: sessionName)

        let runID = UUID()
        let workerTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            guard SessionGroupingCoordinator.shared.tryAcquire() else {
                let busyMessage = IOSLocalization.t("ios_grouping_err_busy")
                await MainActor.run {
                    self.tasksByID.removeValue(forKey: runID)
                    self.lastError = busyMessage
                    libraryStore.markGroupingFailed(sessionName: sessionName, message: busyMessage)
                }
                return
            }
            defer { SessionGroupingCoordinator.shared.release() }

            await MainActor.run {
                self.activeRunID = runID
                self.activeTask = self.tasksByID[runID]
                self.isRunning = true
                self.activeSession = sessionName
                self.progressDone = 0
                self.progressTotal = inputs.count
                libraryStore.updateGroupingProgress(sessionName: sessionName, done: 0, total: inputs.count)
            }

            defer {
                Task { @MainActor in
                    self.tasksByID.removeValue(forKey: runID)
                    guard self.activeRunID == runID else { return }
                    self.isRunning = false
                    self.activeSession = nil
                    self.activeTask = nil
                    self.activeRunID = nil
                }
            }

            do {
                try Task.checkCancellation()

                // 开始分组前先清理检测阶段常驻的 best CoreML 模型缓存，释放 6GB 设备内存峰值
                IOSV1Policy.prepareMemoryForShooterGrouping()

                let config = IOSV1Policy.makeShooterGroupingConfig(
                    similarityThreshold: 0.78,
                    frameStride: 2,
                    overlapReviewThreshold: 0.15,
                    requestedGeminiConfig: nil,
                    localStrategy: localStrategy,
                    requestedLowMemorySerialLoading: true
                )

                let result: ShooterGroupingResult
                do {
                    var service: ShooterGroupingService? = try ShooterGroupingService(
                        detectorModelURL: detectorURL,
                        poseModelURL: poseURL,
                        reidModelURL: reidURL,
                        actionModelURL: actionModelURL,
                        dinoModelURL: dinoModelURL,
                        config: config
                    )

                    let groupedResult = await service?.groupClips(inputs) { done, total in
                        Task { @MainActor in
                            guard self.activeRunID == runID else { return }
                            self.progressDone = done
                            self.progressTotal = total
                            libraryStore.updateGroupingProgress(sessionName: sessionName, done: done, total: total)
                        }
                    }

                    // 完成后立即置空释放 ShooterGroupingService 并清空 CoreML 模型缓存
                    service = nil
                    VideoAnalysisSDK.clearModelCache()
                    result = groupedResult ?? ShooterGroupingResult(items: [], groupCount: 0)
                }

                try Task.checkCancellation()

                let avatarRelativePaths = Self.persistAvatarImages(
                    from: result,
                    sessionName: sessionName
                )

                await MainActor.run {
                    guard self.activeRunID == runID else { return }
                    libraryStore.applyGroupingResult(
                        result,
                        forSession: sessionName,
                        replaceManual: replaceManual,
                        avatarRelativePathsByClipId: avatarRelativePaths
                    )
                }
            } catch is CancellationError {
                await MainActor.run {
                    guard self.activeRunID == runID else { return }
                    libraryStore.markGroupingFailed(
                        sessionName: sessionName,
                        message: IOSLocalization.t("ios_common_cancel")
                    )
                }
            } catch {
                let message = error.localizedDescription
                await MainActor.run {
                    guard self.activeRunID == runID else { return }
                    self.lastError = message
                    libraryStore.markGroupingFailed(sessionName: sessionName, message: message)
                }
            }
        }

        tasksByID[runID] = workerTask
        if activeRunID == nil {
            activeRunID = runID
            activeTask = workerTask
        }
        await workerTask.value
    }

    func cancel() {
        activeTask?.cancel()
        tasksByID.values.forEach { $0.cancel() }
    }

    // MARK: - Helpers

    /// 将 iOS 持久化片段映射为分组输入（与 macOS ResultsViewModel 的字段透传对齐）。
    /// 仅保留磁盘上仍存在的切片文件。
    nonisolated static func makeGroupingInputs(from clips: [IOSClipItem]) -> [ClipGroupingInput] {
        clips.compactMap { clip in
            let url = clip.videoURL
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return makeGroupingInput(for: clip)
        }
    }

    nonisolated static func makeGroupingInput(for clip: IOSClipItem) -> ClipGroupingInput {
        ClipGroupingInput(
            clipId: clip.id.uuidString,
            videoURL: clip.videoURL,
            goalTimestampInClip: clip.leadTime,
            sourceVideoURL: clip.sourceVideoURL,
            sourceGoalTimestamp: clip.goalTimestamp,
            rotate180: clip.rotate180,
            rimAnchor: makeRimAnchor(from: clip.rimBox)
        )
    }

    /// 由已锁定的篮筐框推导归一化中心锚点；无效/缺失时安全回退为 nil。
    nonisolated static func makeRimAnchor(from rimBox: CGRect?) -> CGPoint? {
        guard let rimBox,
              rimBox.width.isFinite, rimBox.height.isFinite,
              rimBox.width > 0, rimBox.height > 0 else {
            return nil
        }
        let anchor = CGPoint(x: rimBox.midX, y: rimBox.midY)
        guard anchor.x.isFinite, anchor.y.isFinite else { return nil }
        return anchor
    }

    private nonisolated static func resolveBundledModelURL(name: String) -> URL? {
        let extensions = ["mlmodelc", "mlpackage"]
        let subdirs: [String?] = [nil, "Models"]
        for ext in extensions {
            for subdir in subdirs {
                if let subdir {
                    if let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: subdir) {
                        return url
                    }
                } else if let url = Bundle.main.url(forResource: name, withExtension: ext) {
                    return url
                }
            }
        }
        return nil
    }

    private nonisolated static func persistAvatarImages(
        from result: ShooterGroupingResult,
        sessionName: String
    ) -> [UUID: String] {
        let safeSession = sanitizeComponent(sessionName)
        let avatarsDir = IOSAppPaths.appSupportRoot
            .appendingPathComponent("Avatars", isDirectory: true)
            .appendingPathComponent(safeSession, isDirectory: true)
        try? FileManager.default.createDirectory(at: avatarsDir, withIntermediateDirectories: true)

        var map: [UUID: String] = [:]
        for item in result.items {
            guard let uuid = UUID(uuidString: item.clipId),
                  let data = item.avatarJPEGData,
                  !data.isEmpty else {
                continue
            }
            let fileURL = avatarsDir.appendingPathComponent("\(uuid.uuidString).jpg")
            do {
                try data.write(to: fileURL, options: .atomic)
                map[uuid] = IOSAppPaths.relativePath(for: fileURL)
            } catch {
                continue
            }
        }
        return map
    }

    private nonisolated static func sanitizeComponent(_ value: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:*?\"<>|\\")
        let cleaned = value.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !cleaned.allSatisfy({ $0 == "." }) else {
            return "default"
        }
        return String(cleaned.prefix(40))
    }
}
#endif
