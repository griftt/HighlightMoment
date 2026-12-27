#if os(iOS)
//
//  StudioCheckpointBannerView.swift
//  HighlightMoment
//
//  顶部紧凑断点续跑条：清晰展示场次名、进度百分比、完整已存进球数、一键「继续识别」与安静丢弃选项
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

    private var accentColor: Color {
        IOSDesign.accent(for: theme.currentTheme, colorScheme: colorScheme)
    }

    private var estimatedProgress: Double {
        let totalDuration = checkpoint.segments.reduce(0) { $0 + $1.effectiveDuration }
        guard totalDuration > 0.1 else { return 0 }
        let idx = min(max(0, checkpoint.currentSegmentIndex), checkpoint.segments.count)
        let prior = checkpoint.segments.prefix(idx).reduce(0) { $0 + $1.effectiveDuration }
        let currentPart: TimeInterval
        if idx < checkpoint.segments.count {
            let seg = checkpoint.segments[idx]
            currentPart = max(0, min(checkpoint.lastProcessedTime - seg.effectiveStartTime, seg.effectiveDuration))
        } else {
            currentPart = 0
        }
        return min(max((prior + currentPart) / totalDuration, 0), 0.99)
    }

    var body: some View {
        let _ = localization.currentLanguage
        let percent = Int((estimatedProgress * 100).rounded())
        let savedGoals = checkpoint.exportedClipRelativePaths.count

        IOSSurfaceCard(cornerRadius: 16, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accentColor)
                        .frame(width: 30, height: 30)
                        .background(
                            accentColor.opacity(colorScheme == .dark ? 0.18 : 0.11),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .accessibilityHidden(true)

                    Text(checkpoint.sessionName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text("\(percent)%")
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(accentColor)

                    Spacer(minLength: 4)

                    Button {
                        IOSHaptics.light()
                        showDiscardConfirmation = true
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(IOSLocalization.t("ios_checkpoint_discard")))
                }

                ProgressView(value: estimatedProgress)
                    .tint(accentColor)

                HStack(alignment: .center, spacing: 10) {
                    Text(
                        IOSLocalization.t(
                            "ios_checkpoint_subtitle",
                            min(max(1, checkpoint.currentSegmentIndex + 1), max(1, checkpoint.segments.count)),
                            max(1, checkpoint.segments.count),
                            savedGoals
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)

                    Spacer(minLength: 6)

                    Button {
                        IOSHaptics.medium()
                        onResume()
                    } label: {
                        Text(IOSLocalization.t("ios_home_resume_cta"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 32)
                            .background(
                                IOSDesign.primaryFill(for: theme.currentTheme, colorScheme: colorScheme),
                                in: Capsule(style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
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
    }
}
#endif
