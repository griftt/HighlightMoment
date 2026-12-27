//
//  ImportStepVideoView.swift
//  HighlightMoment
//
//  导入向导 · 第一步：确认视频列表 + 每个视频各自的预览与时间范围
//

import SwiftUI
import AVFoundation

struct ImportStepVideoView: View {
    @EnvironmentObject var localization: LocalizationManager
    @ObservedObject var session: ImportSession

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if session.videoURLs.isEmpty {
                emptyState
            } else {
                Text(localization.t("import_video_range_hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)

                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(Array(session.videoURLs.enumerated()), id: \.element) { index, url in
                            videoCard(index: index, url: url)
                        }
                    }
                    .padding(.bottom, 4)
                }
            }
        }
        .padding(26)
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 10) {
            Text(localization.t("import_video_list_title", session.videoURLs.count))
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.white)

            if session.isChapteredSeries {
                Text(localization.t("import_chapter_detected"))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.neonGreen)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.neonGreen.opacity(0.16))
                    .clipShape(Capsule())
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "film.stack")
                .font(.system(size: 34))
                .foregroundColor(.secondary)
            Text(localization.t("import_video_empty"))
                .font(.system(size: 13))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 单个视频卡片

    private func videoCard(index: Int, url: URL) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            videoInfoRow(index: index, url: url)
            videoRangeRow(url: url)
        }
        .padding(12)
        .background(Color.white.opacity(0.04))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func videoInfoRow(index: Int, url: URL) -> some View {
        HStack(spacing: 12) {
            thumbnail(url)

            VStack(alignment: .leading, spacing: 3) {
                Text("\(index + 1). \(url.lastPathComponent)")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(formatTotal(session.durationsByURL[url] ?? 0))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            Spacer()

            Button {
                session.videoURLs.removeAll { $0 == url }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundColor(.white.opacity(0.35))
            }
            .buttonStyle(PressablePlainButtonStyle())
        }
    }

    private func videoRangeRow(url: URL) -> some View {
        let duration = max(1, session.durationsByURL[url] ?? 0)
        let range = session.range(for: url)

        return HStack(spacing: 8) {
            Text(formatDuration(range.start))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(.neonGreen)
                .frame(width: 48, alignment: .leading)

            DualThumbTimeRangeSlider(
                startValue: startBinding(url),
                endValue: endBinding(url),
                totalDuration: duration,
                minSpan: min(30, duration),
                onScrub: { _, _ in }
            )
            .frame(height: 30)

            Text(formatDuration(range.end))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(.brandOrange)
                .frame(width: 48, alignment: .trailing)
        }
    }

    private func thumbnail(_ url: URL) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.black.opacity(0.5))

            if let image = session.thumbnailsByURL[url] {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .rotationEffect(.degrees(session.rotate180 ? 180 : 0))
            } else {
                ProgressView().scaleEffect(0.6)
            }
        }
        .frame(width: 128, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.1), lineWidth: 1)
        )
    }

    // MARK: - 区间绑定

    private func startBinding(_ url: URL) -> Binding<Double> {
        Binding(
            get: { session.range(for: url).start },
            set: { newValue in
                let current = session.range(for: url)
                session.updateRange(
                    start: newValue,
                    end: max(newValue + 1, current.end),
                    for: url
                )
            }
        )
    }

    private func endBinding(_ url: URL) -> Binding<Double> {
        Binding(
            get: { session.range(for: url).end },
            set: { newValue in
                let current = session.range(for: url)
                session.updateRange(
                    start: min(current.start, newValue - 1),
                    end: newValue,
                    for: url
                )
            }
        )
    }

    // MARK: - Helpers

    /// 总时长未知时显示占位符
    private func formatTotal(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "--:--" }
        return formatDuration(seconds)
    }

    private func formatDuration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "--:--" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }
}
