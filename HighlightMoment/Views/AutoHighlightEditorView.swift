//
//  AutoHighlightEditorView.swift
//  HighlightMoment
//
//  一个现代化的自动篮球集锦剪辑编辑器
//  提供AI驱动的视频分析和自动剪辑功能
//

import SwiftUI
#if os(macOS)
import AppKit
#endif

struct AutoHighlightEditorView: View {
    @State private var selectedTab: String? = "dashboard"
    @State private var isProcessing = false
    @State private var progress: Double = 0.0
    @State private var goalsDetected = 0
    @State private var frameRate = 0
    @State private var confidence = 0.0
    @StateObject private var viewModel = ProcessingViewModel()
    
    var body: some View {
        NavigationSplitView {
            // 左侧导航
            List(selection: $selectedTab) {
                Section {
                    NavigationLink(value: "dashboard") {
                        Label("Auto Editor", systemImage: "bolt.fill")
                    }
                    .tag("dashboard")
                    
                    NavigationLink(value: "settings") {
                        Label("Settings", systemImage: "gearshape.fill")
                    }
                    .tag("settings")
                    
                    NavigationLink(value: "results") {
                        Label("Results", systemImage: "play.rectangle.fill")
                    }
                    .tag("results")
                } header: {
                    Text("Main Menu")
                }
                
                Section {
                    // Text("Recent Videos")
                    //     .font(.headline)
                    //     .foregroundColor(.secondary)
                    
                    ForEach(["Game_Highlights.mp4", "Practice_Session.mov", "Tournament_Finals.mp4"], id: \.self) { video in
                        HStack {
                            Image(systemName: "video.fill")
                                .foregroundColor(.orange)
                            VStack(alignment: .leading) {
                                Text(video)
                                    .font(.subheadline)
                                Text("Today, 14:30")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Recent Videos")
                }
            }
            .listStyle(.sidebar)
        } detail: {
            VStack(spacing: 0) {
                // 顶部栏
                HStack {
                    Text(getTitle(for: selectedTab))
                        .font(.title2)
                        .fontWeight(.semibold)
                    
                    Spacer()
                    
                    Text("Basketball Highlight AI")
                        .font(.title3)
                        .fontWeight(.bold)
                        .foregroundColor(.orange)
                }
                .padding(.horizontal)
                .padding(.vertical, 10)
                .background(Color(.headerColor).opacity(0.1))
                
                // 内容区域
                Group {
                    if selectedTab == "dashboard" {
                        VStack(spacing: 20) {
                            if isProcessing {
                                // 处理中视图
                                ProcessingViewComponent(
                                    progress: progress,
                                    goalsDetected: goalsDetected,
                                    frameRate: frameRate,
                                    confidence: confidence
                                )
                            } else {
                                // 空闲视图
                                VStack(spacing: 30) {
                                    Image(systemName: "basketball.fill")
                                        .font(.system(size: 80))
                                        .foregroundColor(.orange)
                                    
                                    VStack(spacing: 10) {
                                        Text("Drop Basketball Game Video Here")
                                            .font(.title)
                                            .fontWeight(.bold)
                                        
                                        Text("AI Auto-Detection & Highlight Generation")
                                            .font(.title3)
                                            .foregroundColor(.secondary)
                                    }
                                    
                                    // 视频选择按钮
                                    Button(action: {
                                        let panel = NSOpenPanel()
                                        panel.title = "Choose Basketball Video"
                                        panel.allowedContentTypes = [.movie, .video]
                                        panel.allowsMultipleSelection = false
                                        panel.canChooseDirectories = false
                                        panel.canChooseFiles = true
                                        
                                        if panel.runModal() == .OK {
                                            withAnimation {
                                                isProcessing = true
                                                progress = 0.0
                                                goalsDetected = 0
                                            }
                                            if let url = panel.url {
                                                viewModel.startAnalysis(fileURL: url)
                                            }
                                        }
                                    }) {
                                        Text("Select Video File")
                                            .font(.title3)
                                            .fontWeight(.semibold)
                                            .frame(width: 250, height: 50)
                                            .background(LinearGradient(
                                                colors: [.orange, .red],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            ))
                                            .foregroundColor(.white)
                                            .cornerRadius(15)
                                    }
                                    .shadow(color: .orange.opacity(0.4), radius: 10, x: 0, y: 5)
                                }
                            }
                            
                            Spacer()
                        }
                        .padding()
                    } else if selectedTab == "settings" {
                        SettingsView()
                    } else if selectedTab == "results" {
                        ResultsView()
                    } else {
                        VStack(spacing: 20) {
                            if isProcessing {
                                // 处理中视图
                                ProcessingViewComponent(
                                    progress: progress,
                                    goalsDetected: goalsDetected,
                                    frameRate: frameRate,
                                    confidence: confidence
                                )
                            } else {
                                // 空闲视图
                                VStack(spacing: 30) {
                                    Image(systemName: "basketball.fill")
                                        .font(.system(size: 80))
                                        .foregroundColor(.orange)
                                    
                                    VStack(spacing: 10) {
                                        Text("Drop Basketball Game Video Here")
                                            .font(.title)
                                            .fontWeight(.bold)
                                        
                                        Text("AI Auto-Detection & Highlight Generation")
                                            .font(.title3)
                                            .foregroundColor(.secondary)
                                    }
                                    
                                    // 视频选择按钮
                                    Button(action: {
                                        let panel = NSOpenPanel()
                                        panel.title = "Choose Basketball Video"
                                        panel.allowedContentTypes = [.movie, .video]
                                        panel.allowsMultipleSelection = false
                                        panel.canChooseDirectories = false
                                        panel.canChooseFiles = true
                                        
                                        if panel.runModal() == .OK {
                                            withAnimation {
                                                isProcessing = true
                                                progress = 0.0
                                                goalsDetected = 0
                                            }
                                            if let url = panel.url {
                                                viewModel.startAnalysis(fileURL: url)
                                            }
                                        }
                                    }) {
                                        Text("Select Video File")
                                            .font(.title3)
                                            .fontWeight(.semibold)
                                            .frame(width: 250, height: 50)
                                            .background(LinearGradient(
                                                colors: [.orange, .red],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            ))
                                            .foregroundColor(.white)
                                            .cornerRadius(15)
                                    }
                                    .shadow(color: .orange.opacity(0.4), radius: 10, x: 0, y: 5)
                                }
                            }
                            
                            Spacer()
                        }
                        .padding()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                
                // 终端输出区域
                TerminalOutputView()
                    .frame(height: 200)
            }
        }
    }
    
    private func getTitle(for tab: String?) -> String {
        switch tab {
        case "dashboard":
            return "Auto Editor"
        case "settings":
            return "Settings"
        case "results":
            return "Results"
        default:
            return "Auto Editor"
        }
    }
}




struct ProcessingViewComponent: View {
    let progress: Double
    let goalsDetected: Int
    let frameRate: Int
    let confidence: Double
    
    var body: some View {
        VStack(spacing: 30) {
            // 进度环
            ZStack {
                Circle()
                    .stroke(Color.gray.opacity(0.2), lineWidth: 15)
                
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(
                        AngularGradient(colors: [.orange, .red], center: .center),
                        style: StrokeStyle(lineWidth: 15, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.1), value: progress)
                
                VStack {
                    Text("\(Int(progress * 100))%")
                        .font(.system(size: 48, weight: .heavy, design: .rounded))
                        .foregroundColor(.primary)
                        .contentTransition(.numericText())
                    
                    Text("ANALYZING")
                        .font(.caption)
                        .fontWeight(.black)
                        .foregroundColor(.secondary)
                        .tracking(2)
                }
            }
            .frame(width: 200, height: 200)
            
            // 统计信息
            HStack(spacing: 30) {
                StatBox(title: "GOALS", value: "\(goalsDetected)", color: .orange)
                StatBox(title: "FPS", value: "\(frameRate)", color: .blue)
                StatBox(title: "CONF", value: "\(Int(confidence))%", color: .green)
            }
            
            Text("Analyzing game footage and detecting highlights...")
                .font(.title3)
                .foregroundColor(.secondary)
        }
    }
    
    struct StatBox: View {
        let title: String
        let value: String
        let color: Color
        
        var body: some View {
            VStack {
                Text(value)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(color)
                Text(title)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .frame(width: 80)
            .padding()
            .background(Color(.controlBackgroundColor))
            .cornerRadius(10)
        }
    }
}

struct ResultsView: View {
    @StateObject private var clipManager = ClipManager.shared
    
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                VStack(alignment: .leading) {
                    Text("Analysis Complete")
                        .font(.title2)
                        .fontWeight(.bold)
                    Text("Found \(clipManager.clips.count) highlights")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                
                Spacer()
                
                Button("New Video") {
                    // 重新开始新视频
                }
                .buttonStyle(.bordered)
                
                Button("Export All (MP4)") {
                    // 导出所有集锦
                }
                .buttonStyle(.borderedProminent)
            }
            
            ScrollView {
                LazyVGrid(columns: [
                    GridItem(.adaptive(minimum: 280), spacing: 20),
                ], spacing: 20) {
                    ForEach(0..<8) { index in
                        HighlightCard(index: index)
                    }
                }
                .padding()
            }
        }
        .padding()
    }
}
    struct HighlightCard: View {
        let index: Int
        
        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                ZStack {
                    Rectangle()
                        .fill(LinearGradient(
                            colors: [getClipColor().opacity(0.2), getClipColor().opacity(0.4)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        .aspectRatio(16/9, contentMode: .fill)
                        .cornerRadius(12)
                    
                    // 模拟缩略图
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color(.darkGray))
                        .aspectRatio(16/9, contentMode: .fill)
                    
                    Text(getTime(for: index))
                        .font(.caption)
                        .padding(4)
                        .background(Color.black.opacity(0.7))
                        .foregroundColor(.white)
                        .cornerRadius(4)
                        .padding(8)
                }
                
                Text(getHighlightType(for: index))
                    .font(.headline)
                    .fontWeight(.semibold)
                
                HStack {
                    Text("Conf: \(getRandomConfidence())")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("Duration: 6s")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .padding()
            .background(Color(.controlBackgroundColor))
            .cornerRadius(16)
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color(.separatorColor), lineWidth: 0.5)
            )
        }
        
        private func getClipColor() -> Color {
            let colors: [Color] = [.red, .orange, .yellow, .green, .blue, .purple, .pink, .teal]
            return colors[index % colors.count]
        }
        
        private func getTime(for index: Int) -> String {
            let times = ["00:42", "02:15", "05:33", "08:10", "10:05", "12:44", "14:22", "15:58"]
            return times[index % times.count]
        }
        
        private func getHighlightType(for index: Int) -> String {
            let types = ["3-Point Shot", "Dunk", "Layup", "Mid-Range", "Free Throw", "Fast Break", "Alley Oop", "Block"]
            return types[index % types.count]
        }
        
        private func getRandomConfidence() -> String {
            let confidence = Double.random(in: 0.85...0.99)
            return String(format: "%.2f", confidence)
        }
    }

struct TerminalOutputView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("AI ANALYSIS TERMINAL - YOLOv8n")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.8))
            
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(generateLogs(), id: \.self) { log in
                        HStack {
                            Text(getTimestamp())
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.gray)
                                .frame(width: 60, alignment: .leading)
                            Text(log)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(isHighlightLog(log) ? .orange : .green)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .background(Color.black)
        }
    }
    
    private func generateLogs() -> [String] {
        [
            "[System] Basketball Highlight Auto-Editor initialized.",
            "[AI] Ready to process basketball game footage.",
            "[Engine] Neural engine ready: YES",
            "[Model] YOLOv8n basketball detector loaded.",
            "[Status] Awaiting video input...",
            "[Info] Detecting court boundaries and basket positions...",
            "[Frame] Processing frame 0042... Ball Conf: 0.92",
            "[Frame] Processing frame 0185... Rim Conf: 0.87",
            "[Event] >> GOAL DETECTED at 00:42 <<",
            "[Frame] Processing frame 0421... Ball Conf: 0.95",
            "[Frame] Processing frame 0587... Rim Conf: 0.91",
            "[Event] >> GOAL DETECTED at 02:15 <<",
            "[Info] Analysis Complete. 8 Clips Generated.",
            "[Export] Optimizing video quality and compression...",
            "[Finish] Finalizing highlight reel..."
        ]
    }
    
    private func getTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return "[\(formatter.string(from: Date()))]"
    }
    
    private func isHighlightLog(_ log: String) -> Bool {
        return log.contains("GOAL") || log.contains("DETECTED")
    }
}

struct AutoHighlightEditorView_Previews: PreviewProvider {
    static var previews: some View {
        AutoHighlightEditorView()
    }
}