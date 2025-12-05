//
//  ContentView.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/28.
//

import SwiftUI

//struct ContentView: View {
//    var body: some View {
//        MainView()
//    }
//}
//
//#Preview {
//    ContentView()
//}

import CoreML

struct ContentView: View {
    @State private var statusMessage = "等待开始..."
    
    var body: some View {
        VStack {
            Image(systemName: "basketball.fill")
                .imageScale(.large)
                .foregroundColor(.orange)
            Text(statusMessage)
                .padding()
            
            Button("开始测试推理") {
                startTest()
            }
        }
        .padding()
    }
    func startTest() {
        self.statusMessage = "🚀 正在后台运行..."
        
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                // 1. 从 App Bundle 中查找视频文件
                // 假设文件名是 1111，扩展名是 mp4
                guard let videoURL = Bundle.main.url(forResource: "merge", withExtension: "mp4") else {
                    throw NSError(domain: "App", code: 404, userInfo: [NSLocalizedDescriptionKey: "无法在 Bundle 中找到 1111.mp4，请检查 Target Membership 是否勾选"])
                }
                
                // 2. 准备输出目录 (建议输出到 Downloads 或 Documents 以便查看)
                // 这里我们尝试输出到 Downloads 文件夹，方便你找
                let downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
                
                let outputDir = downloadsDir.appendingPathComponent("HighlightOutput").path
                print("📂 真实保存路径: \(outputDir)")
                // 3. 加载模型
                let config = MLModelConfiguration()
                let modelWrapper = try best(configuration: config) // 你的模型类名
                
                // 4. 初始化并运行
                let detector = AutoMPSDetectorSwift(
                    videoURL: videoURL,      // 传入 Bundle URL
                    outputDir: outputDir,    // 传入下载目录
                    model: modelWrapper.model
                )
                
                detector.run()
                
                DispatchQueue.main.async {
                    self.statusMessage = "✅ 测试完成！输出位置: 下载文件夹/HighlightOutput"
                }
                
            } catch {
                DispatchQueue.main.async {
                    self.statusMessage = "❌ 出错: \(error.localizedDescription)"
                }
                print("Error: \(error)")
            }
        }
    }
    
}
