//
//  SidebarUpdateBadge.swift
//  HighlightMoment
//
//  侧边栏左下角的版本号 / 更新入口。
//  无更新：logo + 版本号；有更新：logo 变为下载图标，点击下载并显示进度，
//  下载完成后变为绿色对勾，再点即可打开安装包。
//

import SwiftUI
import AppKit

struct SidebarUpdateBadge: View {
    @EnvironmentObject private var localization: LocalizationManager
    @ObservedObject private var checker = UpdateChecker.shared
    @State private var isHovering = false

    var body: some View {
        #if APP_STORE
        HStack(spacing: 6) {
            appLogo
                .frame(width: 13, height: 13)
            Text("v\(DistributionChannel.appVersion)")
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundColor(.white.opacity(0.65))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color.white.opacity(0.05)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        #else
        Button(action: handleTap) {
            HStack(spacing: 6) {
                leadingIcon
                    .frame(width: 13, height: 13)

                Text("v\(checker.currentVersion)")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(primaryTextColor)

                if let detail = detailText {
                    Text(detail)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(detailColor)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule().fill(backgroundColor))
            .overlay(Capsule().strokeBorder(borderColor, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(PressablePlainButtonStyle(pressedScale: 0.94))
        .disabled(isBusy)
        .animation(.easeInOut(duration: 0.2), value: checker.state)
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .onHover { isHovering = $0 }
        .help(helpText)
        .accessibilityLabel(helpText)
        .task { checker.checkIfNeeded() }
        #endif
    }

    // MARK: - 子视图

    @ViewBuilder
    private var leadingIcon: some View {
        switch checker.state {
        case .checking:
            UpdateSpinner(tint: .white.opacity(0.6))

        case .downloading(_, let progress):
            if let progress {
                UpdateProgressRing(progress: progress)
            } else {
                UpdateSpinner(tint: .brandOrange)
            }

        case .available:
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.brandOrange)
                .shadow(color: .brandOrange.opacity(0.7), radius: 5)
                .symbolEffect(.pulse)

        case .downloaded:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.neonGreen)
                .symbolEffect(.bounce, value: isDone)

        case .idle, .upToDate, .failed:
            appLogo
        }
    }

    /// 真实应用图标（带圆角），不用系统篮球符号
    private var appLogo: some View {
        Image(nsImage: NSApplication.shared.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .opacity(isHovering ? 1 : 0.85)
    }

    // MARK: - 文案

    private var detailText: String? {
        switch checker.state {
        case .available(let manifest):
            return "→ \(shortVersion(manifest.version))"
        case .downloading(_, let progress):
            guard let progress else { return "…" }
            return "\(Int((progress * 100).rounded()))%"
        case .downloaded:
            return localization.t("update_pill_downloaded")
        default:
            return nil
        }
    }

    private func shortVersion(_ raw: String) -> String {
        let trimmed = raw.hasPrefix("v") || raw.hasPrefix("V") ? String(raw.dropFirst()) : raw
        return "v\(trimmed)"
    }

    private var helpText: String {
        switch checker.state {
        case .available(let manifest):
            return localization.t("update_tip_available", shortVersion(manifest.version))
        case .downloading(_, let progress):
            guard let progress else { return localization.t("update_tip_downloading") }
            return localization.t("update_tip_downloading_pct", Int((progress * 100).rounded()))
        case .downloaded:
            return localization.t("update_tip_downloaded")
        case .checking:
            return localization.t("update_tip_checking")
        case .failed:
            return localization.t("update_tip_failed")
        case .idle, .upToDate:
            return localization.t("update_tip_up_to_date", checker.currentVersion)
        }
    }

    private var primaryTextColor: Color {
        switch checker.state {
        case .available, .downloading:
            return .white.opacity(0.9)
        case .downloaded:
            return .neonGreen
        default:
            return .white.opacity(isHovering ? 0.6 : 0.4)
        }
    }

    private var detailColor: Color {
        switch checker.state {
        case .available:
            return .brandOrange
        case .downloading:
            return .white.opacity(0.85)
        case .downloaded:
            return .neonGreen
        default:
            return .white.opacity(0.4)
        }
    }

    private var backgroundColor: Color {
        switch checker.state {
        case .available:
            return Color.brandOrange.opacity(isHovering ? 0.24 : 0.16)
        case .downloading:
            return Color.brandOrange.opacity(0.12)
        case .downloaded:
            return Color.neonGreen.opacity(0.12)
        default:
            return Color.white.opacity(isHovering ? 0.09 : 0.04)
        }
    }

    private var borderColor: Color {
        switch checker.state {
        case .available:
            return Color.brandOrange.opacity(0.5)
        case .downloading:
            return Color.brandOrange.opacity(0.3)
        case .downloaded:
            return Color.neonGreen.opacity(0.4)
        default:
            return Color.white.opacity(0.06)
        }
    }

    private var isBusy: Bool {
        switch checker.state {
        case .checking, .downloading:
            return true
        default:
            return false
        }
    }

    private var isDone: Bool {
        if case .downloaded = checker.state { return true }
        return false
    }

    // MARK: - 交互

    private func handleTap() {
        switch checker.state {
        case .available:
            checker.downloadUpdate()
        case .downloaded:
            checker.openDownloadedFile()
        case .checking, .downloading:
            break
        case .idle, .upToDate, .failed:
            checker.checkForUpdates()
        }
    }
}

// MARK: - 下载指示

private struct UpdateProgressRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.18), lineWidth: 1.8)
            Circle()
                .trim(from: 0, to: max(0.02, min(progress, 1)))
                .stroke(Color.brandOrange, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.2), value: progress)
        }
    }
}

private struct UpdateSpinner: View {
    let tint: Color
    @State private var isSpinning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.3)
            .stroke(tint, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
            .rotationEffect(.degrees(isSpinning ? 360 : 0))
            .animation(.linear(duration: 0.85).repeatForever(autoreverses: false), value: isSpinning)
            .onAppear { isSpinning = true }
    }
}
