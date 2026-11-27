//
//  SplashView.swift
//  HighlightMoment
//
//  启动开屏页：品牌 Logo + 名称，短暂停留后淡出
//

import SwiftUI

struct SplashView: View {
    @EnvironmentObject var localization: LocalizationManager

    @State private var logoScale: CGFloat = 0.86
    @State private var logoOpacity: Double = 0
    @State private var glowOpacity: Double = 0.25
    @State private var textOffset: CGFloat = 10
    @State private var textOpacity: Double = 0

    var body: some View {
        ZStack {
            // 与主界面一致的深色底，避免开屏与主窗口色差
            LinearGradient(
                colors: [Color.darkBg, Color(red: 0.05, green: 0.06, blue: 0.09)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 22) {
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color.brandOrange.opacity(glowOpacity),
                                    Color.brandOrange.opacity(0)
                                ],
                                center: .center,
                                startRadius: 10,
                                endRadius: 120
                            )
                        )
                        .frame(width: 260, height: 260)

                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 136, height: 136)
                        .shadow(color: .brandOrange.opacity(0.35), radius: 24)
                }
                .scaleEffect(logoScale)
                .opacity(logoOpacity)

                VStack(spacing: 8) {
                    Text("HighlightMoment")
                        .font(.system(size: 30, weight: .heavy, design: .rounded))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [.white, .white.opacity(0.72)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                    Text(localization.isChinese ? "AI 篮球高光剪辑" : "AI Basketball Highlight Editor")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.secondary)
                        .tracking(0.6)
                }
                .offset(y: textOffset)
                .opacity(textOpacity)
            }

            VStack {
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.neonGreen)
                    Text(localization.isChinese ? "全程本地处理 · 视频不上传" : "Processed locally · Nothing uploaded")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary.opacity(0.8))
                }
                .padding(.bottom, 36)
                .opacity(textOpacity)
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) {
                logoScale = 1.0
                logoOpacity = 1.0
                glowOpacity = 0.42
            }
            withAnimation(.easeOut(duration: 0.45).delay(0.18)) {
                textOffset = 0
                textOpacity = 1.0
            }
        }
    }
}

struct SplashView_Previews: PreviewProvider {
    static var previews: some View {
        SplashView()
            .environmentObject(LocalizationManager.shared)
            .frame(width: 1000, height: 700)
    }
}
