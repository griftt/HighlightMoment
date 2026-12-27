#if os(iOS)
//
//  IOSImportModels.swift
//  HighlightMoment
//

import Foundation
import CoreGraphics
import VideoAnalysisSDK

/// iOS 沙盒容器内相对路径解析工具（严禁持久化绝对容器 UUID 路径）
enum IOSAppPaths {
    static var appSupportRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("HighlightMomentIOS", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    static var importsDirectory: URL {
        let dir = appSupportRoot.appendingPathComponent("Imports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var clipsDirectory: URL {
        let dir = appSupportRoot.appendingPathComponent("Clips", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var exportsCacheDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("HighlightMomentExports", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    static func relativePath(for url: URL) -> String {
        let rootPath = appSupportRoot.resolvingSymlinksInPath().standardizedFileURL.path
        let targetPath = url.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        if targetPath.hasPrefix(prefix) {
            return String(targetPath.dropFirst(prefix.count))
        }
        return url.lastPathComponent
    }

    static func resolve(relativePath: String) -> URL {
        let trimmed = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else { return appSupportRoot }
        return appSupportRoot.appendingPathComponent(trimmed, isDirectory: false)
    }
}

enum IOSSourceKind: String, Codable, Sendable, Equatable {
    case photos
    case files
}

struct IOSVideoSegment: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    var relativePath: String
    var fileName: String
    var duration: TimeInterval
    var startTime: Double
    var endTime: Double
    var sourceKind: IOSSourceKind

    init(
        id: UUID = UUID(),
        relativePath: String,
        fileName: String,
        duration: TimeInterval,
        startTime: Double = 0,
        endTime: Double? = nil,
        sourceKind: IOSSourceKind
    ) {
        self.id = id
        self.relativePath = relativePath
        self.fileName = fileName
        self.duration = max(0, duration)
        self.startTime = max(0, startTime)
        let resolvedEnd = endTime ?? duration
        self.endTime = max(self.startTime, min(resolvedEnd, max(0, duration)))
        self.sourceKind = sourceKind
    }

    var resolvedURL: URL {
        IOSAppPaths.resolve(relativePath: relativePath)
    }

    var effectiveStartTime: Double {
        max(0, min(startTime, duration))
    }

    var effectiveEndTime: Double {
        let candidate = endTime > 0 ? endTime : duration
        return max(effectiveStartTime, min(candidate, duration))
    }

    var effectiveDuration: TimeInterval {
        max(0, effectiveEndTime - effectiveStartTime)
    }
}

struct IOSStudioImportDraft: Equatable, Sendable {
    var sessionName: String
    var segments: [IOSVideoSegment]
    var mergeAsSameGame: Bool
    var rotate180: Bool
    var cameraMode: CameraMode

    init(
        sessionName: String = IOSStudioImportDraft.defaultSessionName(),
        segments: [IOSVideoSegment],
        mergeAsSameGame: Bool = true,
        rotate180: Bool = false,
        cameraMode: CameraMode = CameraMode(rawValue: SettingsService.shared.cameraMode) ?? .fixed
    ) {
        self.sessionName = sessionName
        self.segments = segments
        self.mergeAsSameGame = mergeAsSameGame
        self.rotate180 = rotate180
        self.cameraMode = cameraMode
    }

    var totalEffectiveDuration: TimeInterval {
        segments.reduce(0) { $0 + $1.effectiveDuration }
    }

    static func defaultSessionName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return "Game_\(formatter.string(from: date))"
    }
}

enum IOSThermalLevel: String, Codable, Sendable, Equatable, Comparable {
    case nominal
    case fair
    case serious
    case critical

    init(processThermalState: ProcessInfo.ThermalState) {
        switch processThermalState {
        case .nominal:
            self = .nominal
        case .fair:
            self = .fair
        case .serious:
            self = .serious
        case .critical:
            self = .critical
        @unknown default:
            self = .nominal
        }
    }

    private var severityOrder: Int {
        switch self {
        case .nominal: return 0
        case .fair: return 1
        case .serious: return 2
        case .critical: return 3
        }
    }

    static func < (lhs: IOSThermalLevel, rhs: IOSThermalLevel) -> Bool {
        lhs.severityOrder < rhs.severityOrder
    }

    func recommendedFrameSkip(base: Int) -> Int {
        let safeBase = max(1, base)
        switch self {
        case .nominal, .fair:
            return safeBase
        case .serious:
            return safeBase + 1
        case .critical:
            return safeBase + 2
        }
    }

    var isThrottling: Bool {
        self == .serious || self == .critical
    }

    var localizedKey: String {
        switch self {
        case .nominal: return "ios_thermal_nominal"
        case .fair: return "ios_thermal_fair"
        case .serious: return "ios_thermal_serious"
        case .critical: return "ios_thermal_critical"
        }
    }
}

struct IOSAnalysisCheckpoint: Codable, Sendable, Equatable {
    var sessionName: String
    var segments: [IOSVideoSegment]
    var currentSegmentIndex: Int
    var lastProcessedTime: TimeInterval
    var lockedRimBox: CGRect?
    var nextClipIndex: Int
    var mergeAsSameGame: Bool
    var rotate180: Bool
    var cameraModeRaw: String
    var sensitivityRaw: String
    var detectedEventTimestamps: [TimeInterval]
    var exportedClipRelativePaths: [String]
    var updatedAt: Date

    init(
        sessionName: String,
        segments: [IOSVideoSegment],
        currentSegmentIndex: Int,
        lastProcessedTime: TimeInterval,
        lockedRimBox: CGRect?,
        nextClipIndex: Int,
        mergeAsSameGame: Bool = true,
        rotate180: Bool,
        cameraModeRaw: String,
        sensitivityRaw: String,
        detectedEventTimestamps: [TimeInterval],
        exportedClipRelativePaths: [String],
        updatedAt: Date = Date()
    ) {
        self.sessionName = sessionName
        self.segments = segments
        self.currentSegmentIndex = currentSegmentIndex
        self.lastProcessedTime = lastProcessedTime
        self.lockedRimBox = lockedRimBox
        self.nextClipIndex = nextClipIndex
        self.mergeAsSameGame = mergeAsSameGame
        self.rotate180 = rotate180
        self.cameraModeRaw = cameraModeRaw
        self.sensitivityRaw = sensitivityRaw
        self.detectedEventTimestamps = detectedEventTimestamps
        self.exportedClipRelativePaths = exportedClipRelativePaths
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionName = try c.decode(String.self, forKey: .sessionName)
        segments = try c.decode([IOSVideoSegment].self, forKey: .segments)
        currentSegmentIndex = try c.decode(Int.self, forKey: .currentSegmentIndex)
        lastProcessedTime = try c.decode(TimeInterval.self, forKey: .lastProcessedTime)
        lockedRimBox = try c.decodeIfPresent(CGRect.self, forKey: .lockedRimBox)
        nextClipIndex = try c.decode(Int.self, forKey: .nextClipIndex)
        mergeAsSameGame = try c.decodeIfPresent(Bool.self, forKey: .mergeAsSameGame) ?? true
        rotate180 = try c.decode(Bool.self, forKey: .rotate180)
        cameraModeRaw = try c.decode(String.self, forKey: .cameraModeRaw)
        sensitivityRaw = try c.decode(String.self, forKey: .sensitivityRaw)
        detectedEventTimestamps = try c.decodeIfPresent([TimeInterval].self, forKey: .detectedEventTimestamps) ?? []
        exportedClipRelativePaths = try c.decodeIfPresent([String].self, forKey: .exportedClipRelativePaths) ?? []
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}

struct IOSAnalysisProgressState: Equatable, Sendable {
    var progress: Double
    var currentSegmentIndex: Int
    var totalSegments: Int
    var currentFPS: Double
    var goalsDetected: Int
    var estimatedRemainingSeconds: TimeInterval?
    var stageKey: String
    var isKeepAwakeActive: Bool
    var isPaused: Bool
    var thermalLevel: IOSThermalLevel

    static let idle = IOSAnalysisProgressState(
        progress: 0,
        currentSegmentIndex: 0,
        totalSegments: 0,
        currentFPS: 0,
        goalsDetected: 0,
        estimatedRemainingSeconds: nil,
        stageKey: "ios_analysis_stage_init",
        isKeepAwakeActive: false,
        isPaused: false,
        thermalLevel: .nominal
    )
}

struct IOSSessionSummary: Equatable, Sendable {
    let sessionName: String
    let goalsDetected: Int
    let elapsedSeconds: TimeInterval
    let averageFPS: Double
    let exportedClipCount: Int
}

struct IOSAnalyzedClipPayload: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let sessionName: String
    let relativeVideoPath: String
    let clipNumber: Int
    let duration: TimeInterval
    let timestamp: TimeInterval
    let goalTimestamp: TimeInterval
    let leadTime: TimeInterval
    let trailTime: TimeInterval
    let rotate180: Bool
    let verdict: GoalVerdict

    init(
        id: UUID = UUID(),
        sessionName: String,
        relativeVideoPath: String,
        clipNumber: Int,
        duration: TimeInterval,
        timestamp: TimeInterval,
        goalTimestamp: TimeInterval,
        leadTime: TimeInterval,
        trailTime: TimeInterval,
        rotate180: Bool,
        verdict: GoalVerdict
    ) {
        self.id = id
        self.sessionName = sessionName
        self.relativeVideoPath = relativeVideoPath
        self.clipNumber = clipNumber
        self.duration = duration
        self.timestamp = timestamp
        self.goalTimestamp = goalTimestamp
        self.leadTime = leadTime
        self.trailTime = trailTime
        self.rotate180 = rotate180
        self.verdict = verdict
    }
}
#endif
