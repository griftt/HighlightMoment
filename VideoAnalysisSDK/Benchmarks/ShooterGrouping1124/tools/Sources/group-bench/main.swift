import Foundation
import CoreGraphics
import CoreML
import VideoAnalysisSDK

// MARK: - Manifest

struct ManifestClip: Codable {
    let clipId: String
    let clipNumber: Int
    let fileName: String
    let clipPath: String
    let shotInClip: Double
    let sourceVideoPath: String?
    let goalTimestamp: Double?
    let rimX: Double?
    let rimY: Double?
    let rotate180: Bool
    let duration: Double
    let currentGroup: String?
}

// MARK: - Output

struct OutputItem: Codable {
    let clipId: String
    let clipNumber: Int
    let fileName: String
    let groupId: String?
    let needsReview: Bool
    let shotTimestamp: Double?
    let bestOverlap: Double
    let avatar: String?
}

struct Output: Codable {
    let strategy: String
    let strategyTitle: String
    let detectorModelId: String
    let dinoLoaded: Bool
    let groupCount: Int
    let clipCount: Int
    let elapsedSeconds: Double
    let startedAt: String
    let finishedAt: String
    let items: [OutputItem]
}

// MARK: - Helpers

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(("[group-bench] ❌ " + message + "\n").data(using: .utf8)!)
    exit(1)
}

func log(_ message: String) {
    FileHandle.standardError.write(("[group-bench] " + message + "\n").data(using: .utf8)!)
}

func argValue(_ name: String) -> String? {
    let args = CommandLine.arguments
    guard let idx = args.firstIndex(of: name), idx + 1 < args.count else { return nil }
    return args[idx + 1]
}

func strategyTitle(_ strategy: LocalShooterStrategy) -> String {
    switch strategy {
    case .standard: return "标准模式"
    case .maskDebackground: return "人体分割"
    case .clipMaskTracking: return "掩码追踪"
    case .teamUniform: return "队服模式"
    case .fullGameTracking: return "全场追踪"
    }
}

let isoFormatter = ISO8601DateFormatter()

// MARK: - Arguments

let manifestPath = argValue("--manifest") ?? "\(FileManager.default.currentDirectoryPath)/manifest.json"
let strategyRaw = argValue("--strategy") ?? LocalShooterStrategy.standard.rawValue
let modelsDirPath = argValue("--models")
    ?? "/Users/grifftwu/IdeaProjects/HighlightMoment/build_artifacts/HighlightMoment-release.xcarchive/Products/Applications/HighlightMoment.app/Contents/Resources"
let outDirPath = argValue("--out")
    ?? (manifestPath as NSString).deletingLastPathComponent
let limit = Int(argValue("--limit") ?? "") ?? 0

guard let strategy = LocalShooterStrategy(rawValue: strategyRaw) else {
    fail("未知策略: \(strategyRaw)")
}

let modelsDir = URL(fileURLWithPath: modelsDirPath, isDirectory: true)
let outDir = URL(fileURLWithPath: outDirPath, isDirectory: true)
let resultsDir = outDir.appendingPathComponent("results", isDirectory: true)
let avatarRoot = outDir.appendingPathComponent("avatars", isDirectory: true)
try? FileManager.default.createDirectory(at: resultsDir, withIntermediateDirectories: true)
try? FileManager.default.createDirectory(at: avatarRoot, withIntermediateDirectories: true)

func modelURL(_ name: String) -> URL? {
    let url = modelsDir.appendingPathComponent("\(name).mlmodelc", isDirectory: true)
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
}

guard let detectorURL = modelURL("best") else { fail("缺少 best.mlmodelc") }
guard let poseURL = modelURL("yolo11n-pose") else { fail("缺少 yolo11n-pose.mlmodelc") }
guard let reidURL = modelURL("osnet_x1_0_msmt17") else { fail("缺少 osnet_x1_0_msmt17.mlmodelc") }
let actionURL = modelURL("shooting_action")
let dinoURL = modelURL("dinov2_vits14")

func inspectDetectorModelId(at url: URL) -> String {
    let cfg = MLModelConfiguration()
    cfg.computeUnits = .cpuOnly
    guard let m = try? MLModel(contentsOf: url, configuration: cfg) else {
        return url.lastPathComponent
    }
    let desc = m.modelDescription
    let isRaw = desc.outputDescriptionsByName.keys.contains { $0.hasPrefix("var_") || $0.contains("output") }
    let mode = isRaw ? "raw" : "nms"
    var dateStr = "unknown"
    var clsCount = "cls?"
    if let creator = desc.metadata[.creatorDefinedKey] as? [String: Any] {
        if let d = (creator["com.github.apple.coremltools.conversion_date"] as? String)
            ?? (creator["conversion_date"] as? String) {
            dateStr = d
        }
        if let names = creator["names"] as? String {
            let matches = names.components(separatedBy: ":").count - 1
            if matches > 0 { clsCount = "\(matches)cls" }
        }
    }
    return "\(url.lastPathComponent)|\(clsCount)|\(dateStr)|\(mode)"
}
let detectorModelId = inspectDetectorModelId(at: detectorURL)
log("模型目录: \(modelsDir.path)")
log("检测模型: \(detectorModelId)")
log("DINOv2: \(dinoURL == nil ? "未找到（回退 FeaturePrint）" : "已加载")")

// MARK: - Load manifest

let manifestURL = URL(fileURLWithPath: manifestPath)
guard let manifestData = try? Data(contentsOf: manifestURL) else { fail("读不到 manifest: \(manifestPath)") }
var clips: [ManifestClip]
do {
    clips = try JSONDecoder().decode([ManifestClip].self, from: manifestData)
} catch {
    fail("manifest 解析失败: \(error)")
}
clips.sort { $0.clipNumber < $1.clipNumber }
if limit > 0 { clips = Array(clips.prefix(limit)) }
guard !clips.isEmpty else { fail("manifest 为空") }

let existingClips = clips.filter { FileManager.default.fileExists(atPath: $0.clipPath) }
if existingClips.count != clips.count {
    log("⚠️ 有 \(clips.count - existingClips.count) 条片段文件不存在，将跳过")
}
guard !existingClips.isEmpty else { fail("所有片段文件都不存在") }

// MARK: - Build inputs

let inputs: [ClipGroupingInput] = existingClips.map { clip in
    let sourceURL = clip.sourceVideoPath.map { URL(fileURLWithPath: $0) }
    let rimAnchor: CGPoint? = {
        guard let x = clip.rimX, let y = clip.rimY else { return nil }
        return CGPoint(x: x, y: y)
    }()
    return ClipGroupingInput(
        clipId: clip.clipId,
        videoURL: URL(fileURLWithPath: clip.clipPath),
        goalTimestampInClip: clip.shotInClip,
        sourceVideoURL: sourceURL,
        sourceGoalTimestamp: clip.goalTimestamp,
        rotate180: clip.rotate180,
        rimAnchor: rimAnchor
    )
}

// MARK: - Run

let config = ShooterGroupingConfig(
    similarityThreshold: 0.78,
    frameStride: 2,
    overlapReviewThreshold: 0.15,
    geminiConfig: nil,
    localStrategy: strategy
)

log("开始策略: \(strategyTitle(strategy)) [\(strategy.rawValue)]，片段数: \(inputs.count)")
let started = Date()

let service: ShooterGroupingService
do {
    service = try ShooterGroupingService(
        detectorModelURL: detectorURL,
        poseModelURL: poseURL,
        reidModelURL: reidURL,
        actionModelURL: actionURL,
        dinoModelURL: dinoURL,
        config: config
    )
} catch {
    fail("模型加载失败: \(error)")
}

var lastLoggedDone = -1
let result = await service.groupClips(inputs) { done, total in
    if done == total || done == 0 || done - lastLoggedDone >= 3 {
        lastLoggedDone = done
        log("进度 \(done)/\(total)")
    }
}

let elapsed = Date().timeIntervalSince(started)
log("分组完成: \(result.groupCount) 组，耗时 \(String(format: "%.1f", elapsed))s")

// MARK: - Write avatars

let avatarDir = avatarRoot.appendingPathComponent(strategy.rawValue, isDirectory: true)
try? FileManager.default.createDirectory(at: avatarDir, withIntermediateDirectories: true)
var clipByKey: [String: ManifestClip] = [:]
for clip in existingClips { clipByKey[clip.clipId] = clip }

var outputItems: [OutputItem] = []
for item in result.items {
    let clip = clipByKey[item.clipId]
    var avatarRel: String? = nil
    if let data = item.avatarJPEGData, let clip {
        let stem = (clip.fileName as NSString).deletingPathExtension
        let name = "\(strategy.rawValue)-\(stem).jpg"
        let url = avatarDir.appendingPathComponent(name)
        if (try? data.write(to: url)) != nil {
            avatarRel = "avatars/\(strategy.rawValue)/\(name)"
        }
    }
    outputItems.append(
        OutputItem(
            clipId: item.clipId,
            clipNumber: clip?.clipNumber ?? 0,
            fileName: clip?.fileName ?? item.clipId,
            groupId: item.groupId,
            needsReview: item.needsReview,
            shotTimestamp: item.shotTimestamp,
            bestOverlap: item.bestOverlap,
            avatar: avatarRel
        )
    )
}
outputItems.sort { $0.clipNumber < $1.clipNumber }

let output = Output(
    strategy: strategy.rawValue,
    strategyTitle: strategyTitle(strategy),
    detectorModelId: detectorModelId,
    dinoLoaded: dinoURL != nil,
    groupCount: result.groupCount,
    clipCount: outputItems.count,
    elapsedSeconds: elapsed,
    startedAt: isoFormatter.string(from: started),
    finishedAt: isoFormatter.string(from: Date()),
    items: outputItems
)

// MARK: - Write JSON + JS wrapper

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
let jsonData = try encoder.encode(output)
let jsonURL = resultsDir.appendingPathComponent("\(strategy.rawValue).json")
try jsonData.write(to: jsonURL)

if let jsonString = String(data: jsonData, encoding: .utf8) {
    let js = "window.BENCH_RESULTS = window.BENCH_RESULTS || {};\nwindow.BENCH_RESULTS[\"\(strategy.rawValue)\"] = \(jsonString);\n"
    let jsURL = resultsDir.appendingPathComponent("\(strategy.rawValue).js")
    try? js.write(to: jsURL, atomically: true, encoding: .utf8)
}

log("已写入: \(jsonURL.path)")
log("完成: \(strategyTitle(strategy))")
