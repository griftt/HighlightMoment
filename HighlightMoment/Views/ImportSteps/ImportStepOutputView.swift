//
//  ImportStepOutputView.swift
//  HighlightMoment
//
//  导入向导 · 最后一步：确认摘要 + 开始
//

import SwiftUI

struct ImportStepOutputView: View {
    @EnvironmentObject var localization: LocalizationManager
    @ObservedObject var session: ImportSession
    @ObservedObject private var settings = SettingsService.shared

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                hero

                LazyVGrid(columns: columns, spacing: 12) {
                    statCard(
                        icon: "film",
                        color: .brandOrange,
                        label: localization.t("import_summary_videos"),
                        value: "\(session.videoURLs.count)"
                    )
                    statCard(
                        icon: "timeline.selection",
                        color: .neonGreen,
                        label: localization.t("import_summary_range"),
                        value: rangeSummary
                    )
                    statCard(
                        icon: "rotate.right",
                        color: .neonBlue,
                        label: localization.t("import_summary_rotation"),
                        value: session.rotate180
                            ? localization.t("import_summary_rotation_on")
                            : localization.t("import_summary_rotation_off")
                    )
                    statCard(
                        icon: "scope",
                        color: rimColor,
                        label: localization.t("import_summary_rim"),
                        value: rimSummary
                    )
                }

                if session.isBatch {
                    statCard(
                        icon: "square.stack.3d.up",
                        color: .brandOrange,
                        label: localization.t("import_summary_mode"),
                        value: session.mergeAsSameGame
                            ? localization.t("import_summary_mode_merged")
                            : localization.t("import_summary_mode_separate")
                    )
                    mergeToggle
                }

                goalEngineQuickSwitch

                if let warning = rimWarning {
                    warningCard(warning)
                }
            }
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 26)
            .padding(.vertical, 26)
        }
    }

    // MARK: - 顶部

    private var hero: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.brandOrange.opacity(0.24), Color.neonBlue.opacity(0.12)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 72, height: 72)
                    .overlay(Circle().stroke(Color.brandOrange.opacity(0.28), lineWidth: 1))

                Image(systemName: "sparkles")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundColor(.brandOrange)
            }

            Text(localization.t("import_ready_title"))
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundColor(.white)

            Text(readySubtitle)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 2)
    }

    // MARK: - 统计卡片

    private func statCard(icon: String, color: Color, label: String, value: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9)
                    .fill(color.opacity(0.14))
                    .frame(width: 34, height: 34)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(color)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                Text(value)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white.opacity(0.92))
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        )
    }

    // MARK: - 同场归并

    private var goalEngineQuickSwitch: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: settings.isAIDecisionMode ? "wand.and.stars" : "cpu")
                        .foregroundColor(.brandOrange)
                    Text("进球检测引擎")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(0.9))
                }
                Spacer()
                Picker("", selection: $settings.goalDetectionMode) {
                    Text("本地算法").tag("local")
                    Text("AI 决策").tag("ai_decision")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)
            }

            if settings.isAIDecisionMode {
                let hasKey = settings.makeGoalDecisionStrategy() != nil
                Text(
                    hasKey
                        ? "当前策略：\(settings.goalDecisionSummaryLabel)（阈值 \(String(format: "%.2f", settings.goalDecisionConfirmThreshold))，仅上传无声慢放局部素材）"
                        : "⚠️ 尚未配置 AI 决策 API Key，请先前往「设置 → 进球检测引擎」填写。"
                )
                .font(.caption)
                .foregroundColor(hasKey ? .secondary : .brandOrange)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.04))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        )
    }

    private var mergeToggle: some View {
        Toggle(isOn: $session.mergeAsSameGame) {
            HStack(spacing: 8) {
                Image(systemName: "link.circle.fill")
                    .foregroundColor(.brandOrange)
                Text(localization.t("import_same_game_toggle"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
            }
        }
        .toggleStyle(SwitchToggleStyle(tint: .brandOrange))
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.brandOrange.opacity(session.mergeAsSameGame ? 0.08 : 0.02))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(session.mergeAsSameGame ? Color.brandOrange.opacity(0.3) : Color.white.opacity(0.06), lineWidth: 1)
        )
    }

    // MARK: - 提示

    private func warningCard(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundColor(.yellow)
            Text(text)
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.yellow.opacity(0.1))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.yellow.opacity(0.28), lineWidth: 1)
        )
    }

    // MARK: - 内容

    private var readySubtitle: String {
        session.isBatch && session.mergeAsSameGame
            ? localization.t("import_ready_subtitle_merged", session.videoURLs.count)
            : localization.t("import_ready_subtitle", session.videoURLs.count)
    }

    private var rangeSummary: String {
        let limited = session.videoURLs.filter { url in
            let duration = session.durationsByURL[url] ?? 0
            return !session.range(for: url).isFullRange(of: duration)
        }
        if limited.isEmpty {
            return localization.t("import_summary_range_full")
        }
        if limited.count == 1, let url = limited.first {
            let range = session.range(for: url)
            return "\(formatTime(range.start)) – \(formatTime(range.end))"
        }
        return localization.t("import_summary_range_custom", limited.count)
    }

    private var rimSummary: String {
        if !session.manualRimEnabled || session.rimMarks.count == 0 {
            return localization.t("import_summary_rim_auto")
        }
        let tier: String
        switch session.rimMarks.tier {
        case .none: tier = localization.t("import_rim_tier_none")
        case .usable: tier = localization.t("import_rim_tier_usable")
        case .standard: tier = localization.t("import_rim_tier_standard")
        case .excellent: tier = localization.t("import_rim_tier_excellent")
        case .perfect: tier = localization.t("import_rim_tier_perfect")
        }
        return localization.t("import_summary_rim_manual", session.rimMarks.count, tier)
    }

    private var rimColor: Color {
        guard session.manualRimEnabled, session.rimMarks.count > 0 else { return .secondary }
        switch session.rimMarks.tier {
        case .none: return .secondary
        case .usable: return .brandOrange
        case .standard: return .yellow
        case .excellent: return .neonGreen
        case .perfect: return .neonBlue
        }
    }

    private var rimWarning: String? {
        guard session.manualRimEnabled, session.rimMarks.count == 0 else { return nil }
        return localization.t("import_rim_none_warning")
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }
}
