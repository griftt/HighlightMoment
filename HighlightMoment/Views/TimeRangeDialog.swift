//
//  TimeRangeDialog.swift
//  HighlightMoment
//
//  Created by Kiro on 2026/02/05.
//

import SwiftUI

/// 时间范围选择对话框
/// 用于设置视频分析的开始和结束时间
struct TimeRangeDialog: View {
    // MARK: - 属性
    
    /// 视频总时长（秒）
    let videoDuration: Double
    
    /// 开始时间（秒）
    @State private var startTime: String = ""
    
    /// 结束时间（秒）
    @State private var endTime: String = ""
    
    /// 错误提示信息
    @State private var errorMessage: String = ""
    
    /// 确认回调
    let onConfirm: (Double?, Double?) -> Void
    
    /// 取消回调
    let onCancel: () -> Void
    
    // MARK: - 视图
    
    var body: some View {
        VStack(spacing: 0) {
            // 标题栏
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("设置检测时间范围")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.white)
                    
                    Text("视频总时长: \(formatTime(videoDuration))")
                        .font(.system(size: 13))
                        .foregroundColor(.gray)
                }
                
                Spacer()
                
                // 关闭按钮
                Button(action: onCancel) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundColor(.gray)
                }
                .buttonStyle(.plain)
            }
            .padding(24)
            .background(Color.black.opacity(0.3))
            
            // 内容区域 - 使用 ScrollView 确保可以滚动
            ScrollView {
                VStack(spacing: 24) {
                // 说明文字
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundColor(.blue)
                        Text("填写说明")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                    }
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Text("• 直接输入秒数，例如：120 表示 2分钟")
                        Text("• 不填写开始时间则从视频开头开始")
                        Text("• 不填写结束时间则检测到视频结束")
                        Text("• 两个都不填则检测整个视频")
                    }
                    .font(.system(size: 12))
                    .foregroundColor(.gray)
                }
                .padding(16)
                .background(Color.blue.opacity(0.1))
                .cornerRadius(12)
                
                // 输入框区域
                VStack(spacing: 20) {
                    // 开始时间输入
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("开始时间")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.white)
                            
                            Spacer()
                            
                            Text("(秒)")
                                .font(.system(size: 12))
                                .foregroundColor(.gray)
                        }
                        
                        TextField("留空从头开始", text: $startTime)
                            .textFieldStyle(CustomTextFieldStyle())
                            .onChange(of: startTime) { _ in
                                validateInput()
                            }
                        
                        // 显示转换后的时间
                        if let seconds = Double(startTime), seconds > 0 {
                            Text("= \(formatTime(seconds))")
                                .font(.system(size: 12))
                                .foregroundColor(.green)
                        }
                    }
                    
                    // 结束时间输入
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("结束时间")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.white)
                            
                            Spacer()
                            
                            Text("(秒)")
                                .font(.system(size: 12))
                                .foregroundColor(.gray)
                        }
                        
                        TextField("留空到结束", text: $endTime)
                            .textFieldStyle(CustomTextFieldStyle())
                            .onChange(of: endTime) { _ in
                                validateInput()
                            }
                        
                        // 显示转换后的时间
                        if let seconds = Double(endTime), seconds > 0 {
                            Text("= \(formatTime(seconds))")
                                .font(.system(size: 12))
                                .foregroundColor(.green)
                        }
                    }
                }
                
                // 错误提示
                if !errorMessage.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.red)
                        Text(errorMessage)
                            .font(.system(size: 13))
                            .foregroundColor(.red)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.1))
                    .cornerRadius(8)
                }
                
                // 预览信息
                VStack(alignment: .leading, spacing: 8) {
                    Text("检测范围预览")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                    
                    HStack {
                        Text(getPreviewText())
                            .font(.system(size: 13))
                            .foregroundColor(.gray)
                        Spacer()
                    }
                    .padding(12)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(8)
                }
            }
            .padding(24)
        }
            
            // 底部按钮
            HStack(spacing: 12) {
                // 取消按钮
                Button(action: onCancel) {
                    Text("取消")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(12)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Color.white.opacity(0.2), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                
                // 确认按钮
                Button(action: handleConfirm) {
                    Text("开始检测")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            LinearGradient(
                                colors: [.brandOrange, .brandRed],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .cornerRadius(12)
                        .shadow(color: .brandOrange.opacity(0.3), radius: 8)
                }
                .buttonStyle(.plain)
                .disabled(!errorMessage.isEmpty)
                .opacity(errorMessage.isEmpty ? 1.0 : 0.5)
            }
            .padding(24)
            .background(Color.black.opacity(0.2))
        }
        .frame(width: 500)
        .frame(maxHeight: 600) // 限制最大高度，确保在小屏幕上可以显示
        .background(Color.darkBg)
        .cornerRadius(16)
        .shadow(color: .black.opacity(0.5), radius: 20)
    }
    
    // MARK: - 私有方法
    
    /// 验证输入
    private func validateInput() {
        errorMessage = ""
        
        // 验证开始时间
        if !startTime.isEmpty {
            guard let start = Double(startTime), start >= 0 else {
                errorMessage = "开始时间必须是非负数"
                return
            }
            
            if start >= videoDuration {
                errorMessage = "开始时间不能大于或等于视频总时长"
                return
            }
        }
        
        // 验证结束时间
        if !endTime.isEmpty {
            guard let end = Double(endTime), end > 0 else {
                errorMessage = "结束时间必须是正数"
                return
            }
            
            if end > videoDuration {
                errorMessage = "结束时间不能大于视频总时长"
                return
            }
        }
        
        // 验证时间范围
        if !startTime.isEmpty && !endTime.isEmpty {
            if let start = Double(startTime), let end = Double(endTime) {
                if start >= end {
                    errorMessage = "开始时间必须小于结束时间"
                    return
                }
            }
        }
    }
    
    /// 处理确认
    private func handleConfirm() {
        validateInput()
        
        if errorMessage.isEmpty {
            let start = startTime.isEmpty ? nil : Double(startTime)
            let end = endTime.isEmpty ? nil : Double(endTime)
            onConfirm(start, end)
        }
    }
    
    /// 获取预览文本
    private func getPreviewText() -> String {
        let start = startTime.isEmpty ? nil : Double(startTime)
        let end = endTime.isEmpty ? nil : Double(endTime)
        
        let startText = start != nil ? formatTime(start!) : "开头"
        let endText = end != nil ? formatTime(end!) : "结束"
        
        return "从 \(startText) 检测到 \(endText)"
    }
    
    /// 格式化时间显示
    /// - Parameter seconds: 秒数
    /// - Returns: 格式化的时间字符串（HH:MM:SS 或 MM:SS）
    private func formatTime(_ seconds: Double) -> String {
        let hours = Int(seconds) / 3600
        let minutes = (Int(seconds) % 3600) / 60
        let secs = Int(seconds) % 60
        
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        } else {
            return String(format: "%d:%02d", minutes, secs)
        }
    }
}

// MARK: - 自定义文本框样式

struct CustomTextFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .font(.system(size: 16, design: .monospaced))
            .padding(12)
            .background(Color.white.opacity(0.05))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.white.opacity(0.2), lineWidth: 1)
            )
    }
}

// MARK: - 预览

#Preview {
    ZStack {
        Color.black.ignoresSafeArea()
        
        TimeRangeDialog(
            videoDuration: 600,
            onConfirm: { start, end in
                print("Start: \(start ?? 0), End: \(end ?? 0)")
            },
            onCancel: {
                print("Cancelled")
            }
        )
    }
}
