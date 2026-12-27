//
//  ReviewTrayRail.swift
//  HighlightMoment
//
//  右侧复核托盘：固定落点卡槽 + 已落地进球卡片列表；窄窗口回退为底部横向条。
//

import SwiftUI

// MARK: - 右侧竖排托盘

struct ReviewTrayRail: View {
    let items: [CapturedGoalItem]
    let onOpenReview: (CapturedGoalItem) -> Void
    let onViewAll: () -> Void
    let onPadRectChange: (CGRect) -> Void

    @EnvironmentObject private var localization: LocalizationManager
    @State private var haloID: UUID?

    private let cardWidth: CGFloat = 200
    private let cardHeight: CGFloat = 112
    private let maxVisibleGoals = 5

    var body: some View {
        let visibleItems = Array(items.prefix(maxVisibleGoals))
        return VStack(alignment: .leading, spacing: 10) {
            header

            landingPad

            if visibleItems.count > 1 {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 10) {
                        ForEach(Array(visibleItems.dropFirst())) { item in
                            CapturedGoalCard(
                                item: item,
                                width: cardWidth,
                                height: cardHeight,
                                halo: haloID == item.id,
                                onTap: onOpenReview
                            )
                            .transition(
                                .asymmetric(
                                    insertion: .scale(scale: 0.96, anchor: .top).combined(with: .opacity),
                                    removal: .opacity
                                )
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if items.count > maxVisibleGoals {
                TrayViewAllButton(action: onViewAll)
            }

            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: 220, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(0.32))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.brandOrange.opacity(0.3), Color.white.opacity(0.06)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
        .animation(.spring(response: 0.50, dampingFraction: 0.82), value: items.map(\.id))
        .onChange(of: items.first?.id) { _, newID in
            guard let newID else {
                haloID = nil
                return
            }
            haloID = newID
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.72) {
                if haloID == newID {
                    haloID = nil
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.brandOrange.opacity(0.16))
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.brandOrange)
            }
            .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 1) {
                Text(localization.t("tray_review_title"))
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(.white)
                Text(localization.t("tray_review_subtitle"))
                    .font(.system(size: 9.5))
                    .foregroundColor(.white.opacity(0.45))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Text("\(items.count)")
                .font(.system(size: 15, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundColor(.brandOrange)
                .contentTransition(.numericText())
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.brandOrange.opacity(0.14))
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(Color.brandOrange.opacity(0.3), lineWidth: 1))
        }
        .animation(.easeOut(duration: 0.45), value: items.count)
    }

    private var landingPad: some View {
        ZStack {
            if let first = items.first {
                CapturedGoalCard(
                    item: first,
                    width: cardWidth,
                    height: cardHeight,
                    halo: haloID == first.id,
                    onTap: onOpenReview
                )
            } else {
                emptyPad(width: cardWidth, height: cardHeight, compact: false)
            }
        }
        .frame(width: cardWidth, height: cardHeight)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named("hudSpace"))
        } action: { rect in
            if rect.width > 1, rect.height > 1 {
                onPadRectChange(rect)
            }
        }
    }
}

// MARK: - 窄窗口横向托盘

struct ReviewTrayStrip: View {
    let items: [CapturedGoalItem]
    let onOpenReview: (CapturedGoalItem) -> Void
    let onViewAll: () -> Void
    let onPadRectChange: (CGRect) -> Void

    @EnvironmentObject private var localization: LocalizationManager
    @State private var haloID: UUID?

    private let cardWidth: CGFloat = 156
    private let cardHeight: CGFloat = 88
    private let maxVisibleGoals = 5

    var body: some View {
        let visibleItems = Array(items.prefix(maxVisibleGoals))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.brandOrange)
                Text(localization.t("tray_review_title"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)
                Text("\(items.count)")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.brandOrange)
                    .contentTransition(.numericText())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.brandOrange.opacity(0.14))
                    .clipShape(Capsule())
                Spacer(minLength: 4)
                Text(localization.t("tray_review_subtitle"))
                    .font(.system(size: 9.5))
                    .foregroundColor(.white.opacity(0.45))
                    .lineLimit(1)
            }
            .animation(.easeOut(duration: 0.45), value: items.count)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    landingPad
                    ForEach(Array(visibleItems.dropFirst())) { item in
                        CapturedGoalCard(
                            item: item,
                            width: cardWidth,
                            height: cardHeight,
                            halo: haloID == item.id,
                            onTap: onOpenReview
                        )
                    }
                }
                .padding(.vertical, 2)
            }

            if items.count > maxVisibleGoals {
                HStack {
                    Spacer(minLength: 0)
                    TrayViewAllButton(action: onViewAll)
                        .frame(width: 156)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.black.opacity(0.32))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.brandOrange.opacity(0.22), lineWidth: 1)
        )
        .onChange(of: items.first?.id) { _, newID in
            guard let newID else {
                haloID = nil
                return
            }
            haloID = newID
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.72) {
                if haloID == newID {
                    haloID = nil
                }
            }
        }
    }

    private var landingPad: some View {
        ZStack {
            if let first = items.first {
                CapturedGoalCard(
                    item: first,
                    width: cardWidth,
                    height: cardHeight,
                    halo: haloID == first.id,
                    onTap: onOpenReview
                )
            } else {
                emptyPad(width: cardWidth, height: cardHeight, compact: true)
            }
        }
        .frame(width: cardWidth, height: cardHeight)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named("hudSpace"))
        } action: { rect in
            if rect.width > 1, rect.height > 1 {
                onPadRectChange(rect)
            }
        }
    }
}

// MARK: - 查看全部入口

private struct TrayViewAllButton: View {
    let action: () -> Void

    @EnvironmentObject private var localization: LocalizationManager

    var body: some View {
        Button(action: action) {
            Text(localization.t("tray_view_all"))
                .font(.system(size: 10.5, weight: .semibold))
                .lineLimit(1)
                .foregroundColor(.brandOrange.opacity(0.95))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(Color.brandOrange.opacity(0.10))
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(Color.brandOrange.opacity(0.28), lineWidth: 0.9))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 空卡槽

private func emptyPad(width: CGFloat, height: CGFloat, compact: Bool) -> some View {
    ZStack {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.white.opacity(0.035))
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))

        VStack(spacing: compact ? 3 : 6) {
            Image(systemName: "basketball")
                .font(.system(size: compact ? 16 : 20, weight: .semibold))
                .foregroundColor(.white.opacity(0.26))
            TrayEmptyHint(compact: compact)
        }
        .padding(.horizontal, 10)
    }
    .frame(width: width, height: height)
}

private struct TrayEmptyHint: View {
    let compact: Bool
    @EnvironmentObject private var localization: LocalizationManager

    var body: some View {
        Text(localization.t("tray_empty_hint"))
            .font(.system(size: compact ? 9 : 10.5, weight: .medium))
            .foregroundColor(.white.opacity(0.42))
            .multilineTextAlignment(.center)
            .lineLimit(compact ? 1 : 2)
            .minimumScaleFactor(0.8)
    }
}

// MARK: - 进球卡片

struct CapturedGoalCard: View {
    let item: CapturedGoalItem
    let width: CGFloat
    let height: CGFloat
    let halo: Bool
    let onTap: (CapturedGoalItem) -> Void

    @EnvironmentObject private var localization: LocalizationManager
    @State private var hovering = false

    private var isCompact: Bool { height < 100 }
    private var isReady: Bool { item.state.isReady }

    var body: some View {
        ZStack(alignment: .topLeading) {
            imageLayer
                .frame(width: width, height: height)
                .clipped()

            LinearGradient(
                colors: [
                    Color.black.opacity(0.02),
                    Color.black.opacity(0.12),
                    Color.black.opacity(0.78)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(width: width, height: height)
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 4) {
                    indexBadge
                    Spacer(minLength: 2)
                    verdictChip
                }
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: 4) {
                    Text(timeText)
                        .font(.system(size: isCompact ? 9 : 10, weight: .bold, design: .monospaced))
                        .foregroundColor(.white.opacity(0.95))
                        .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
                    Spacer(minLength: 2)
                    stateView
                }
            }
            .padding(isCompact ? 6 : 8)
            .frame(width: width, height: height, alignment: .topLeading)
            .allowsHitTesting(false)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    halo ? Color.brandOrange.opacity(0.95) : Color.white.opacity(isReady ? 0.16 : 0.1),
                    lineWidth: halo ? 1.8 : 1
                )
        )
        .overlay {
            if halo {
                LandingHalo()
            }
        }
        .shadow(
            color: halo ? Color.brandOrange.opacity(0.5) : Color.black.opacity(0.38),
            radius: halo ? 12 : 8,
            x: 0,
            y: halo ? 4 : 3
        )
        .scaleEffect(isReady && hovering ? 1.025 : 1.0)
        .animation(.easeOut(duration: 0.16), value: hovering)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { hovering = $0 }
        .onTapGesture {
            if isReady {
                onTap(item)
            }
        }
        .help(isReady ? localization.t("tray_open_review") : "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
        .accessibilityAddTraits(isReady ? .isButton : [])
    }

    @ViewBuilder
    private var imageLayer: some View {
        if let image = item.frame {
            Image(platformImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .clipped()
        } else {
            ZStack {
                LinearGradient(
                    colors: [Color.brandOrange.opacity(0.34), Color.black.opacity(0.85)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "basketball.fill")
                    .font(.system(size: isCompact ? 26 : 34, weight: .regular))
                    .foregroundColor(.white.opacity(0.5))
            }
            .frame(width: width, height: height)
        }
    }

    private var indexBadge: some View {
        Text(indexText)
            .font(.system(size: isCompact ? 9 : 10, weight: .heavy, design: .rounded))
            .monospacedDigit()
            .foregroundColor(.white)
            .padding(.horizontal, isCompact ? 5 : 6)
            .padding(.vertical, isCompact ? 2 : 2.5)
            .background(Color.black.opacity(0.68))
            .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.2), lineWidth: 0.8)
            )
    }

    private var verdictChip: some View {
        let info = verdictInfo
        return HStack(spacing: 2.5) {
            Image(systemName: item.verdict == .made ? "checkmark" : "questionmark")
                .font(.system(size: isCompact ? 7 : 8, weight: .heavy))
            Text(info.text)
                .font(.system(size: isCompact ? 8 : 9, weight: .heavy, design: .rounded))
                .lineLimit(1)
        }
        .foregroundColor(.black.opacity(0.92))
        .padding(.horizontal, isCompact ? 4.5 : 5.5)
        .padding(.vertical, isCompact ? 2 : 2.5)
        .background(info.color.opacity(0.94))
        .clipShape(Capsule())
    }

    @ViewBuilder
    private var stateView: some View {
        switch item.state {
        case .capturing, .exporting:
            HStack(spacing: 3.5) {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.72)
                    .frame(width: isCompact ? 9 : 10, height: isCompact ? 9 : 10)
                Text(localization.t("tray_item_exporting"))
                    .font(.system(size: isCompact ? 8.5 : 9.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.95))
                    .lineLimit(1)
            }
            .shadow(color: .black.opacity(0.6), radius: 2, y: 1)

        case .ready(_, let duration):
            HStack(spacing: 3.5) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: isCompact ? 9 : 10, weight: .bold))
                    .foregroundColor(.neonGreen)
                Text(localization.t("tray_item_ready"))
                    .font(.system(size: isCompact ? 8.5 : 9.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.95))
                    .lineLimit(1)
                if duration > 0 {
                    Text(String(format: "%.1fs", duration))
                        .font(.system(size: isCompact ? 8 : 9, weight: .bold, design: .monospaced))
                        .foregroundColor(.white.opacity(0.72))
                        .lineLimit(1)
                }
            }
            .shadow(color: .black.opacity(0.6), radius: 2, y: 1)

        case .failed:
            HStack(spacing: 3.5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: isCompact ? 8.5 : 9.5, weight: .bold))
                    .foregroundColor(.brandRed)
                Text(localization.t("tray_item_failed"))
                    .font(.system(size: isCompact ? 8.5 : 9.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.92))
                    .lineLimit(1)
            }
            .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
        }
    }

    private var indexText: String {
        if let index = item.index {
            return String(format: "#%02d", index)
        }
        return "GOAL"
    }

    private var timeText: String {
        let clamped = max(0, item.timestamp)
        let minutes = Int(clamped) / 60
        let seconds = Int(clamped) % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private var verdictInfo: (text: String, color: Color) {
        switch item.verdict {
        case .made:
            return (localization.t("tray_verdict_made"), .neonGreen)
        case .ambiguous:
            return (localization.t("tray_verdict_ambiguous"), Color(red: 0.98, green: 0.78, blue: 0.22))
        case .missed:
            return (localization.isChinese ? "未进" : "Missed", .brandRed)
        }
    }

    private var accessibilityText: String {
        localization.t("tray_item_accessibility", item.index ?? 0, verdictInfo.text)
    }
}

// MARK: - 落地橙色扩散环

private struct LandingHalo: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false

    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(Color.brandOrange, lineWidth: 2.6)
            .shadow(color: Color.brandOrange.opacity(0.7), radius: 10)
            .scaleEffect(reduceMotion ? 1.0 : (expanded ? 1.18 : 0.96))
            .opacity(reduceMotion ? 0.55 : (expanded ? 0 : 0.95))
            .allowsHitTesting(false)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 0.65)) {
                    expanded = true
                }
            }
    }
}
