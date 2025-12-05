//
//  ProcessingView.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

import SwiftUI
import UniformTypeIdentifiers

//struct ProcessingView: View {
//    @StateObject private var vm = ProcessingViewModel()
//    @State private var showFilePicker = false
//    @State private var isHovering = false // 用于 macOS 拖拽交互
//    
//    var body: some View {
//        ZStack {
//            // 背景色
//            Color(nsColor: .windowBackgroundColor) // 适配不同系统的背景
//                .ignoresSafeArea()
//            
//            VStack {
//                if vm.isProcessing {
//                    processingUI
//                        .transition(.opacity.combined(with: .move(edge: .bottom)))
//                } else {
//                    idleUI
//                        .transition(.opacity.combined(with: .scale))
//                }
//            }
//            .padding()
//            .animation(.spring(), value: vm.isProcessing)
//        }
//        .navigationTitle("视频处理")
//        // 文件选择器
//        .fileImporter(
//            isPresented: $showFilePicker,
//            allowedContentTypes: [.movie],
//            allowsMultipleSelection: false
//        ) { result in
//            handleFileSelection(result)
//        }
//        // macOS 拖拽支持
//        .onDrop(of: [.fileURL], isTargeted: $isHovering) { providers in
//            handleDrop(providers: providers)
//        }
//    }
//    
//    // MARK: - Idle UI (待机状态)
//    
//    var idleUI: some View {
//        VStack(spacing: 30) {
//            Spacer()
//            
//            ZStack {
//                Circle()
//                    .fill(isHovering ? Color.blue.opacity(0.1) : Color.gray.opacity(0.1))
//                    .frame(width: 200, height: 200)
//                
//                Image(systemName: "arrow.up.doc.video.fill")
//                    .font(.system(size: 80))
//                    .foregroundColor(isHovering ? .blue : .secondary)
//                    .symbolEffect(.bounce, value: isHovering)
//            }
//            
//            VStack(spacing: 12) {
//                Text("开始分析精彩时刻")
//                    .font(.title)
//                    .fontWeight(.bold)
//                
//                Text(dropPromptText)
//                    .font(.body)
//                    .foregroundColor(.secondary)
//                    .multilineTextAlignment(.center)
//            }
//            
//            Button {
//                showFilePicker = true
//            } label: {
//                Text("选择视频文件")
//                    .font(.headline)
//                    .frame(width: 200)
//                    .padding()
//            }
//            .buttonStyle(.borderedProminent)
//            .controlSize(.large)
//            .clipShape(Capsule())
//            .shadow(radius: 5)
//            
//            if let error = vm.errorMessage {
//                HStack {
//                    Image(systemName: "exclamationmark.triangle.fill")
//                    Text(error)
//                }
//                .padding()
//                .background(Color.red.opacity(0.1))
//                .foregroundColor(.red)
//                .cornerRadius(10)
//            }
//            
//            Spacer()
//        }
//        .frame(maxWidth: 600)
//    }
//    
//    // MARK: - Processing UI (运行状态)
//    
//    var processingUI: some View {
//        VStack(spacing: 20) {
//            // 1. 顶部状态卡片
//            HStack(spacing: 20) {
//                StatusCard(title: "进球数", value: "\(vm.generatedClips.count)", icon: "basketball.fill", color: .orange)
//                StatusCard(title: "进度", value: String(format: "%.0f%%", vm.progress * 100), icon: "timer", color: .blue)
//            }
//            .frame(height: 100)
//            
//            // 2. 进度条
//            ProgressView(value: vm.progress)
//                .progressViewStyle(.linear)
//                .padding(.horizontal)
//            
//            // 3. 终端风格日志
//            VStack(alignment: .leading, spacing: 0) {
//                HStack {
//                    Circle().fill(Color.red).frame(width: 10)
//                    Circle().fill(Color.yellow).frame(width: 10)
//                    Circle().fill(Color.green).frame(width: 10)
//                    Spacer()
//                    Text("System Terminal").font(.caption).foregroundColor(.gray)
//                }
//                .padding(10)
//                .background(Color.gray.opacity(0.2))
//                
//                ScrollViewReader { proxy in
//                    ScrollView {
//                        LazyVStack(alignment: .leading, spacing: 4) {
//                            ForEach(vm.logs, id: \.self) { log in
//                                Text("> " + log)
//                                    .font(.system(.caption, design: .monospaced))
//                                    .foregroundColor(.green)
//                                    .id(log) // 用于滚动
//                            }
//                        }
//                        .padding()
//                    }
//                    .onChange(of: vm.logs) { _ in
//                        // 自动滚动到底部
//                        if let last = vm.logs.last {
//                            withAnimation { proxy.scrollTo(last, anchor: .bottom) }
//                        }
//                    }
//                }
//                .background(Color.black)
//            }
//            .cornerRadius(12)
//            .shadow(radius: 5)
//            
//            // 4. 底部按钮
//            Button(role: .destructive) {
//                withAnimation { vm.stop() }
//            } label: {
//                Label("停止任务", systemImage: "stop.circle.fill")
//                    .frame(maxWidth: .infinity)
//            }
//            .buttonStyle(.bordered)
//            .controlSize(.large)
//        }
//        .padding()
//        .frame(maxWidth: 800)
//    }
//    
//    // MARK: - Helpers
//    
//    private var dropPromptText: String {
//        #if os(macOS)
//        return "点击下方按钮或将视频文件拖拽至此\n支持 .mov, .mp4 格式"
//        #else
//        return "点击下方按钮从相册或文件导入\n支持高清视频分析"
//        #endif
//    }
//    
//    private func handleFileSelection(_ result: Result<[URL], Error>) {
//        switch result {
//        case .success(let urls):
//            if let url = urls.first {
//                startAnalysisSafely(url)
//            }
//        case .failure(let error):
//            print("Picker error: \(error)")
//        }
//    }
//    
//    private func handleDrop(providers: [NSItemProvider]) -> Bool {
//        guard let provider = providers.first else { return false }
//        
//        // 尝试加载文件
//        if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
//            provider.loadItem(forTypeIdentifier: UTType.movie.identifier, options: nil) { item, _ in
//                // 注意：这里拿到的 URL 可能是临时路径，如果是 macOS 拖拽，通常可以直接访问
//                if let url = item as? URL {
//                    DispatchQueue.main.async {
//                        startAnalysisSafely(url)
//                    }
//                } else if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
//                    DispatchQueue.main.async {
//                        startAnalysisSafely(url)
//                    }
//                }
//            }
//            return true
//        }
//        return false
//    }
//    
//    private func startAnalysisSafely(_ url: URL) {
//        let gotAccess = url.startAccessingSecurityScopedResource()
//        if !gotAccess {
//            // 在 macOS 上，非沙盒或者拖拽的文件可能不需要 scoped resource，或者访问失败
//            // 但对于 FileImporter 选来的文件，必须调用。
//            // 这里为了演示简单，继续尝试运行，实际生产环境需要更严谨的权限判断
//        }
//        vm.startAnalysis(fileURL: url)
//        // 注意：在 ViewModel 任务结束后记得 url.stopAccessingSecurityScopedResource()
//    }
//}
//
//// 小组件：状态卡片
//struct StatusCard: View {
//    let title: String
//    let value: String
//    let icon: String
//    let color: Color
//    
//    var body: some View {
//        HStack {
//            VStack(alignment: .leading) {
//                Text(title)
//                    .font(.caption)
//                    .foregroundColor(.secondary)
//                Text(value)
//                    .font(.system(.title, design: .rounded))
//                    .fontWeight(.bold)
//            }
//            Spacer()
//            Image(systemName: icon)
//                .font(.largeTitle)
//                .foregroundColor(color)
//        }
//        .padding()
//        .background(Color(nsColor: .secondarySystemFill)) // 适配深色模式
//        .cornerRadius(12)
//    }
//}


import SwiftUI
import UniformTypeIdentifiers

struct ProcessingView: View {
    // ✨ 1. 接收外部的 Tab 控制权
    @Binding var selectedTab: String?
    
    @StateObject private var vm = ProcessingViewModel()
    @State private var showFilePicker = false
    @State private var isHovering = false
    
    // 环境颜色检测
    @Environment(\.colorScheme) var colorScheme
    
    var body: some View {
        ZStack {
            AppBackground()
            
            VStack {
                if vm.isProcessing {
                    AnalyzingDashboard(vm: vm)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    IdleUploadZone(
                        showFilePicker: $showFilePicker,
                        isHovering: $isHovering,
                        errorMessage: vm.errorMessage
                    )
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.6, dampingFraction: 0.8), value: vm.isProcessing)
        }
        .navigationTitle("视频处理")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .fileImporter(
            isPresented: $showFilePicker,
            allowedContentTypes: [.movie, .quickTimeMovie, .mpeg4Movie],
            allowsMultipleSelection: false
        ) { result in
            handleFileSelection(result)
        }
        .onDrop(of: [.fileURL], isTargeted: $isHovering) { providers in
            handleDrop(providers: providers)
        }

        // ✨ 2. 监听任务结束，自动跳转
        .onChange(of: vm.isProcessing) { isProcessing in
            // 如果任务刚结束 (false)，且没有报错，且确实生成了视频
            if !isProcessing && vm.errorMessage == nil && !vm.generatedClips.isEmpty {
                // 延迟一点点跳转，让用户看到"100%"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    withAnimation {
                        selectedTab = "gallery" // 🚀 跳转到列表页
                    }
                }
            }
        }
    }
    
    // MARK: - Logic Helpers
    private func handleFileSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            if let url = urls.first { startAnalysisSafely(url) }
        case .failure(let error):
            print("Picker error: \(error)")
        }
    }
    
    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.movie.identifier, options: nil) { item, _ in
                if let url = item as? URL {
                    DispatchQueue.main.async { startAnalysisSafely(url) }
                } else if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    DispatchQueue.main.async { startAnalysisSafely(url) }
                }
            }
            return true
        }
        return false
    }
    
    private func startAnalysisSafely(_ url: URL) {
        let _ = url.startAccessingSecurityScopedResource()
        vm.startAnalysis(fileURL: url)
    }
}

// MARK: - Component: 待机上传区 (Idle State)

struct IdleUploadZone: View {
    @Binding var showFilePicker: Bool
    @Binding var isHovering: Bool
    let errorMessage: String?
    
    @Environment(\.colorScheme) var colorScheme
    
    var body: some View {
        VStack(spacing: 40) {
            Spacer()
            
            Button {
                showFilePicker = true
            } label: {
                ZStack {
                    // ✨ 3. 浅色模式适配：加深颜色，减少透明度
                    let glowColor = colorScheme == .light ? Color.blue : Color.blue.opacity(0.6)
                    let ringColor = colorScheme == .light ?
                        AngularGradient(colors: [.blue, .cyan, .blue], center: .center) :
                        AngularGradient(colors: [.blue, .purple, .orange, .blue], center: .center)
                    
                    // 外发光环 (浅色模式下增加阴影，减少模糊)
                    Circle()
                        .stroke(ringColor, lineWidth: colorScheme == .light ? 3 : 2)
                        .frame(width: 220, height: 220)
                        .blur(radius: colorScheme == .light ? 1 : 4) // 浅色模式不宜太糊
                        .shadow(color: glowColor.opacity(0.3), radius: 10)
                    
                    // 静态背景
                    Circle()
                        .fill(
                            colorScheme == .light ?
                            LinearGradient(colors: [.white, .blue.opacity(0.1)], startPoint: .top, endPoint: .bottom) :
                            LinearGradient(colors: [.blue.opacity(0.1), .purple.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                        .frame(width: 200, height: 200)
                        .overlay(
                            Circle().stroke(
                                colorScheme == .light ? Color.blue.opacity(0.1) : Color.white.opacity(0.2),
                                lineWidth: 1
                            )
                        )
                        // 浅色模式下加个投影，让它浮起来
                        .shadow(color: Color.black.opacity(colorScheme == .light ? 0.1 : 0), radius: 5, y: 5)
                    
                    VStack(spacing: 16) {
                        // ✨ 4. 修复图标报错，改用 video.badge.plus
                        Image(systemName: "video.badge.plus")
                            .font(.system(size: 50))
                            .foregroundStyle(
                                colorScheme == .light ?
                                LinearGradient(colors: [.blue, .cyan], startPoint: .top, endPoint: .bottom) :
                                LinearGradient(colors: [.blue, .purple], startPoint: .top, endPoint: .bottom)
                            )
                            .symbolEffect(.bounce, value: isHovering)
                        
                        Text("点击或拖入视频")
                            .font(.headline)
                            .foregroundStyle(.primary.opacity(0.8))
                    }
                }
            }
            .buttonStyle(PlainButtonStyle())
            
            // 错误提示
            if let error = errorMessage {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(error)
                }
                .padding()
                .background(Color.red.opacity(0.1))
                .foregroundStyle(.red)
                .clipShape(Capsule())
            }
            
            Spacer()
        }
        .frame(maxWidth: 600)
    }
}

// MARK: - Component: 分析仪表盘 (保持不变，效果很好)

struct AnalyzingDashboard: View {
    @ObservedObject var vm: ProcessingViewModel
    
    var body: some View {
        VStack(spacing: 24) {
            // 进度环
            ZStack {
                Circle()
                    .stroke(.gray.opacity(0.2), lineWidth: 15)
                
                Circle()
                    .trim(from: 0, to: vm.progress)
                    .stroke(
                        AngularGradient(colors: [.orange, .red], center: .center),
                        style: StrokeStyle(lineWidth: 15, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.5), value: vm.progress)
                
                VStack {
                    Text("\(Int(vm.progress * 100))%")
                        .font(.system(size: 48, weight: .heavy, design: .rounded))
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                    
                    Text("ANALYZING")
                        .font(.caption)
                        .fontWeight(.black)
                        .foregroundStyle(.secondary)
                        .tracking(2)
                }
            }
            .frame(width: 180, height: 180)
            .padding(.top, 20)
            
            // 数据卡片
            HStack(spacing: 16) {
                DataCard(title: "CLIPS FOUND", value: "\(vm.generatedClips.count)", icon: "film.stack.fill", color: .orange)
                DataCard(title: "STATUS", value: "Active", icon: "waveform.path.ecg", color: .green)
            }
            .padding(.horizontal)
            
            // 终端日志
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Circle().fill(.red).frame(width: 8)
                    Circle().fill(.yellow).frame(width: 8)
                    Circle().fill(.green).frame(width: 8)
                    Spacer()
                    Text("CORE_ML_ENGINE.LOG").font(.system(size: 10, design: .monospaced)).foregroundStyle(.gray)
                }
                .padding(10)
                .background(Color.black.opacity(0.8)) // 强制深色背景，保证代码清晰
                
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(vm.logs, id: \.self) { log in
                                Text("> " + log)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.green)
                                    .id(log)
                            }
                        }
                        .padding(12)
                    }
                    .onChange(of: vm.logs) { _ in
                        if let last = vm.logs.last {
                            withAnimation { proxy.scrollTo(last, anchor: .bottom) }
                        }
                    }
                }
                .background(Color.black)
            }
            .frame(height: 200)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)
            
            Spacer()
            
            Button(role: .destructive) {
                withAnimation { vm.stop() }
            } label: {
                Label("中止任务", systemImage: "xmark.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.red.opacity(0.1))
                    .foregroundStyle(.red)
                    .clipShape(Capsule())
            }
            .padding(.horizontal)
            .padding(.bottom, 20)
        }
    }
}

// 数据卡片
// 小组件：数据卡片
struct DataCard: View {
    let title: String
    let value: String
    let icon: String
    let color: Color
    
    @Environment(\.colorScheme) var scheme
    
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .tracking(1)
                
                Text(value)
                    .font(.system(size: 24, weight: .bold, design: .monospaced))
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText())
            }
            
            Spacer()
            
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(color)
                .padding(10)
                .background(color.opacity(0.1))
                .clipShape(Circle())
        }
        .padding()
        // ✅ 修复点：使用闭包写法，分别返回 View
        .background {
            if scheme == .light {
                Color.white
            } else {
                Rectangle().fill(.ultraThinMaterial)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: Color.black.opacity(scheme == .light ? 0.05 : 0), radius: 5)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(scheme == .light ? Color.gray.opacity(0.1) : .white.opacity(0.1), lineWidth: 1)
        )
    }
}


// 跨平台颜色适配 helper
// MARK: - 跨平台颜色兼容补丁

#if os(iOS)
// 1. 给 UIColor 补充 macOS 才有的属性
extension UIColor {
    static var windowBackgroundColor: UIColor {
        return .systemBackground
    }
}

// 2. 只有在 iOS 上，才需要手动把 nsColor 桥接到 uiColor
extension Color {
    init(nsColor: UIColor) {
        self.init(uiColor: nsColor)
    }
}

// 3. 类型别名
typealias os_color = UIColor

#elseif os(macOS)

// macOS 上不需要扩展 Color(nsColor:)，因为系统自带了
// 我们只需要定义类型别名即可
typealias os_color = NSColor

#endif






