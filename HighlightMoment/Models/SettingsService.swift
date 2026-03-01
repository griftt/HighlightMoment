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
    @AppStorage("confRim") var confRim: Double = 0.15
    @AppStorage("confBall") var confBall: Double = 0.15
    @AppStorage("debugMode") var debugMode: Bool = true
    
    // MARK: - Clipping Settings
    @AppStorage("clip.leadSeconds") var clipLeadSeconds: Double = 4.0
    @AppStorage("clip.trailSeconds") var clipTrailSeconds: Double = 2.0
    @AppStorage("clip.maxConcurrentExports") var clipMaxConcurrent: Int = 2
    @AppStorage("clip.exportTimeout") var clipExportTimeout: Double = 120.0
    @AppStorage("clip.groupBySession") var clipGroupBySession: Bool = true
    @AppStorage("clip.filename.includeTimestamp") var clipFilenameIncludeTimestamp: Bool = true
    
    // MARK: - UI Settings
    @AppStorage("ui.dashboardMaxLogs") var dashboardMaxLogs: Int = 5
    @AppStorage("ui.logLineLimit") var logLineLimit: Int = 2
    @AppStorage("ui.autoScrollToLatest") var autoScrollToLatest: Bool = true
    
    private init() {}
    
    /// 重置所有设置为默认值
    func resetToDefaults() {
        confRim = 0.15
        confBall = 0.15
        debugMode = true
        clipLeadSeconds = 4.0
        clipTrailSeconds = 2.0
        clipMaxConcurrent = 2
        clipExportTimeout = 120.0
        clipGroupBySession = true
        clipFilenameIncludeTimestamp = true
        dashboardMaxLogs = 5
        logLineLimit = 2
        autoScrollToLatest = true
    }
}
