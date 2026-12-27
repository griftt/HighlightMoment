#if os(iOS)
//
//  StudioAnalysisProgressView.swift
//  HighlightMoment
//
//  非一级页 · Step 2 实时分析舞台：左上圆形玻璃返回键 `<`（保留断点返回首页）、
//  主题橙发光进度环、已发现总球数、必填实时帧率 XX.X FPS + 已用/剩余时间遥测、
//  中部严格最新 3 球缩略图卡片流与底部防熄屏/暂停/停止控制
//

import SwiftUI
import AVFoundation
import UIKit

struct StudioAnalysisProgressView: View {
    let progressState: IOSAnalysisProgressState
    let liveGoalFeed: IOSLiveDetectedGoalFeed
    let elapsedSecondsOverride: TimeInterval?
    let onPause: () -> Void
    let onResume: () -> Void
    let onBackToHome: () -> Void
    let onStop: () -> Void

    @ObservedObject private var localization = LocalizationManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showStopConfirmation = false
    @State private var showBackConfirmation = false
    @State private var isPulseActive = false
    @State private var startedAt: Date = Date()
    @State private var liveElapsedSeconds: TimeInterval = 0

    init(
        progressState: IOSAnalysisProgressState,
        liveGoalFeed: IOSLiveDetectedGoalFeed,
        elapsedSecondsOverride: TimeInterval? = nil,
        onPause: @escaping () -> Void,
        onResume: @escaping () -> Void,
        onBackToHome: @escaping () -> Void,
        onStop: @escaping () -> Void
    ) {
        self.progressState = progressState
        self.liveGoalFeed = liveGoalFeed
        self.elapsedSecondsOverride = elapsedSecondsOverride
        self.onPause = onPause
        self.onResume = onResume
        self.onBackToHome = onBackToHome
        self.onStop = onStop
    }

    private var totalGoalsCount: Int {
        max(progressState.goalsDetected, liveGoalFeed.totalDetectedCount)
    }

    private var latestThreeGoals: [IOSAnalyzedClipPayload] {
        Array(liveGoalFeed.visibleGoals.prefix(IOSLiveDetectedGoalFeed.maxVisibleCount))
    }

    private var displayedElapsedSeconds: TimeInterval {
        elapsedSecondsOverride ?? liveElapsedSeconds
    }

    private var formattedFPS: String {
        IOSAnalysisTelemetryFormatter.formatFPS(progressState.currentFPS)
    }

    var body: some View {
        let _ = localization.currentLanguage

        ZStack(alignment: .bottom) {
            IOSObsidianAmbientCanvas(glowIntensity: 0.90)

            VStack(spacing: 0) {
                topNavBar

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 16) {
                        progressHeroCard
                        liveRecentGoalsSection
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 128)
                }
            }

            bottomControlFooter
        }
        .preferredColorScheme(.dark)
        .onAppear {
            startedAt = Date()
            updatePulseAnimation()
        }
        .onChange(of: progressState.thermalLevel) { _, _ in updatePulseAnimation() }
        .onChange(of: reduceMotion) { _, _ in updatePulseAnimation() }
        .task {
            guard elapsedSecondsOverride == nil else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if !progressState.isPaused {
                    liveElapsedSeconds = max(0, Date().timeIntervalSince(startedAt))
                }
            }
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
        .alert(
            IOSLocalization.t("ios_analysis_stop_confirm_title"),
            isPresented: $showBackConfirmation
        ) {
            Button(IOSLocalization.t("ios_v3_tab_home"), role: .destructive) {
                IOSHaptics.light()
                onBackToHome()
            }
            Button(IOSLocalization.t("ios_common_cancel"), role: .cancel) {}
        } message: {
            Text(IOSLocalization.t("ios_analysis_stop_confirm_message"))
        }
    }

    // MARK: - Top Navigation Bar (Left Circular Back < + Right Segment Pill)

    private var topNavBar: some View {
        HStack {
            IOSGlassCircleButton(
                systemImage: "chevron.left",
                accessibilityLabel: IOSLocalization.t("ios_v3_tab_home")
            ) {
                if elapsedSecondsOverride != nil {
                    onBackToHome()
                } else {
                    showBackConfirmation = true
                }
            }

            Spacer()

            Text(IOSLocalization.t("ios_analysis_title"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(IOSDesign.textPrimary)

            Spacer()

            Text(
                IOSLocalization.t(
                    "ios_analysis_segment_indicator",
                    max(1, progressState.currentSegmentIndex),
                    max(1, progressState.totalSegments)
                )
            )
            .font(.system(size: 11.5, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(IOSDesign.themeOrangeSoftText)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(IOSDesign.themeOrange.opacity(0.20), in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).strokeBorder(IOSDesign.glassBorderHighlight, lineWidth: 0.8))
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    // MARK: - Progress Ring + Live FPS Readout Telemetry Card

    private var progressHeroCard: some View {
        let clampedProgress = min(max(progressState.progress, 0), 1)
        let percentage = Int((clampedProgress * 100).rounded())

        return IOSSmokedGlassCard(cornerRadius: 20, padding: 18, highlighted: true) {
            VStack(spacing: 14) {
                HStack(spacing: 18) {
                    ZStack {
                        Circle()
                            .stroke(Color.white.opacity(0.12), lineWidth: 9)

                        Circle()
                            .trim(from: 0, to: clampedProgress)
                            .stroke(
                                LinearGradient(
                                    colors: [IOSDesign.themeOrange, IOSDesign.themeOrangeSoftText],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                style: StrokeStyle(lineWidth: 9, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .shadow(color: IOSDesign.themeOrange.opacity(0.55), radius: 8, x: 0, y: 0)
                            .animation(
                                IOSMotion.adaptive(IOSMotion.fluid, reduceMotion: reduceMotion),
                                value: clampedProgress
                            )

                        Text("\(percentage)%")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(IOSDesign.textPrimary)
                            .contentTransition(reduceMotion ? .identity : .numericText())
                    }
                    .frame(width: 92, height: 92)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text(IOSLocalization.t(progressState.stageKey)))
                    .accessibilityValue(Text("\(percentage)%"))

                    VStack(alignment: .leading, spacing: 6) {
                        Text(IOSLocalization.t("ios_live_goals_found", totalGoalsCount))
                            .font(.system(size: 23, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(IOSDesign.textPrimary)
                            .contentTransition(reduceMotion ? .identity : .numericText())

                        HStack(spacing: 8) {
                            Text(IOSLocalization.t(progressState.stageKey))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(progressState.isPaused ? Color(uiColor: .systemOrange) : IOSDesign.themeOrangeWarm)

                            // 显眼实时帧率胶囊（Owner 明确要求实时 FPS 展示）
                            HStack(spacing: 4) {
                                Image(systemName: "speedometer")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(formattedFPS)
                                    .font(.system(size: 11.5, weight: .bold))
                                    .monospacedDigit()
                            }
                            .foregroundStyle(IOSDesign.themeOrangeSoftText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(IOSDesign.themeOrange.opacity(0.22), in: Capsule(style: .continuous))
                            .overlay(Capsule(style: .continuous).strokeBorder(IOSDesign.glassBorderHighlight, lineWidth: 0.75))
                        }

                        Text(
                            IOSLocalization.t(
                                "ios_v3_analysis_elapsed_eta_fps",
                                IOSAnalysisTelemetryFormatter.formatClock(displayedElapsedSeconds),
                                IOSAnalysisTelemetryFormatter.formatClock(progressState.estimatedRemainingSeconds),
                                formattedFPS
                            )
                        )
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(IOSDesign.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                    }

                    Spacer(minLength: 0)
                }

                if progressState.thermalLevel.isThrottling {
                    thermalWarningStrip
                }
            }
        }
    }

    private var thermalWarningStrip: some View {
        let level = progressState.thermalLevel
        let tint: Color = level == .critical ? Color(red: 1.0, green: 0.42, blue: 0.39) : IOSDesign.themeOrangeWarm
        let shouldPulse = !reduceMotion

        return HStack(spacing: 8) {
            Image(systemName: level == .critical ? "exclamationmark.triangle.fill" : "thermometer.sun.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .opacity(shouldPulse ? (isPulseActive ? 0.45 : 1.0) : 1.0)
                .accessibilityHidden(true)

            Text(IOSLocalization.t(level.localizedKey))
                .font(.caption.weight(.medium))
                .foregroundStyle(IOSDesign.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(tint.opacity(0.35), lineWidth: 0.8)
        )
    }

    // MARK: - Live Goal Feed (Strictly Latest 3 Only)

    private var liveRecentGoalsSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(IOSLocalization.t("ios_live_recent_header"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.86))
                Spacer()
                if totalGoalsCount > 0 {
                    Text("\(latestThreeGoals.count) / \(totalGoalsCount)")
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(IOSDesign.textSecondary)
                }
            }
            .padding(.horizontal, 2)

            if latestThreeGoals.isEmpty {
                IOSSmokedGlassCard(cornerRadius: 16, padding: 24) {
                    VStack(spacing: 10) {
                        IOSHoopBrandMark(size: 40)
                            .opacity(0.75)
                        Text(IOSLocalization.t("ios_live_scanning_placeholder"))
                            .font(.subheadline)
                            .foregroundStyle(IOSDesign.textSecondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 9) {
                    ForEach(Array(latestThreeGoals.enumerated()), id: \.element.id) { idx, goal in
                        LiveGoalGlassRow(goal: goal, isLatest: idx == 0)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .asymmetric(
                                        insertion: .move(edge: .top).combined(with: .opacity),
                                        removal: .opacity
                                    )
                            )
                    }
                }
                .animation(
                    IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion),
                    value: latestThreeGoals.map(\.id)
                )
            }
        }
    }

    // MARK: - Bottom Status & Controls

    private var bottomControlFooter: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: progressState.isKeepAwakeActive ? "sun.max" : "checkmark.shield")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(IOSDesign.textSecondary)
                Text(IOSLocalization.t("ios_live_checkpoint_active"))
                    .font(.caption)
                    .foregroundStyle(IOSDesign.textSecondary)
            }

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
                .buttonStyle(.iosAction(progressState.isPaused ? .primary : .secondary, expandsHorizontally: true))

                Button {
                    IOSHaptics.light()
                    showStopConfirmation = true
                } label: {
                    Label(
                        IOSLocalization.t("ios_analysis_stop"),
                        systemImage: "stop.fill"
                    )
                }
                .buttonStyle(.iosAction(.destructive, expandsHorizontally: true))
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 16)
        }
        .padding(.top, 14)
        .background(
            LinearGradient(
                stops: [
                    .init(color: IOSDesign.obsidianBg.opacity(0), location: 0.0),
                    .init(color: IOSDesign.obsidianBg.opacity(0.92), location: 0.34),
                    .init(color: IOSDesign.obsidianBg, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }

    private func updatePulseAnimation() {
        let shouldPulse = !reduceMotion && progressState.thermalLevel.isThrottling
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
}

private struct LiveGoalGlassRow: View {
    let goal: IOSAnalyzedClipPayload
    let isLatest: Bool
    @State private var thumbnail: UIImage?

    var body: some View {
        IOSSmokedGlassCard(cornerRadius: 15, padding: 10, highlighted: isLatest) {
            HStack(spacing: 12) {
                Color(red: 18.0 / 255.0, green: 14.0 / 255.0, blue: 12.0 / 255.0)
                    .overlay {
                        if let thumbnail {
                            Image(uiImage: thumbnail)
                                .resizable()
                                .scaledToFill()
                        } else {
                            IOSHoopBrandMark(size: 26)
                                .opacity(0.55)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Text("\(max(1, Int(goal.duration.rounded())))s")
                            .font(.system(size: 10, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(IOSDesign.obsidianBg.opacity(0.72), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .padding(4)
                    }
                    .frame(width: 88, height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(IOSLocalization.t("ios_review_clip_number", goal.clipNumber))
                        .font(.system(size: 14.5, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(IOSDesign.textPrimary)

                    Text(IOSAnalysisTelemetryFormatter.formatClock(goal.goalTimestamp))
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(IOSDesign.textSecondary)
                }

                Spacer(minLength: 4)

                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(isLatest ? IOSDesign.themeOrange : IOSDesign.themeOrangeWarm.opacity(0.75))
                    .accessibilityHidden(true)
            }
        }
        .task(id: goal.relativeVideoPath) {
            await loadThumbnail()
        }
    }

    private func loadThumbnail() async {
        if let cached = IOSThumbnailCache.image(forRelativePath: goal.relativeVideoPath) {
            thumbnail = cached
            return
        }
        let url = goal.videoURL
        let generated = await Task.detached(priority: .utility) { () -> UIImage? in
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 320, height: 180)
            let t = CMTime(seconds: 0.35, preferredTimescale: 600)
            if let res = try? await generator.image(at: t) { return UIImage(cgImage: res.image) }
            if let fb = try? await generator.image(at: .zero) { return UIImage(cgImage: fb.image) }
            return nil
        }.value
        if let generated { IOSThumbnailCache.setImage(generated, forRelativePath: goal.relativeVideoPath) }
        if !Task.isCancelled { thumbnail = generated }
    }
}
#endif
