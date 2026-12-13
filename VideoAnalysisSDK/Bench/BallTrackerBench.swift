//
//  BallTrackerBench.swift
//  BallTrackerBench
//
//  整片进球检测回归：同一视频 + 同一配置，只切换篮球跟踪器
//
//  用法：
//    swift run BallTrackerBench \
//      --video /path/video.MP4 \
//      --model /path/best.mlpackage \
//      --tracker legacy|byteTrack|ocSort \
//      --out /path/result.json \
//      [--start 0] [--end 600] [--frame-skip 2] [--conf 0.15]
//      [--rim x,y,w,h] [--debug] [--net-motion]
//
//  --rim 传入手动锁定的归一化篮筐框（App 里手动标框的场次必须传，否则自动校准可能失败）。
//  --net-motion 开启篮网像素复核（与 App 设置默认一致），会过滤篮下横穿误检并延迟约 0.9s 出事件。
//

import Foundation
import CoreML
import VideoAnalysisSDK

struct BenchEvent: Codable {
    let t: Double
    let verdict: String
    let stage2Outcome: String?
    let stage1Passed: Bool?
    let entryOffset: Double?
}

struct BenchOutput: Codable {
    let video: String
    let tracker: String
    let startTime: Double?
    let endTime: Double?
    let elapsedSeconds: Double
    let processedFrames: Int
    let averageFPS: Double
    let events: [BenchEvent]
}

final class Collector {
    var events: [BenchEvent] = []
}

final class ProgressPrinter {
    private var lastPercent = -1

    func update(_ progress: Double) {
        let percent = min(100, max(0, Int(progress * 100)))
        guard percent != lastPercent else { return }
        lastPercent = percent
        FileHandle.standardError.write("progress \(percent)%\n".data(using: .utf8)!)
    }
}

private func parseArguments() -> [String: String] {
    var result: [String: String] = [:]
    var index = 1
    let arguments = CommandLine.arguments
    while index < arguments.count {
        let key = arguments[index]
        guard key.hasPrefix("--") else {
            index += 1
            continue
        }
        let name = String(key.dropFirst(2))
        if index + 1 < arguments.count, !arguments[index + 1].hasPrefix("--") {
            result[name] = arguments[index + 1]
            index += 2
        } else {
            result[name] = "true"
            index += 1
        }
    }
    return result
}

private func fail(_ message: String) -> Never {
    FileHandle.standardError.write("error: \(message)\n".data(using: .utf8)!)
    exit(1)
}

let args = parseArguments()

guard let videoPath = args["video"] else { fail("missing --video") }
guard let modelPath = args["model"] else { fail("missing --model") }
guard let outputPath = args["out"] else { fail("missing --out") }

let trackerRaw = args["tracker"] ?? BallTrackerKind.ocSort.rawValue
guard let trackerKind = BallTrackerKind(rawValue: trackerRaw) else {
    fail("unknown --tracker \(trackerRaw); use legacy | byteTrack | ocSort")
}

let fileManager = FileManager.default
guard fileManager.fileExists(atPath: videoPath) else {
    fail("video not found: \(videoPath)")
}
guard fileManager.fileExists(atPath: modelPath) else {
    fail("model not found: \(modelPath)")
}

let modelURL = URL(fileURLWithPath: modelPath)
let compiledURL: URL
do {
    if modelURL.pathExtension == "mlmodelc" {
        compiledURL = modelURL
    } else {
        compiledURL = try MLModel.compileModel(at: modelURL)
    }
} catch {
    fail("compile model failed: \(error.localizedDescription)")
}

let mlConfiguration = MLModelConfiguration()
mlConfiguration.computeUnits = .all

let model: MLModel
do {
    model = try MLModel(contentsOf: compiledURL, configuration: mlConfiguration)
} catch {
    fail("load model failed: \(error.localizedDescription)")
}

let confidence = Float(args["conf"].flatMap(Double.init) ?? 0.15)
let frameSkip = max(1, Int(args["frame-skip"] ?? "") ?? 2)
let startTime = args["start"].flatMap(Double.init)
let endTime = args["end"].flatMap(Double.init)
let debugMode = args["debug"] != nil

let initialRimBox: CGRect? = {
    guard let raw = args["rim"] else { return nil }
    let parts = raw.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
    guard parts.count == 4 else {
        fail("--rim expects x,y,w,h (normalized 0-1)")
    }
    return CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
}()

let inferenceConfig = InferenceConfig(
    confidenceThreshold: confidence,
    nmsThreshold: 0.45,
    maxDetections: 100,
    enableMemoryOptimization: true,
    debugMode: debugMode
)

let inferenceService = CoreMLInferenceService(
    model: model,
    config: inferenceConfig
)

let analysisConfig = VideoAnalysisConfig(
    inferenceConfig: inferenceConfig,
    frameSkip: frameSkip,
    calibrationFrames: 30,
    startTime: startTime,
    endTime: endTime,
    eventWindow: 2.5,
    eventCooldown: 2.5,
    debugMode: debugMode,
    sensitivity: .highRecall,
    ballTracker: trackerKind,
    periodicRecalibrationInterval: initialRimBox == nil ? 60.0 : nil,
    initialCalibratedBox: initialRimBox,
    emitAmbiguousGoals: true,
    netMotionVerification: args["net-motion"] != nil
)

let service = VideoAnalysisService(
    inferenceService: inferenceService,
    config: analysisConfig,
    clipService: nil
)

let collector = Collector()
let progressPrinter = ProgressPrinter()
var finished = false
var completion: AnalysisResult?
var failure: Error?

let callbacks = VideoAnalysisCallbacks(
    onLog: { line in
        guard debugMode else { return }
        FileHandle.standardError.write("[sdk] \(line)\n".data(using: .utf8)!)
    },
    onProgress: { progress in
        progressPrinter.update(progress)
    },
    onEvent: { event in
        guard case let .eventDetected(timestamp, _, verdict, evidence) = event else { return }
        collector.events.append(
            BenchEvent(
                t: timestamp,
                verdict: verdict.rawValue,
                stage2Outcome: evidence?.stage2Outcome.rawValue,
                stage1Passed: evidence?.stage1Passed,
                entryOffset: evidence?.entryOffset
            )
        )
    },
    onCompletion: { result in
        completion = result
        finished = true
    },
    onError: { error in
        failure = error
        finished = true
    }
)

let startedAt = Date()
FileHandle.standardError.write(
    "running tracker=\(trackerKind.rawValue) frameSkip=\(frameSkip) start=\(startTime.map { String($0) } ?? "auto") end=\(endTime.map { String($0) } ?? "auto")\n"
        .data(using: .utf8)!
)

service.startAnalysis(
    videoURL: URL(fileURLWithPath: videoPath),
    callbacks: callbacks
)

let deadline = Date().addingTimeInterval(7200)
while !finished && Date() < deadline {
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
}
guard finished else {
    fail("analysis timed out")
}

if let failure {
    fail("analysis failed: \(failure.localizedDescription)")
}

let elapsed = max(0.001, Date().timeIntervalSince(startedAt))
let output = BenchOutput(
    video: videoPath,
    tracker: trackerKind.rawValue,
    startTime: startTime,
    endTime: endTime,
    elapsedSeconds: elapsed,
    processedFrames: completion?.totalFrames ?? 0,
    averageFPS: completion?.averageFPS ?? 0,
    events: collector.events
)

do {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(output)
    try data.write(to: URL(fileURLWithPath: outputPath))
} catch {
    fail("write output failed: \(error.localizedDescription)")
}

print(
    "tracker=\(trackerKind.rawValue) events=\(collector.events.count) "
        + "elapsed=\(String(format: "%.1f", elapsed))s "
        + "fps=\(String(format: "%.1f", output.averageFPS)) "
        + "out=\(outputPath)"
)
