//
//  ModernAutoEditorView.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/1/19.
//
import Vision
import SwiftUI
#if os(macOS)
import AppKit
#endif

struct ModernAutoEditorView: View {
    @State private var selectedTab: String = "dashboard"
    @State private var isProcessing = false
    @State private var progress: Double = 0.0
    
    // 记录处理开始时间
    @State private var startTime = Date()
    
    // 模拟数据
    @State private var logs: [LogEntry] = []
    
    // 将 ViewModel 提升到父视图，确保切换页面时不会被销毁 类似单例Bean模式
    @StateObject private var viewModel = ProcessingViewModel()
    
    // 定时器引用，用于在父视图中管理日志同步
    @State private var syncTimer: Timer?
    
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.darkBg, Color.black],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
            
            GeometryReader { proxy in
                RadialGradient(
                    colors: [Color.neonBlue.opacity(0.28), Color.clear],
                    center: .topLeading,
                    startRadius: 40,
                    endRadius: 520
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
                
                RadialGradient(
                    colors: [Color.brandOrange.opacity(0.2), Color.clear],
                    center: .bottomTrailing,
                    startRadius: 60,
                    endRadius: 520
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
                
                RadialGradient(
                    colors: [Color.neonPurple.opacity(0.18), Color.clear],
                    center: .topTrailing,
                    startRadius: 80,
                    endRadius: 460
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            
            // 2. 主布局
            NavigationSplitView {
                ModernSidebar(selectedTab: $selectedTab)
                    .background(
                        LinearGradient(
                            colors: [Color.panelBg.opacity(0.9), Color.panelBg.opacity(0.6)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .background(.ultraThinMaterial)
                    .navigationSplitViewColumnWidth(min: 220, ideal: 240)
            } detail: {
                VStack(spacing: 0) {
                    // 顶部极简标题栏 - 置顶
                    HStack {
                        Text(tabTitle)
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [.white, .white.opacity(0.65)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                        Spacer()
                        
                        // 如果正在处理，显示全局控制栏
                        if isProcessing {
                            GlobalProcessingControls(
                                viewModel: viewModel,
                                isProcessing: $isProcessing,
                                progress: progress,
                                goalsCount: viewModel.generatedClips.count
                            )
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                        
                        // 顶部工具按钮
                        HStack(spacing: 12) {
                            HeaderIconBtn(icon: "bell.badge")
                            HeaderIconBtn(icon: "person.circle")
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 18)
                            .fill(
                                LinearGradient(
                                    colors: [Color.panelBg.opacity(0.8), Color.panelBg.opacity(0.5)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 18)
                            .stroke(Color.uiStroke, lineWidth: 1)
                    )
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .zIndex(1)
                    .animation(.easeInOut(duration: 0.3), value: isProcessing)
                    
                    // 动态内容区域
                    ZStack {
                        if selectedTab == "dashboard" {
                            DashboardContent(
                                isProcessing: $isProcessing,
                                progress: $progress,
                                logs: $logs,
                                viewModel: viewModel,
                                startTime: $startTime,
                                onStartProcessing: startSyncTimer
                            )
                        } else if selectedTab == "results" {
                            ModernResultsView()
                        } else {
                            SettingsView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationSplitViewStyle(.balanced)
        }
        .preferredColorScheme(.dark) // 强制深色模式
        .onChange(of: viewModel.isProcessing) { newValue in
            // 当处理状态变化时，同步到本地状态
            if !newValue {
                withAnimation {
                    isProcessing = false
                }
                stopSyncTimer()
            }
        }
        .onDisappear {
            // 视图销毁时清理定时器
            stopSyncTimer()
        }
    }
    
    // MARK: - 日志同步逻辑
    
    /// 启动日志同步定时器
    private func startSyncTimer() {
        // 清空旧日志
        logs.removeAll()
        
        // 重置开始时间
        startTime = Date()
        
        // 设置处理状态
        withAnimation {
            isProcessing = true
        }
        
        // 停止旧的定时器（如果存在）
        stopSyncTimer()
        
        // 创建新的定时器，在主线程中运行
        syncTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [self] timer in
            // 同步进度
            progress = viewModel.progress
            
            // 全量同步并应用限制
            let maxLogs = UIConfig.dashboardMaxLogs
            let sourceLogs = viewModel.logs
            let logsToDisplay = Array(sourceLogs.suffix(maxLogs))
            
            // 检查内容是否发生变化，避免不必要的刷新（导致 UUID 变化）
            let currentMessages = logs.map { $0.message }
            if currentMessages != logsToDisplay {
                logs = logsToDisplay.map { logMessage in
                    LogEntry(
                        message: logMessage,
                        isHighlight: logMessage.contains("GOAL") ||
                                   logMessage.contains("DETECTED") ||
                                   logMessage.contains("剪辑完成") ||
                                   logMessage.contains("🏀") ||
                                   logMessage.contains("🎯")
                    )
                }
            }
            
            // 如果处理完成，停止定时器
            if !viewModel.isProcessing {
                withAnimation {
                    isProcessing = false
                }
                stopSyncTimer()
            }
        }
    }
    
    /// 停止日志同步定时器
    private func stopSyncTimer() {
        syncTimer?.invalidate()
        syncTimer = nil
    }
    
    var tabTitle: String {
        switch selectedTab {
        case "dashboard": return "AI Studio"
        case "results": return "Library"
        case "settings": return "Preferences"
        default: return ""
        }
    }
}


// MARK: - 全局处理控制栏
struct GlobalProcessingControls: View {
    @ObservedObject var viewModel: ProcessingViewModel
    @Binding var isProcessing: Bool
    let progress: Double
    let goalsCount: Int
    
    @State private var isPauseHovering = false
    @State private var isStopHovering = false
    
    var body: some View {
        HStack(spacing: 12) {
            // 进度指示器
            HStack(spacing: 8) {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .frame(width: 80)
                    .tint(.brandOrange)
                
                Text("\(Int(progress * 100))%")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.8))
                    .frame(width: 40, alignment: .trailing)
            }
            
            // 进球数
            HStack(spacing: 4) {
                Image(systemName: "basketball.fill")
                    .font(.system(size: 10))
                    .foregroundColor(.brandOrange)
                Text("\(goalsCount)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                    .fixedSize()
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                LinearGradient(
                    colors: [Color.brandOrange.opacity(0.35), Color.brandRed.opacity(0.2)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .cornerRadius(5)
            
            // 暂停/继续按钮
            Button(action: {
                if viewModel.isPaused {
                    viewModel.resume()
                } else {
                    viewModel.pause()
                }
            }) {
                Image(systemName: viewModel.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(isPauseHovering ? .neonGreen : .neonBlue)
                    .frame(width: 28, height: 28)
                    .background(
                        Circle()
                            .fill(isPauseHovering ? Color.neonGreen.opacity(0.25) : Color.neonBlue.opacity(0.18))
                    )
                    .overlay(
                        Circle()
                            .stroke(isPauseHovering ? Color.neonGreen.opacity(0.7) : Color.neonBlue.opacity(0.4), lineWidth: 1)
                    )
                    .scaleEffect(isPauseHovering ? 1.1 : 1.0)
                    .animation(.easeInOut(duration: 0.2), value: isPauseHovering)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isPauseHovering = hovering
            }
            .help(viewModel.isPaused ? "继续" : "暂停")
            
            // 终止按钮
            Button(action: {
                viewModel.stop()
                withAnimation {
                    isProcessing = false
                }
            }) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(isStopHovering ? .white : .brandRed)
                    .frame(width: 28, height: 28)
                    .background(
                        Circle()
                            .fill(isStopHovering ? Color.brandRed.opacity(0.35) : Color.brandRed.opacity(0.18))
                    )
                    .overlay(
                        Circle()
                            .stroke(isStopHovering ? Color.brandRed.opacity(0.85) : Color.brandRed.opacity(0.4), lineWidth: 1)
                    )
                    .scaleEffect(isStopHovering ? 1.1 : 1.0)
                    .animation(.easeInOut(duration: 0.2), value: isStopHovering)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isStopHovering = hovering
            }
            .help("终止")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(
                    LinearGradient(
                        colors: [Color.panelBg.opacity(0.85), Color.panelBg.opacity(0.55)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(Color.uiStroke, lineWidth: 1)
                )
        )
        .shadow(color: Color.neonBlue.opacity(0.15), radius: 16, x: 0, y: 8)
    }
}
