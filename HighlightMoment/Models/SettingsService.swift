//
//  SettingsService.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/02/11.
//

import SwiftUI

class SettingsService: ObservableObject {
    static let shared = SettingsService()
    
    // MARK: - Detection Settings
    @AppStorage("detection.sensitivity") var detectionSensitivity: String = "highRecall"
    @AppStorage("confRim") var confRim: Double = 0.15
    @AppStorage("confBall") var confBall: Double = 0.15
    /// 两次进球判定的最短间隔；连续快攻/集锦可调低，避免漏球
    @AppStorage("detection.goalCooldownSeconds") var goalCooldown: Double = 2.5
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
    
    private init() {}
    
    /// 重置所有设置为默认值
    func resetToDefaults() {
        detectionSensitivity = "highRecall"
        confRim = 0.15
        confBall = 0.15
        goalCooldown = 2.5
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
    }
}
