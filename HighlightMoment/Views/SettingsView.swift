//
//  SettingsView.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/12/1.
//

import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings = SettingsService.shared
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                // // 标题
                // Text("Preferences")
                //     .font(.system(size: 32, weight: .bold, design: .rounded))
                //     .foregroundStyle(
                //         LinearGradient(colors: [.white, .white.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                //     )
                //     .frame(maxWidth: .infinity, alignment: .leading)
                //     .padding(.horizontal, 24)
                
                // 检测设置卡片
                VStack(alignment: .leading, spacing: 24) {
                    Text("Detection Settings")
                        .font(.headline)
                        .fontWeight(.semibold)
                        .foregroundColor(.white)
                        .padding(.horizontal, 20)
                    
                    // 篮筐置信度
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: "basketball.fill")
                                .foregroundColor(.orange)
                            Text("Rim Confidence Threshold")
                                .foregroundColor(.gray)
                            Spacer()
                            Text(String(format: "%.2f", settings.confRim))
                                .fontWeight(.bold)
                                .foregroundColor(.white)
                        }
                        
                        Slider(value: $settings.confRim, in: 0.1...0.9, step: 0.05)
                            .accentColor(.orange)
                    }
                    .padding()
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(12)
                    
                    // 篮球置信度
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: "basketball.fill")
                                .foregroundColor(.orange)
                            Text("Ball Confidence Threshold")
                                .foregroundColor(.gray)
                            Spacer()
                            Text(String(format: "%.2f", settings.confBall))
                                .fontWeight(.bold)
                                .foregroundColor(.white)
                        }
                        
                        Slider(value: $settings.confBall, in: 0.1...0.9, step: 0.05)
                            .accentColor(.orange)
                    }
                    .padding()
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(12)
                    
                    // 调试模式
                    Toggle(isOn: $settings.debugMode) {
                        HStack {
                            Image(systemName: "ladybug.fill")
                                .foregroundColor(.purple)
                            VStack(alignment: .leading) {
                                Text("Debug Mode")
                                    .foregroundColor(.white)
                                Text("Show detection boxes and confidence scores")
                                    .font(.caption)
                                    .foregroundColor(.gray)
                            }
                        }
                    }
                    .padding()
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(12)
                    .toggleStyle(SwitchToggleStyle(tint: .purple))
                }
                .padding(24)
                .background(Color.black.opacity(0.3))
                .cornerRadius(20)
                .padding(.horizontal)
                
                // 剪辑设置卡片
                VStack(alignment: .leading, spacing: 24) {
                    Text("Clipping Settings")
                        .font(.headline)
                        .fontWeight(.semibold)
                        .foregroundColor(.white)
                        .padding(.horizontal, 20)
                    
                    // 前置时间
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: "scissors")
                                .foregroundColor(.orange)
                            Text("Lead Time (seconds)")
                                .foregroundColor(.gray)
                            Spacer()
                            Text(String(format: "%.1f", settings.clipLeadSeconds))
                                .fontWeight(.bold)
                                .foregroundColor(.white)
                        }
                        Slider(value: $settings.clipLeadSeconds, in: 0.0...10.0, step: 0.5)
                            .accentColor(.orange)
                    }
                    .padding()
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(12)
                    
                    // 后置时间
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: "scissors.circle.fill")
                                .foregroundColor(.orange)
                            Text("Trail Time (seconds)")
                                .foregroundColor(.gray)
                            Spacer()
                            Text(String(format: "%.1f", settings.clipTrailSeconds))
                                .fontWeight(.bold)
                                .foregroundColor(.white)
                        }
                        Slider(value: $settings.clipTrailSeconds, in: 0.0...10.0, step: 0.5)
                            .accentColor(.orange)
                    }
                    .padding()
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(12)
                    
                    // 最大并发导出
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: "bolt.fill")
                                .foregroundColor(.purple)
                            Text("Max Concurrent Exports")
                                .foregroundColor(.gray)
                            Spacer()
                            Text("\(settings.clipMaxConcurrent)")
                                .fontWeight(.bold)
                                .foregroundColor(.white)
                        }
                        Stepper(value: $settings.clipMaxConcurrent, in: 1...8) {
                            Text("")
                        }
                        .labelsHidden()
                    }
                    .padding()
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(12)
                    
                    // 导出超时
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: "timer")
                                .foregroundColor(.blue)
                            Text("Export Timeout (seconds)")
                                .foregroundColor(.gray)
                            Spacer()
                            Text("\(Int(settings.clipExportTimeout))")
                                .fontWeight(.bold)
                                .foregroundColor(.white)
                        }
                        Stepper(value: $settings.clipExportTimeout, in: 30...300, step: 30) {
                            Text("")
                        }
                        .labelsHidden()
                    }
                    .padding()
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(12)
                    
                    // 会话分组与命名
                    Toggle(isOn: $settings.clipGroupBySession) {
                        HStack {
                            Image(systemName: "folder.fill.badge.plus")
                                .foregroundColor(.green)
                            VStack(alignment: .leading) {
                                Text("Group Clips by Session")
                                    .foregroundColor(.white)
                                Text("Create a folder per source video")
                                    .font(.caption)
                                    .foregroundColor(.gray)
                            }
                        }
                    }
                    .padding()
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(12)
                    .toggleStyle(SwitchToggleStyle(tint: .green))
                    
                    Toggle(isOn: $settings.clipFilenameIncludeTimestamp) {
                        HStack {
                            Image(systemName: "text.badge.plus")
                                .foregroundColor(.green)
                            VStack(alignment: .leading) {
                                Text("Include Timestamp in Filename")
                                    .foregroundColor(.white)
                                Text("Use event time in generated clip name")
                                    .font(.caption)
                                    .foregroundColor(.gray)
                            }
                        }
                    }
                    .padding()
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(12)
                    .toggleStyle(SwitchToggleStyle(tint: .green))
                }
                .padding(24)
                .background(Color.black.opacity(0.3))
                .cornerRadius(20)
                .padding(.horizontal)
                
                // UI 设置
                // VStack(alignment: .leading, spacing: 24) {
                //     Text("Interface Settings")
                //         .font(.headline)
                //         .fontWeight(.semibold)
                //         .foregroundColor(.white)
                //         .padding(.horizontal, 20)
                    
                //     // 日志显示数量
                //     VStack(alignment: .leading, spacing: 12) {
                //         HStack {
                //             Image(systemName: "list.bullet.rectangle.fill")
                //                 .foregroundColor(.blue)
                //             Text("Max Log Entries")
                //                 .foregroundColor(.gray)
                //             Spacer()
                //             Text("\(settings.dashboardMaxLogs)")
                //                 .fontWeight(.bold)
                //                 .foregroundColor(.white)
                //         }
                        
                //         Slider(value: Binding(
                //              get: { Double(settings.dashboardMaxLogs) },
                //              set: { settings.dashboardMaxLogs = Int($0) }
                //          ), in: 5...100, step: 5)
                //         .accentColor(.blue)
                        
                //         HStack {
                //             Text("5")
                //                 .font(.caption2)
                //                 .foregroundColor(.gray)
                //             Spacer()
                //             Text("100")
                //                 .font(.caption2)
                //                 .foregroundColor(.gray)
                //         }
                //     }
                //     .padding()
                //     .background(Color.white.opacity(0.05))
                //     .cornerRadius(12)
                    
                //     // 日志行数限制
                //     VStack(alignment: .leading, spacing: 12) {
                //         HStack {
                //             Image(systemName: "text.alignleft")
                //                 .foregroundColor(.blue)
                //             Text("Log Line Limit")
                //                 .foregroundColor(.gray)
                //             Spacer()
                //             Text("\(settings.logLineLimit)")
                //                 .fontWeight(.bold)
                //                 .foregroundColor(.white)
                //         }
                        
                //         Stepper(value: $settings.logLineLimit, in: 1...10) {
                //             Text("Max lines per log")
                //                 .font(.caption)
                //                 .foregroundColor(.gray)
                //         }
                //     }
                //     .padding()
                //     .background(Color.white.opacity(0.05))
                //     .cornerRadius(12)
                // }
                // .padding(24)
                // .background(Color.black.opacity(0.3))
                // .cornerRadius(20)
                // .padding(.horizontal)
                
                // // 重置按钮
                // Button(action: {
                //     withAnimation {
                //         settings.resetToDefaults()
                //     }
                // }) {
                //     HStack {
                //         Image(systemName: "arrow.counterclockwise")
                //         Text("Reset to Defaults")
                //     }
                //     .frame(maxWidth: .infinity)
                //     .padding()
                //     .background(Color.white.opacity(0.1))
                //     .foregroundColor(.white)
                //     .cornerRadius(12)
                // }
                // .padding(.horizontal, 40)
                // .padding(.bottom, 40)  
            }
            .padding(.top, 20)

            // 关于卡片
            VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Image(systemName: "info.circle.fill")
                            .foregroundColor(.brandOrange)
                            .font(.title2)
                        Text("About")
                            .font(.subheadline)
                            .fontWeight(.medium)
                            .foregroundColor(.white)
                        Spacer()
                    }
                

            VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: "sportscourt.fill")
                                .font(.title2)
                                .foregroundColor(.brandOrange)
                            Text("Basketball Highlight AI")
                                .font(.headline)
                                .fontWeight(.semibold)
                                .foregroundColor(.white)
                        }

            Text("Version 1.0.0")
                            .font(.caption)
                            .foregroundColor(.gray)
                        
                        Text("Advanced AI-powered basketball highlight detection and automatic editing system.")
                            .font(.caption)
                            .foregroundColor(.gray)
                    }
                }
                .padding(20)
                .background(Color.white.opacity(0.03))
                .cornerRadius(16)
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.1), lineWidth: 1))
                .padding(.horizontal, 24)
                
                // 添加一些底部填充
                Color.clear.padding(.bottom, 40)
            
                        

        }
        .background(Color.darkBg)
    }
}

struct SettingsView_Previews: PreviewProvider {
    static var previews: some View {
        SettingsView()
    }
}
