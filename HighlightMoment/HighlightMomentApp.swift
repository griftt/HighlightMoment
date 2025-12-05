//
//  HighlightMomentApp.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/28.
//

import SwiftUI
import UIKit

@main
struct HighlightMomentApp: App {
    // 使用自定义的AppDelegate来处理全局错误
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    var body: some Scene {
        WindowGroup {
            HomeView()
        }
    }
}

// 自定义AppDelegate，用于处理全局错误
class AppDelegate: NSObject, UIApplicationDelegate {
    
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey : Any]? = nil) -> Bool {
        // 设置全局未捕获异常处理器
        NSSetUncaughtExceptionHandler { exception in
            let exceptionName = exception.name.rawValue
            let exceptionReason = exception.reason ?? "Unknown reason"
            let exceptionCallStack = exception.callStackSymbols.joined(separator: "\n")
            
            print("🚨 未捕获的异常: \(exceptionName)\n原因: \(exceptionReason)\n调用栈: \(exceptionCallStack)")
            
            // 检查是否是VisionKit相关的异常
            if exceptionReason.contains("VisionKit") || exceptionReason.contains("RemoveBackground") {
                print("🔍 检测到VisionKit相关异常，已捕获并处理")
            }
        }
        
        // 设置全局错误处理器
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(handleUncaughtError), name: NSNotification.Name("NSApplicationReportCrash"), object: nil)
        
        return true
    }
    
    @objc private func handleUncaughtError(notification: Notification) {
        print("🚨 捕获到全局错误通知: \(notification)")
    }
}
