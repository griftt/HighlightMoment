#if os(iOS)
//
//  IOSLaunchSplashView.swift
//  HighlightMoment
//
//  0. 启动页：曜石黑底 + 主题橙暖光 + 烟熏玻璃圆角方标 + HighlightMoment 品牌字标与微光进度条
//

import SwiftUI

struct IOSLaunchSplashView: View {
    @ObservedObject private var localization = LocalizationManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var shimmerOffset: CGFloat = -1.0

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    var body: some View {
        let _ = localization.currentLanguage

        ZStack {
            IOSObsidianAmbientCanvas(glowIntensity: 0.92)

            VStack {
                Spacer()

                VStack(spacing: 0) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        IOSDesign.themeOrange.opacity(0.30),
                                        Color(red: 24.0 / 255.0, green: 17.0 / 255.0, blue: 14.0 / 255.0).opacity(0.88)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 24, style: .continuous)
                                    .strokeBorder(
                                        Color(red: 1.0, green: 148.0 / 255.0, blue: 82.0 / 255.0).opacity(0.45),
                                        lineWidth: 1
                                    )
                            )
                            .shadow(color: IOSDesign.themeOrange.opacity(0.32), radius: 24, x: 0, y: 12)

                        IOSHoopBrandMark(size: 54)
                    }
                    .frame(width: 92, height: 92)
                    .padding(.bottom, 22)

                    Text("HighlightMoment")
                        .font(.system(size: 27, weight: .bold))
                        .tracking(-0.4)
                        .foregroundStyle(IOSDesign.textPrimary)

                    Text(IOSLocalization.t("ios_v3_splash_subtitle"))
                        .font(.subheadline)
                        .foregroundStyle(IOSDesign.textSecondary)
                        .padding(.top, 6)

                    // 微光加载条
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.14))

                            Capsule(style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [IOSDesign.themeOrange, IOSDesign.themeOrangeSoftText],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: geo.size.width * 0.55)
                                .offset(x: reduceMotion ? geo.size.width * 0.22 : shimmerOffset * geo.size.width)
                        }
                    }
                    .frame(width: 48, height: 4)
                    .clipShape(Capsule(style: .continuous))
                    .padding(.top, 20)
                }

                Spacer()

                Text(IOSLocalization.t("ios_v3_splash_footer", appVersion))
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(1.6)
                    .monospacedDigit()
                    .foregroundStyle(IOSDesign.textTertiary)
                    .padding(.bottom, 28)
            }
            .padding(.horizontal, 24)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            guard !reduceMotion else { return }
            shimmerOffset = -0.6
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: false)) {
                shimmerOffset = 1.15
            }
        }
    }
}
#endif
