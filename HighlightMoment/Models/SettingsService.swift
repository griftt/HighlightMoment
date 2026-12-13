//
//  SettingsService.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/02/11.
//

import SwiftUI
import VideoAnalysisSDK

class SettingsService: ObservableObject {
    static let shared = SettingsService()
    
    // MARK: - Detection Settings
    @AppStorage("detection.sensitivity") var detectionSensitivity: String = "highRecall"
    /// 进球检测阶段的篮球跟踪器："legacy" | "byteTrack" | "ocSort"
    @AppStorage("detection.ballTracker") var ballTracker: String = "ocSort"
    @AppStorage("confRim") var confRim: Double = 0.15
    @AppStorage("confBall") var confBall: Double = 0.15
    /// 两次进球判定的最短间隔；连续快攻/集锦可调低，避免漏球
    @AppStorage("detection.goalCooldownSeconds") var goalCooldown: Double = 2.5
    /// 阶段 2 未拿到穿网实锤时是否仍生成「待确认」片段（默认关闭，仅保留确认进球）
    @AppStorage("detection.emitAmbiguousGoals") var emitAmbiguousGoals: Bool = false
    /// 进球后 0.3–0.9s 复核篮网正下方的像素残余运动，用于把待确认事件升级为进球；
    /// 默认关闭：远景/顶机位下篮网读不到运动，实测会误杀真进球（mine 6 个）
    @AppStorage("detection.netMotionVerification") var netMotionVerification: Bool = false
    @AppStorage("debugMode") var debugMode: Bool = false
    
    // MARK: - Clipping Settings
    @AppStorage("clip.leadSeconds") var clipLeadSeconds: Double = 4.0
    @AppStorage("clip.trailSeconds") var clipTrailSeconds: Double = 2.0
    @AppStorage("clip.maxConcurrentExports") var clipMaxConcurrent: Int = 2
    @AppStorage("clip.exportTimeout") var clipExportTimeout: Double = 120.0
    @AppStorage("clip.groupBySession") var clipGroupBySession: Bool = true
    @AppStorage("clip.filename.includeTimestamp") var clipFilenameIncludeTimestamp: Bool = true
    @AppStorage("clip.customOutputDirectory") var customOutputDirectory: String = ""
    
    // MARK: - UI Settings
    @AppStorage("ui.dashboardMaxLogs") var dashboardMaxLogs: Int = 50
    @AppStorage("ui.logLineLimit") var logLineLimit: Int = 2
    @AppStorage("ui.autoScrollToLatest") var autoScrollToLatest: Bool = true
    @AppStorage("ui.hasSeenOnboarding") var hasSeenOnboarding: Bool = false

    // MARK: - 进球人识别与分组引擎配置
    /// "builtIn" | "gemini" | "openai_compatible"
    @AppStorage("ai.shooter.engine") var shooterEngine: String = "builtIn"
    /// 本地内置算法方案："standard" | "mask_debackground" | "clip_mask_tracking" | "team_uniform" | "full_game_tracking"
    @AppStorage("ai.shooter.localStrategy") var localShooterStrategy: String = LocalShooterStrategy.maskDebackground.rawValue
    @AppStorage("ai.gemini.enabled") var geminiEnabled: Bool = false
    @AppStorage("ai.gemini.apiKey") var geminiAPIKey: String = ""
    @AppStorage("ai.gemini.model") var geminiModel: String = "gemini-flash-latest"
    @AppStorage("ai.gemini.baseURL") var geminiBaseURL: String = "https://generativelanguage.googleapis.com"
    @AppStorage("ai.gemini.fallbackMode") var geminiFallbackMode: String = GeminiShooterConfig.FallbackMode.allClips.rawValue

    // OpenAI 兼容视觉接口配置
    @AppStorage("ai.openai.apiKey") var openAIAPIKey: String = ""
    @AppStorage("ai.openai.model") var openAIModel: String = "gpt-4o-mini"
    @AppStorage("ai.openai.baseURL") var openAIBaseURL: String = "https://api.openai.com/v1"
    
    private init() {
        // 一次性迁移：从 0.5.1/0.5.3 升级上来的本地 UserDefaults 可能残留 netMotionVerification = true，
        // 导致 0.5.4+ 仍持续把待确认打铁升级成进球；仅迁移一次，后续用户手动开启仍保留。
        let migrationKey = "detection.migratedNetMotionDefaultOff_v055"
        if !UserDefaults.standard.bool(forKey: migrationKey) {
            netMotionVerification = false
            UserDefaults.standard.set(true, forKey: migrationKey)
        }
        // 已下线的「严格」判定档一次性迁移为「均衡」，避免设置页选择器出现空白项
        if detectionSensitivity == "strict" {
            detectionSensitivity = "balanced"
        }
        // 兼容旧开关：如果之前开启了 geminiEnabled 且未写入 shooterEngine，则自动迁移到 gemini
        if geminiEnabled && shooterEngine == "builtIn" {
            shooterEngine = "gemini"
        }
        // 已下线策略的历史配置一次性迁移，避免设置页选择器出现空白项
        if localShooterStrategy == LocalShooterStrategy.fullGameTracking.rawValue
            || localShooterStrategy == LocalShooterStrategy.standard.rawValue {
            localShooterStrategy = LocalShooterStrategy.maskDebackground.rawValue
        }
        if openAIModel == "deepseek-vl2" {
            openAIModel = "gpt-4o-mini"
        }
        if openAIBaseURL == "https://api.deepseek.com" {
            openAIBaseURL = "https://api.openai.com/v1"
        }
    }

    /// 返回当前生效的本地端侧分组策略
    /// 注：已下线「全场追踪」（三套数据集加权 F1 垫底、耗时 3~5 倍）与「标准模式」（仅次于全场追踪的最弱策略，
    /// 异人合并与串号明显），历史配置一律回落为人体分割
    var activeLocalShooterStrategy: LocalShooterStrategy {
        let stored = LocalShooterStrategy(rawValue: localShooterStrategy) ?? .maskDebackground
        switch stored {
        case .fullGameTracking, .standard:
            return .maskDebackground
        default:
            return stored
        }
    }

    func makeGeminiShooterConfig() -> GeminiShooterConfig? {
        switch shooterEngine {
        case "gemini":
            let trimmed = geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return GeminiShooterConfig(
                provider: .gemini,
                apiKey: trimmed,
                model: geminiModel,
                baseURL: geminiBaseURL
            )
        case "openai_compatible":
            let trimmed = openAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return GeminiShooterConfig(
                provider: .openAICompatible,
                apiKey: trimmed,
                model: openAIModel,
                baseURL: openAIBaseURL
            )
        default:
            return nil
        }
    }
    
    /// 重置所有设置为默认值
    func resetToDefaults() {
        detectionSensitivity = "highRecall"
        ballTracker = "ocSort"
        confRim = 0.15
        confBall = 0.15
        goalCooldown = 2.5
        netMotionVerification = false
        debugMode = false
        clipLeadSeconds = 4.0
        clipTrailSeconds = 2.0
        clipMaxConcurrent = 2
        clipExportTimeout = 120.0
        clipGroupBySession = true
        clipFilenameIncludeTimestamp = true
        customOutputDirectory = ""
        dashboardMaxLogs = 50
        logLineLimit = 2
        autoScrollToLatest = true
        shooterEngine = "builtIn"
        geminiEnabled = false
        geminiModel = "gemini-flash-latest"
        geminiBaseURL = "https://generativelanguage.googleapis.com"
        geminiFallbackMode = GeminiShooterConfig.FallbackMode.allClips.rawValue
        openAIModel = "gpt-4o-mini"
        openAIBaseURL = "https://api.openai.com/v1"
    }
}
