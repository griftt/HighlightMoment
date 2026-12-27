#if os(iOS)
//
//  StudioAnalysisProgressView.swift
//  HighlightMoment
//
//  端侧实时分析进度视图：玻璃环形进度、分段指示、防熄屏徽章、热节流指示器与触控暂停/停止
//

import SwiftUI

struct StudioAnalysisProgressView: View {
    let progressState: IOSAnalysisProgressState
    let onPause: () -> Void
    let onResume: () -> Void
    let onStop: () -> Void

    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var localization = LocalizationManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var showStopConfirmation = false
    @State private var isPulseActive = false

    var body: some View {
        let _ = localization.currentLanguage
        let palette = theme.palette
        let isDark = colorScheme == .dark

        VStack(spacing: 16) {
            headerCard(palette: palette, isDark: isDark)

            IOSGlassCard(cornerRadius: 24, padding: 20, isHighlighted: true) {
                VStack(spacing: 18) {
                    progressRing(palette: palette, isDark: isDark)
                    metricsGrid(palette: palette, isDark: isDark)
                    thermalBanner(isDark: isDark)
                }
            }

            controlDock()
        }
        .onAppear {
            updatePulseAnimation()
        }
        .onChange(of: progressState.thermalLevel) { _, _ in
            updatePulseAnimation()
        }
        .onChange(of: reduceMotion) { _, _ in
            updatePulseAnimation()
        }
        .alert(
            IOSLocalization.t("ios_analysis_stop_confirm_title"),
            isPresented: $showStopConfirmation
        ) {
            Button(IOSLocalization.t("ios_analysis_stop"), role: .destructive) {
                IOSHaptics.warning()
                onStop()
            }
            Button(IOSLocalization.t("ios_common_cancel"), role: .cancel) {}
        } message: {
            Text(IOSLocalization.t("ios_analysis_stop_confirm_message"))
        }
    }

    // MARK: - Header & Keep-Awake Badge

    private func headerCard(palette: ThemePalette, isDark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Text(IOSLocalization.t("ios_analysis_title"))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.primary)

                Spacer()

                IOSGlassBadge(
                    IOSLocalization.t(
                        "ios_analysis_segment_indicator",
                        max(1, progressState.currentSegmentIndex),
                        max(1, progressState.totalSegments)
                    ),
                    systemImage: "film.stack",
                    tint: palette.accent
                )
                .monospacedDigit()
            }

            if progressState.isKeepAwakeActive {
                IOSGlassBadge(
                    IOSLocalization.t("ios_analysis_keep_awake"),
                    systemImage: "sun.max.fill",
                    tint: isDark ? palette.accentLight : palette.accentDeep
                )
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.95)))
            }
        }
        .animation(IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion), value: progressState.isKeepAwakeActive)
    }

    // MARK: - Animated Glass Progress Ring

    private func progressRing(palette: ThemePalette, isDark: Bool) -> some View {
        let clampedProgress = min(max(progressState.progress, 0), 1)
        let percentage = Int((clampedProgress * 100).rounded())

        return ZStack {
            Circle()
                .stroke(
                    isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.08),
                    lineWidth: 14
                )

            if !reduceTransparency {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                palette.accent.opacity(isDark ? 0.14 : 0.08),
                                Color.clear
                            ],
                            center: .center,
                            startRadius: 20,
                            endRadius: 94
                        )
                    )
            }

            Circle()
                .trim(from: 0, to: clampedProgress)
                .stroke(
                    AngularGradient(
                        colors: [
                            palette.accentDeep,
                            palette.accent,
                            palette.accentLight,
                            palette.accent
                        ],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: 14, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: palette.accent.opacity(isDark ? 0.45 : 0.22), radius: 10, x: 0, y: 2)
                .animation(
                    IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion),
                    value: clampedProgress
                )

            VStack(spacing: 6) {
                Text("\(percentage)%")
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .contentTransition(reduceMotion ? .identity : .numericText())

                Text(IOSLocalization.t(progressState.stageKey))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(progressState.isPaused ? Color.brandOrange : palette.accentLight)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 14)
            }
        }
        .frame(width: 184, height: 184)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(IOSLocalization.t(progressState.stageKey)))
        .accessibilityValue(Text("\(percentage)%"))
    }

    // MARK: - Live Metrics Grid

    private func metricsGrid(palette: ThemePalette, isDark: Bool) -> some View {
        HStack(spacing: 10) {
            metricTile(
                title: IOSLocalization.t("ios_analysis_metric_goals"),
                value: "\(progressState.goalsDetected)",
                icon: "basketball.fill",
                tint: palette.accent,
                isDark: isDark
            )

            metricTile(
                title: IOSLocalization.t("ios_analysis_metric_fps"),
                value: progressState.currentFPS > 0.1
                    ? String(format: "%.1f", progressState.currentFPS)
                    : "—",
                icon: "speedometer",
                tint: Color.neonBlue,
                isDark: isDark
            )

            metricTile(
                title: IOSLocalization.t("ios_analysis_metric_eta"),
                value: formattedETA(progressState.estimatedRemainingSeconds),
                icon: "timer",
                tint: Color.neonGreen,
                isDark: isDark
            )
        }
    }

    private func metricTile(
        title: String,
        value: String,
        icon: String,
        tint: Color,
        isDark: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }

            Text(value)
                .font(.headline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.06),
                    lineWidth: 1
                )
        )
    }

    // MARK: - Thermal Throttling Indicator

    private func thermalBanner(isDark: Bool) -> some View {
        let level = progressState.thermalLevel
        let tint = thermalTint(for: level)
        let shouldPulse = !reduceMotion && (level == .serious || level == .critical)

        return HStack(spacing: 10) {
            ZStack {
                if shouldPulse {
                    Circle()
                        .fill(tint.opacity(0.35))
                        .frame(width: 24, height: 24)
                        .scaleEffect(isPulseActive ? 1.35 : 0.85)
                        .opacity(isPulseActive ? 0.15 : 0.65)
                }

                Image(systemName: thermalIcon(for: level))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
            }
            .frame(width: 26, height: 26)

            Text(IOSLocalization.t(level.localizedKey))
                .font(.caption.weight(.medium))
                .foregroundStyle(level.isThrottling ? .primary : .secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tint.opacity(isDark ? 0.14 : 0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tint.opacity(isDark ? 0.35 : 0.25), lineWidth: 1)
        )
        .animation(IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion), value: level)
    }

    // MARK: - Touch Controls (48pt+)

    private func controlDock() -> some View {
        HStack(spacing: 12) {
            Button {
                IOSHaptics.medium()
                if progressState.isPaused {
                    onResume()
                } else {
                    onPause()
                }
            } label: {
                Label(
                    IOSLocalization.t(progressState.isPaused ? "ios_analysis_resume" : "ios_analysis_pause"),
                    systemImage: progressState.isPaused ? "play.fill" : "pause.fill"
                )
            }
            .buttonStyle(.iosGlass(progressState.isPaused ? .primary : .secondary, expandsHorizontally: true))

            Button {
                IOSHaptics.light()
                showStopConfirmation = true
            } label: {
                Label(
                    IOSLocalization.t("ios_analysis_stop"),
                    systemImage: "stop.fill"
                )
            }
            .buttonStyle(.iosGlass(.destructive, expandsHorizontally: true))
        }
    }

    // MARK: - Helpers

    private func updatePulseAnimation() {
        let shouldPulse = !reduceMotion && (progressState.thermalLevel == .serious || progressState.thermalLevel == .critical)
        if shouldPulse {
            isPulseActive = false
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                isPulseActive = true
            }
        } else {
            withAnimation(.easeInOut(duration: 0.18)) {
                isPulseActive = false
            }
        }
    }

    private func thermalTint(for level: IOSThermalLevel) -> Color {
        switch level {
        case .nominal: return .neonGreen
        case .fair: return .neonBlue
        case .serious: return .brandOrange
        case .critical: return .brandRed
        }
    }

    private func thermalIcon(for level: IOSThermalLevel) -> String {
        switch level {
        case .nominal: return "thermometer.low"
        case .fair: return "thermometer.medium"
        case .serious: return "thermometer.sun.fill"
        case .critical: return "exclamationmark.triangle.fill"
        }
    }

    private func formattedETA(_ seconds: TimeInterval?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else {
            return IOSLocalization.t("ios_analysis_eta_calculating")
        }
        let total = Int(seconds.rounded())
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
#endif
