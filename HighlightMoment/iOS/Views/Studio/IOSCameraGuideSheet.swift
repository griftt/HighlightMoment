#if os(iOS)
//
//  IOSCameraGuideSheet.swift
//  HighlightMoment
//
//  iPhone 机位拍摄与光线指南弹窗（仅端侧自动识筐，无手动框筐步骤）
//

import SwiftUI
import UIKit

struct IOSCameraGuideSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var localization = LocalizationManager.shared

    var body: some View {
        let _ = localization.currentLanguage
        let palette = theme.palette
        let isDark = colorScheme == .dark

        NavigationStack {
            ZStack {
                IOSGlassBackground()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        headerSection(palette: palette)
                        illustrationCard(palette: palette, isDark: isDark)
                        tipsSection(palette: palette, isDark: isDark)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
            }
            .navigationTitle(IOSLocalization.t("ios_guide_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        IOSHaptics.light()
                        dismiss()
                    } label: {
                        Text(IOSLocalization.t("ios_common_done"))
                            .font(.body.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44)
                    }
                }
            }
        }
    }

    private func headerSection(palette: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            IOSGlassBadge(
                IOSLocalization.t("ios_studio_offline_badge"),
                systemImage: "sparkles",
                tint: palette.accent
            )

            Text(IOSLocalization.t("ios_guide_subtitle"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func illustrationCard(palette: ThemePalette, isDark: Bool) -> some View {
        IOSGlassCard(cornerRadius: 22, padding: 14, isHighlighted: true) {
            VStack(spacing: 12) {
                if let guideImage = UIImage(named: "CameraAngleGuide") {
                    Image(uiImage: guideImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityLabel(Text(IOSLocalization.t("ios_guide_tip_angle_title")))
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        palette.accent.opacity(isDark ? 0.22 : 0.14),
                                        palette.panelBg.opacity(isDark ? 0.65 : 0.10)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(height: 170)

                        HStack(spacing: 24) {
                            Image(systemName: "iphone.gen3")
                                .font(.system(size: 42, weight: .medium))
                                .foregroundStyle(.primary.opacity(0.85))
                            Image(systemName: "arrow.right")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(palette.accent)
                            ZStack {
                                Circle()
                                    .strokeBorder(palette.accent.opacity(0.45), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                                    .frame(width: 78, height: 78)
                                Image(systemName: "basketball.fill")
                                    .font(.system(size: 38))
                                    .foregroundStyle(palette.accent)
                            }
                        }
                    }
                    .accessibilityHidden(true)
                }

                if let logicImage = UIImage(named: "GoalLogicGuide") {
                    Image(uiImage: logicImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func tipsSection(palette: ThemePalette, isDark: Bool) -> some View {
        VStack(spacing: 12) {
            guideRow(
                icon: "viewfinder",
                tint: palette.accent,
                titleKey: "ios_guide_tip_angle_title",
                descKey: "ios_guide_tip_angle_desc",
                isDark: isDark
            )
            guideRow(
                icon: "iphone.gen3.radiowaves.left.and.right",
                tint: Color.neonBlue,
                titleKey: "ios_guide_tip_stability_title",
                descKey: "ios_guide_tip_stability_desc",
                isDark: isDark
            )
            guideRow(
                icon: "sun.max.fill",
                tint: Color.neonGreen,
                titleKey: "ios_guide_tip_lighting_title",
                descKey: "ios_guide_tip_lighting_desc",
                isDark: isDark
            )
            guideRow(
                icon: "rotate.right.fill",
                tint: Color.neonPurple,
                titleKey: "ios_guide_tip_upside_down_title",
                descKey: "ios_guide_tip_upside_down_desc",
                isDark: isDark
            )
        }
    }

    private func guideRow(
        icon: String,
        tint: Color,
        titleKey: String,
        descKey: String,
        isDark: Bool
    ) -> some View {
        IOSGlassCard(cornerRadius: 18, padding: 14) {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(tint.opacity(isDark ? 0.20 : 0.12))
                        .frame(width: 42, height: 42)
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(IOSLocalization.t(titleKey))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(IOSLocalization.t(descKey))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
        }
    }
}
#endif
