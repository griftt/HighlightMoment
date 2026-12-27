//
//  UIConfig.swift
//  HighlightMoment
//
//  UI 配置
//  管理界面显示相关的配置参数

import Foundation
import SwiftUI

/// UI 配置
struct UIConfig {
    
    // MARK: - Dashboard 配置
    
    /// Dashboard 日志显示的最大条数
    /// 超过此数量的旧日志将被移除，避免内存占用过大
    static var dashboardMaxLogs: Int {
        get { SettingsService.shared.dashboardMaxLogs }
        set { SettingsService.shared.dashboardMaxLogs = newValue }
    }
    
    /// 日志行数限制
    /// 单条日志最多显示的行数
    static var logLineLimit: Int {
        get { SettingsService.shared.logLineLimit }
        set { SettingsService.shared.logLineLimit = newValue }
    }
    
    /// 是否自动滚动到最新日志
    static var autoScrollToLatest: Bool {
        get { SettingsService.shared.autoScrollToLatest }
        set { SettingsService.shared.autoScrollToLatest = newValue }
    }
    
    // MARK: - 进度显示配置
    
    /// 进度更新频率（秒）
    static var progressUpdateInterval: TimeInterval = 0.5
    
    /// 是否显示详细进度信息
    static var showDetailedProgress: Bool = true
    
    // MARK: - 剪辑显示配置
    
    /// 剪辑缩略图大小
    static var clipThumbnailSize: CGSize = CGSize(width: 160, height: 90)
    
    /// 每行显示的剪辑数量
    static var clipsPerRow: Int = 4
    
    // MARK: - 动画配置
    
    /// 界面动画时长
    static var animationDuration: TimeInterval = 0.3
    
    /// 是否启用动画
    static var animationsEnabled: Bool = true
    
    // MARK: - 颜色配置
    
    /// 高亮日志颜色
    static var highlightLogColor: Color = .brandOrange
    
    /// 普通日志颜色
    static var normalLogColor: Color = .gray
    
    /// 错误日志颜色
    static var errorLogColor: Color = .red
    
    // MARK: - 预设配置
    
    /// 紧凑模式（显示更少信息）
    static func applyCompactMode() {
        dashboardMaxLogs = 50
        logLineLimit = 1
        showDetailedProgress = false
        clipsPerRow = 6
    }
    
    /// 详细模式（显示更多信息）
    static func applyDetailedMode() {
        dashboardMaxLogs = 200
        logLineLimit = 3
        showDetailedProgress = true
        clipsPerRow = 3
    }
    
    /// 默认模式
    static func applyDefaultMode() {
        dashboardMaxLogs = 100
        logLineLimit = 2
        showDetailedProgress = true
        clipsPerRow = 4
    }
}

// MARK: - AppStorage 扩展

extension UIConfig {
    
    /// 从 UserDefaults 加载配置
    static func loadFromUserDefaults() {
        // 配置已由 SettingsService 接管，此处保留为空实现以兼容旧代码调用
    }
    
    /// 保存配置到 UserDefaults
    static func saveToUserDefaults() {
        // 配置已由 SettingsService 接管，此处保留为空实现以兼容旧代码调用
    }
}
