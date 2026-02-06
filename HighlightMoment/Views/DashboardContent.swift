//
//  DashboardContent.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/1/19.
//

import SwiftUI
import CoreML
#if os(macOS)
import AppKit
import AVFoundation
#endif
struct DashboardContent: View {
    @Binding var isProcessing: Bool
    @Binding var progress: Double
    @Binding var logs: [LogEntry]
    
    public init(isProcessing: Binding<Bool>, progress: Binding<Double>, logs: Binding<[LogEntry]>) {
        self._isProcessing = isProcessing
        self._progress = progress
        self._logs = logs
    }
    
    @StateObject private var viewModel = ProcessingViewModel()
    @State private var isHovering = false
    @State private var isPauseHovering = false
    @State private var isStopHovering = false
    
    // 时间范围对话框相关状态
    @State private var showTimeRangeDialog = false
    @State private var selectedVideoURL: URL?
    @State private var videoDuration: Double = 0
    
    // 记录处理开始时间
    @State private var startTime = Date()
    
    var body: some View {
        ZStack {
            VStack(spacing: 24) {
                if !isProcessing {
                    // HERO DROP ZONE
                    Button(action: startRealProcessing) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 24)
                                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [10]))
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: isHovering ? [.brandOrange.opacity(0.9), .brandRed.opacity(0.6)] : [.brandOrange.opacity(0.6), .brandRed.opacity(0.3)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .background(
                                    Color.white.opacity(isHovering ? 0.05 : 0.02)
                                )
                                .scaleEffect(isHovering ? 1.02 : 1.0)
                                .animation(.easeInOut(duration: 0.2), value: isHovering)
                            
                            VStack(spacing: 24) {
                                ZStack {
                                    Circle()
                                        .fill(Color.brandOrange.opacity(isHovering ? 0.15 : 0.1))
                                        .frame(width: 100, height: 100)
                                        .blur(radius: 20)
                                    
                                    // 半透明篮球图标
                                    Image(systemName: "basketball.fill")
                                        .font(.system(size: 50, weight: .light))
                                        .foregroundColor(.brandOrange.opacity(0.15))
                                    
                                    Image(systemName: "plus")
                                        .font(.system(size: 40, weight: .light))
                                        .foregroundColor(.brandOrange)
                                }
                                
                                VStack(spacing: 8) {
                                    Text("Import Game Footage")
                                        .font(.title2)
                                        .fontWeight(.semibold)
                                    Text("Drag & Drop or Click to Browse")
                                        .font(.subheadline)
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .frame(height: 400)
                    .padding(.horizontal, 80)
                    .padding(.vertical, 40)
                    .onHover { hovering in
                        isHovering = hovering
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                
            } else {
                    // PROCESSING HUD
                    VStack(spacing: 30) {
                        // 1. Progress Ring
                        ZStack {
                            // 背景轨道
                            Circle()
                                .stroke(Color.white.opacity(0.05), lineWidth: 8)
                                .frame(width: 240, height: 240)
                            
                            // 进度
                            Circle()
                                .trim(from: 0, to: progress)
                                .stroke(
                                    AngularGradient(colors: [.brandOrange, .brandRed], center: .center),
                                    style: StrokeStyle(lineWidth: 8, lineCap: .round)
                                )
                                .rotationEffect(.degrees(-90))
                                .frame(width: 240, height: 240)
                                .shadow(color: .brandOrange.opacity(0.3), radius: 20)
                            
                            // 中间数据
                            VStack(spacing: 4) {
                                Text("\(Int(progress * 100))")
                                    .font(.system(size: 64, weight: .thin, design: .rounded))
                                    .contentTransition(.numericText())
                                Text("PERCENT")
                                    .font(.system(size: 10, weight: .bold))
                                    .tracking(2)
                                    .foregroundColor(.secondary)
                            }
                        }
                        
                        // 控制按钮
                        HStack(spacing: 16) {
                            // 暂停/继续按钮
                            Button(action: {
                                if viewModel.isPaused {
                                    viewModel.resume()
                                } else {
                                    viewModel.pause()
                                }
                            }) {
                                HStack(spacing: 8) {
                                    Image(systemName: viewModel.isPaused ? "play.fill" : "pause.fill")
                                        .font(.system(size: 14, weight: .semibold))
                                    Text(viewModel.isPaused ? "Resume" : "Pause")
                                        .font(.system(size: 14, weight: .semibold))
                                }
                                .frame(height: 44)
                                .frame(maxWidth: .infinity)
                                .background(
                                    ZStack {
                                        // 背景渐变
                                        LinearGradient(
                                            colors: isPauseHovering ?
                                            [.yellow.opacity(0.3), .orange.opacity(0.2)] :
                                                [.yellow.opacity(0.2), .orange.opacity(0.1)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                        
                                        // hover 时的光晕效果
                                        if isPauseHovering {
                                            RoundedRectangle(cornerRadius: 12)
                                                .fill(Color.yellow.opacity(0.1))
                                                .blur(radius: 8)
                                        }
                                    }
                                )
                                .foregroundColor(isPauseHovering ? .yellow : .orange)
                                .cornerRadius(12)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(
                                            isPauseHovering ? Color.yellow.opacity(0.6) : Color.orange.opacity(0.3),
                                            lineWidth: isPauseHovering ? 2 : 1
                                        )
                                )
                                .scaleEffect(isPauseHovering ? 1.02 : 1.0)
                                .shadow(
                                    color: isPauseHovering ? .yellow.opacity(0.3) : .clear,
                                    radius: isPauseHovering ? 10 : 0
                                )
                                .animation(.easeInOut(duration: 0.2), value: isPauseHovering)
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering in
                                isPauseHovering = hovering
                            }
                            
                            // 终止任务按钮
                            Button(action: {
                                viewModel.stop()
                                withAnimation {
                                    isProcessing = false
                                }
                            }) {
                                HStack(spacing: 8) {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 14, weight: .semibold))
                                    Text("Terminate")
                                        .font(.system(size: 14, weight: .semibold))
                                }
                                .frame(height: 44)
                                .frame(maxWidth: .infinity)
                                .background(
                                    ZStack {
                                        // 背景渐变
                                        LinearGradient(
                                            colors: isStopHovering ?
                                            [.red.opacity(0.4), .red.opacity(0.3)] :
                                                [.red.opacity(0.2), .red.opacity(0.1)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                        
                                        // hover 时的光晕效果
                                        if isStopHovering {
                                            RoundedRectangle(cornerRadius: 12)
                                                .fill(Color.red.opacity(0.2))
                                                .blur(radius: 8)
                                        }
                                    }
                                )
                                .foregroundColor(isStopHovering ? .white : .red)
                                .cornerRadius(12)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(
                                            isStopHovering ? Color.red.opacity(0.8) : Color.red.opacity(0.3),
                                            lineWidth: isStopHovering ? 2 : 1
                                        )
                                )
                                .scaleEffect(isStopHovering ? 1.02 : 1.0)
                                .shadow(
                                    color: isStopHovering ? .red.opacity(0.4) : .clear,
                                    radius: isStopHovering ? 10 : 0
                                )
                                .animation(.easeInOut(duration: 0.2), value: isStopHovering)
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering in
                                isStopHovering = hovering
                            }
                        }
                        .padding(.horizontal, 40)
                        
                        // 2. Stats Grid
                        HStack(spacing: 20) {
                            HudStatBox(label: "GOALS", value: "\(getGoalsCount())", icon: "basketball.fill", color: .brandOrange)
                            HudStatBox(label: "FPS", value: "\(getFpsEstimate())", icon: "bolt.horizontal.fill", color: .neonBlue)
                            HudStatBox(label: "STATUS", value: "\(getStatusText())", icon: "info.circle", color: getStatusColor())
                        }
                        
                        // 3. Mini Terminal (Floating) - 只显示最新5行
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Circle().fill(Color.green).frame(width: 6, height: 6)
                                Text("LIVE LOGS")
                                    .font(.caption2)
                                    .fontWeight(.bold)
                                    .foregroundColor(.secondary)
                                Spacer()
                                Text("最新 5 条")
                                    .font(.caption2)
                                    .foregroundColor(.secondary.opacity(0.6))
                            }
                            
                            VStack(alignment: .leading, spacing: 4) {
                                // 只显示最新的5条日志
                                ForEach(Array(logs.suffix(5))) { log in
                                    Text(log.message)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(log.isHighlight ? .brandOrange : .gray)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(16)
                        .frame(height: 150)
                        .background(Color.black.opacity(0.3))
                        .cornerRadius(12)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.1), lineWidth: 1))
                        .padding(.horizontal, 40)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            
            // 时间范围对话框 - 居中显示的弹窗
            if showTimeRangeDialog, let videoURL = selectedVideoURL {
                // 半透明背景
                Color.black.opacity(0.5)
                    .ignoresSafeArea()
                    .onTapGesture {
                        // 点击背景不关闭，避免误操作
                    }
                
                // 对话框内容 - 居中显示
                VStack {
                    Spacer()
                    
                    TimeRangeDialog(
                        videoDuration: videoDuration,
                        onConfirm: { startTime, endTime in
                            showTimeRangeDialog = false
                            startProcessingWithTimeRange(videoURL: videoURL, startTime: startTime, endTime: endTime)
                        },
                        onCancel: {
                            showTimeRangeDialog = false
                            selectedVideoURL = nil
                        }
                    )
                    
                    Spacer()
                }
                .transition(.scale.combined(with: .opacity))
                .animation(.spring(response: 0.3, dampingFraction: 0.8), value: showTimeRangeDialog)
            }
        }
    }
    
    private func getGoalsCount() -> String {
            // 使用 viewModel 中实际生成的剪辑数量，而不是日志过滤
            return "\(viewModel.generatedClips.count)"
        }
        
        private func getFpsEstimate() -> String {
            // 估算FPS，基于处理的帧数和时间
            // 这里使用一个简化的方法，可以根据需要进一步优化
            if progress > 0 {
                let processingSeconds = Date().timeIntervalSince(startTime)
                if processingSeconds > 0 {
                    // 基于当前进度估算处理了多少帧
                    let estimatedTotalFrames = 3000  // 假设平均30fps * 100秒
                    let processedFrames = Int(Double(estimatedTotalFrames) * progress)
                    return "\(Int(Double(processedFrames) / processingSeconds))"
                }
            }
            return "0"
        }
        
        private func getStatusText() -> String {
            if progress < 0.2 {
                return "INIT"
            } else if progress < 0.5 {
                return "CALIB"
            } else if progress < 0.8 {
                return "ANALYZ"
            } else {
                return "CLIP"
            }
        }
        
        private func getStatusColor() -> Color {
            if progress < 0.2 {
                return .gray
            } else if progress < 0.5 {
                return .blue
            } else if progress < 0.8 {
                return .orange
            } else {
                return .green
            }
        }
        
        /// 选择视频文件并显示时间范围对话框
        func startRealProcessing() {
            // 选择视频文件
            let panel = NSOpenPanel()
            panel.title = "选择篮球视频文件"
            panel.allowedContentTypes = [.movie, .video]
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
            panel.canChooseFiles = true
            
            if panel.runModal() == .OK {
                guard let videoURL = panel.url else { return }
                
                // 获取视频时长
                let asset = AVAsset(url: videoURL)
                videoDuration = asset.duration.seconds
                
                // 保存选中的视频URL
                selectedVideoURL = videoURL
                
                // 显示时间范围对话框
                withAnimation {
                    showTimeRangeDialog = true
                }
            }
        }
        
        /// 使用指定的时间范围开始处理视频
        /// - Parameters:
        ///   - videoURL: 视频文件 URL
        ///   - startTime: 开始时间（秒），nil 表示从头开始
        ///   - endTime: 结束时间（秒），nil 表示到视频结束
        private func startProcessingWithTimeRange(videoURL: URL, startTime: TimeInterval?, endTime: TimeInterval?) {
            // 清空上一次的日志信息
            logs.removeAll()
            
            // 重置处理开始时间
            self.startTime = Date()
            
            // 使用viewModel来处理分析，传入时间范围
            viewModel.startAnalysis(fileURL: videoURL, startTime: startTime, endTime: endTime)
            
            // 同步状态到视图
            withAnimation {
                isProcessing = true
            }
            
            // 监听viewModel的状态变化
            DispatchQueue.main.async {
                // 由于无法直接监听viewModel的变化，我们通过定时器更新UI
                Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
                    DispatchQueue.main.async {
                        progress = viewModel.progress
                        
                        // 仅同步新增的日志
                        if viewModel.logs.count > logs.count {
                            let newLogs = Array(viewModel.logs.suffix(viewModel.logs.count - logs.count))
                            for logMessage in newLogs {
                                let newLog = LogEntry(message: logMessage, isHighlight: logMessage.contains("GOAL") || logMessage.contains("DETECTED") || logMessage.contains("剪辑完成"))
                                logs.append(newLog)
                            }
                        }
                        
                        if !viewModel.isProcessing {
                            withAnimation {
                                isProcessing = false
                            }
                            timer.invalidate()
                        }
                    }
                }
            }
        }
    }
