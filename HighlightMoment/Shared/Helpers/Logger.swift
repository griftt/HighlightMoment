//
//  Logger.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

import Foundation

/// 日志级别枚举
enum LogLevel: String {
    case info = "ℹ️ INFO"
    case warning = "⚠️ WARNING"
    case error = "❌ ERROR"
    case debug = "🐛 DEBUG"
}

/// 全局日志工具类
class Logger {
    /// 单例实例
    static let shared = Logger()
    
    /// 是否启用调试日志
    private let debugMode = true
    
    /// 日志文件路径
    private let logFilePath: URL
    
    /// 初始化方法
    private init() {
        // 获取文档目录
        let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        // 创建日志文件路径
        logFilePath = documentsDirectory.appendingPathComponent("highlightmoment.log")
        // 确保日志文件存在
        if !FileManager.default.fileExists(atPath: logFilePath.path) {
            try? "".write(to: logFilePath, atomically: true, encoding: .utf8)
        }
    }
    
    /// 记录日志
    /// - Parameters:
    ///   - message: 日志消息
    ///   - level: 日志级别
    ///   - file: 文件名
    ///   - line: 行号
    ///   - function: 函数名
    func log(_ message: String, level: LogLevel = .info, file: String = #file, line: Int = #line, function: String = #function) {
        // 只有在调试模式下才记录调试日志
        if level == .debug && !debugMode {
            return
        }
        
        // 获取当前时间
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        let timestamp = dateFormatter.string(from: Date())
        
        // 获取文件名（不包含路径）
        let fileName = (file as NSString).lastPathComponent
        
        // 构建日志消息
        let logMessage = "[\(timestamp)] [\(level.rawValue)] [\(fileName):\(line)] [\(function)] \(message)"
        
        // 打印到控制台
        print(logMessage)
        
        // 写入日志文件
        appendToLogFile(logMessage)
    }
    
    /// 将日志消息追加到日志文件
    /// - Parameter message: 日志消息
    private func appendToLogFile(_ message: String) {
        do {
            // 读取现有日志
            let existingLog = try String(contentsOf: logFilePath, encoding: .utf8)
            // 构建新日志
            let newLog = existingLog + message + "\n"
            // 写入日志文件
            try newLog.write(to: logFilePath, atomically: true, encoding: .utf8)
        } catch {
            print("❌ 无法写入日志文件: \(error)")
        }
    }
    
    /// 获取日志文件路径
    /// - Returns: 日志文件路径
    func getLogFilePath() -> URL {
        return logFilePath
    }
    
    /// 清空日志文件
    func clearLogFile() {
        do {
            try "".write(to: logFilePath, atomically: true, encoding: .utf8)
        } catch {
            print("❌ 无法清空日志文件: \(error)")
        }
    }
}

/// 便捷日志函数
/// - Parameters:
///   - message: 日志消息
///   - level: 日志级别
///   - file: 文件名
///   - line: 行号
///   - function: 函数名
func log(_ message: String, level: LogLevel = .info, file: String = #file, line: Int = #line, function: String = #function) {
    Logger.shared.log(message, level: level, file: file, line: line, function: function)
}

/// 便捷调试日志函数
/// - Parameters:
///   - message: 日志消息
///   - file: 文件名
///   - line: 行号
///   - function: 函数名
func debugLog(_ message: String, file: String = #file, line: Int = #line, function: String = #function) {
    Logger.shared.log(message, level: .debug, file: file, line: line, function: function)
}

/// 便捷警告日志函数
/// - Parameters:
///   - message: 日志消息
///   - file: 文件名
///   - line: 行号
///   - function: 函数名
func warningLog(_ message: String, file: String = #file, line: Int = #line, function: String = #function) {
    Logger.shared.log(message, level: .warning, file: file, line: line, function: function)
}

/// 便捷错误日志函数
/// - Parameters:
///   - message: 日志消息
///   - file: 文件名
///   - line: 行号
///   - function: 函数名
func errorLog(_ message: String, file: String = #file, line: Int = #line, function: String = #function) {
    Logger.shared.log(message, level: .error, file: file, line: line, function: function)
}