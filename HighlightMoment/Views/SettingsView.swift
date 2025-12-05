//
//  SettingsView.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

import SwiftUI

struct SettingsView: View {
    @AppStorage("confRim") var confRim: Double = 0.15
    @AppStorage("confBall") var confBall: Double = 0.15
    @AppStorage("debugMode") var debugMode: Bool = true
    
    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("篮筐置信度", systemImage: "basketball.circle.fill")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.orange)
                        Spacer()
                        Text(String(format: "%.0f%%", confRim * 100))
                            .fontWeight(.bold)
                            .monospacedDigit()
                    }
                    
                    Slider(value: $confRim, in: 0.05...0.8, step: 0.05) {
                        Text("Label")
                    } minimumValueLabel: {
                        Text("灵敏").font(.caption)
                    } maximumValueLabel: {
                        Text("严格").font(.caption)
                    }
                    .tint(.orange)
                }
                .padding(.vertical, 4)
                
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("篮球置信度", systemImage: "circle.circle.fill")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.red)
                        Spacer()
                        Text(String(format: "%.0f%%", confBall * 100))
                            .fontWeight(.bold)
                            .monospacedDigit()
                    }
                    
                    Slider(value: $confBall, in: 0.1...0.8, step: 0.05) {
                        Text("Label")
                    } minimumValueLabel: {
                        Text("灵敏").font(.caption)
                    } maximumValueLabel: {
                        Text("严格").font(.caption)
                    }
                    .tint(.red)
                }
                .padding(.vertical, 4)
            } header: {
                Text("AI 识别阈值")
            } footer: {
                Text("较低的值能检测到更多物体，但可能导致误报。较高的值更精准，但可能漏检。")
                    .font(.caption)
            }
            
            Section(header: Text("开发者选项")) {
                Toggle(isOn: $debugMode) {
                    Label("详细调试日志", systemImage: "ladybug.fill")
                        .symbolRenderingMode(.multicolor)
                }
            }
        }
        .formStyle(.grouped) // 现代分组风格
        .navigationTitle("系统设置")
        #if os(macOS)
        .padding()
        .frame(minWidth: 400, maxWidth: 600)
        #endif
    }
}
