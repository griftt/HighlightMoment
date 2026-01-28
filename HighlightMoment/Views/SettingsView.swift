//
//  SettingsView.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/12/1.
//

import SwiftUI

struct SettingsView: View {
    @AppStorage("confRim") var confRim: Double = 0.15
    @AppStorage("confBall") var confBall: Double = 0.15
    @AppStorage("debugMode") var debugMode: Bool = true
    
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
                                .font(.title2)
                            Text("Rim Detection")
                                .font(.subheadline)
                                .fontWeight(.medium)
                                .foregroundColor(.white)
                            Spacer()
                            Text("\(String(format: "%.2f", confRim))")
                                .font(.subheadline)
                                .fontWeight(.bold)
                                .foregroundColor(.orange)
                        }
                        
                        VStack(spacing: 8) {
                            Slider(value: $confRim, in: 0.05...0.5, step: 0.05)
                                .accentColor(.orange)
                            HStack {
                                Text("Low")
                                    .font(.caption2)
                                    .foregroundColor(.gray)
                                Spacer()
                                Text("High")
                                    .font(.caption2)
                                    .foregroundColor(.gray)
                            }
                        }
                    }
                    .padding(20)
                    
                    Divider()
                        .background(Color.white.opacity(0.1))
                        .padding(.horizontal, 20)
                    
                    // 篮球置信度
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: "circle.fill")
                                .foregroundColor(.neonBlue)
                                .font(.title2)
                            Text("Ball Detection")
                                .font(.subheadline)
                                .fontWeight(.medium)
                                .foregroundColor(.white)
                            Spacer()
                            Text("\(String(format: "%.2f", confBall))")
                                .font(.subheadline)
                                .fontWeight(.bold)
                                .foregroundColor(.neonBlue)
                        }
                        
                        VStack(spacing: 8) {
                            Slider(value: $confBall, in: 0.05...0.5, step: 0.05)
                                .accentColor(.neonBlue)
                            HStack {
                                Text("Low")
                                    .font(.caption2)
                                    .foregroundColor(.gray)
                                Spacer()
                                Text("High")
                                    .font(.caption2)
                                    .foregroundColor(.gray)
                            }
                        }
                    }
                    .padding(20)
                }
                .background(Color.white.opacity(0.03))
                .cornerRadius(16)
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.1), lineWidth: 1))
                .padding(.horizontal, 24)
                
                // 调试模式卡片
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Image(systemName: "ladybug.fill")
                            .foregroundColor(.green)
                            .font(.title2)
                        Text("Debug Mode")
                            .font(.subheadline)
                            .fontWeight(.medium)
                            .foregroundColor(.white)
                        Spacer()
                        Toggle("", isOn: $debugMode)
                            .toggleStyle(SwitchToggleStyle(tint: .green))
                    }
                    
                    Text("Enable detailed logging for debugging. More verbose output in console.")
                        .font(.caption)
                        .foregroundColor(.gray)
                }
                .padding(20)
                .background(Color.white.opacity(0.03))
                .cornerRadius(16)
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.1), lineWidth: 1))
                .padding(.horizontal, 24)
                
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
        }
        .background(Color.darkBg.ignoresSafeArea())
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SettingsView_Previews: PreviewProvider {
    static var previews: some View {
        SettingsView()
    }
}