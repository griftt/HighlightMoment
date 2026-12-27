#if os(iOS)
//
//  StudioCheckpointBannerView.swift
//  HighlightMoment
//
//  断点续跑横幅：展示中断场次、相对更新时间、分段进度与恢复/丢弃确认
//

import SwiftUI

struct StudioCheckpointBannerView: View {
    let checkpoint: IOSAnalysisCheckpoint
    let onResume: () -> Void
    let onDiscard: () -> Void

    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var localization = LocalizationManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var showDiscardConfirmation = false

    var body: some View {
        let _ = localization.currentLanguage
        let palette = theme.palette
        let isDark = colorScheme == .dark
        let totalSegments = max(1, checkpoint.segments.count)
        let currentSegment = min(max(1, checkpoint.currentSegmentIndex + 1), totalSegments)
        let savedGoals = checkpoint.exportedClipRelativePaths.count

        IOSGlassCard(cornerRadius: 20, padding: 16, isHighlighted: true) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(palette.accent.opacity(isDark ? 0.22 : 0.14))
                            .frame(width: 40, height: 40)
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(palette.accent)
                            .accessibilityHidden(true)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(IOSLocalization.t("ios_checkpoint_title"))
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)

                            Spacer(minLength: 4)

                            Text(relativeDateString(from: checkpoint.updatedAt))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Text(checkpoint.sessionName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.accentLight)
                            .lineLimit(1)

                        Text(
                            IOSLocalization.t(
                                "ios_checkpoint_subtitle",
                                currentSegment,
                                totalSegments,
                                savedGoals
                            )
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        IOSHaptics.medium()
                        onResume()
                    } label: {
                        Label(
                            IOSLocalization.t("ios_checkpoint_resume"),
                            systemImage: "play.fill"
                        )
                    }
                    .buttonStyle(.iosGlass(.primary, compact: true, expandsHorizontally: true))

                    Button {
                        IOSHaptics.light()
                        showDiscardConfirmation = true
                    } label: {
                        Text(IOSLocalization.t("ios_checkpoint_discard"))
                    }
                    .buttonStyle(.iosGlass(.secondary, compact: true))
                }
            }
        }
        .alert(
            IOSLocalization.t("ios_checkpoint_discard_confirm_title"),
            isPresented: $showDiscardConfirmation
        ) {
            Button(IOSLocalization.t("ios_checkpoint_discard"), role: .destructive) {
                IOSHaptics.warning()
                onDiscard()
            }
            Button(IOSLocalization.t("ios_common_cancel"), role: .cancel) {}
        } message: {
            Text(IOSLocalization.t("ios_checkpoint_discard_confirm_message"))
        }
        .accessibilityElement(children: .contain)
    }

    private func relativeDateString(from date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: IOSLocalization.currentLanguageCode)
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
#endif
