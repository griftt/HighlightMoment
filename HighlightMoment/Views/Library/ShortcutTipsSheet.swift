//
//  ShortcutTipsSheet.swift
//  HighlightMoment
//
//  审核台「剪辑技巧」快捷键说明页。
//

import SwiftUI
#if os(macOS)
import AppKit

struct ShortcutTipsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: "keyboard")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.brandOrange)
                Text("library_tips_title".localized)
                    .font(.system(size: 16, weight: .bold))
                Spacer()
                Button(action: { dismiss() }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.06))
                        .clipShape(Circle())
                }
                .buttonStyle(.desktopHover)
                .keyboardShortcut(.cancelAction)
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12)
                ],
                spacing: 12
            ) {
                shortcutCard(icon: "play.circle", title: "library_tips_playback".localized) {
                    shortcutRow(label: "library_tips_play".localized, keys: ["Space"])
                    shortcutRow(label: "library_tips_navigate".localized, keys: ["↑", "↓"])
                    shortcutRow(label: "library_tips_seek".localized, keys: ["←", "→"])
                    shortcutRow(label: "library_back_to_library".localized, keys: ["⌘["])
                }

                shortcutCard(icon: "checkmark.circle", title: "library_tips_verdict".localized) {
                    shortcutRow(label: "library_tips_exclude".localized, keys: ["X"])
                    shortcutRow(label: "library_tips_confirm".localized, keys: ["↩"])
                    shortcutRow(label: "results_select_all".localized, keys: ["⌘A"])
                    shortcutRow(label: "library_tips_delete_selected".localized, keys: ["⌘⌫"])
                }

                shortcutCard(icon: "person.2", title: "library_tips_players".localized) {
                    shortcutRow(label: "library_tips_assign".localized, keys: ["1–9"])
                    shortcutRow(label: "library_tips_clear".localized, keys: ["0"])
                    shortcutRow(label: "library_tips_merge_short".localized, keys: ["M", "1–9"], sequential: true)
                    shortcutRow(label: "library_tips_add".localized, keys: ["N"])
                }

                shortcutCard(icon: "wand.and.stars", title: "library_tips_edit".localized) {
                    shortcutRow(label: "results_regroup_shooters".localized, keys: ["⌘R"])
                    shortcutRow(label: "library_tips_merge_export".localized, keys: ["⌘E"])
                    shortcutRow(label: "library_tips_undo".localized, keys: ["⌘Z"])
                    shortcutRow(label: "library_tips_title".localized, keys: ["?"])
                }
            }
        }
        .padding(20)
        .frame(width: 580)
        .background(Color.darkBg)
    }

    @ViewBuilder
    private func shortcutCard(icon: String, title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.brandOrange)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }

            VStack(spacing: 7) {
                rows()
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func shortcutRow(label: String, keys: [String], sequential: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.78))
                .lineLimit(1)
            Spacer(minLength: 4)
            HStack(spacing: 3) {
                ForEach(Array(keys.enumerated()), id: \.offset) { idx, key in
                    if sequential && idx > 0 {
                        Text("→")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    KeyCap(text: key)
                }
            }
        }
    }
}

/// 按钮旁微型快捷键键帽徽章（macOS 桌面端统一风格）
struct InlineKeyCap: View {
    enum Tone {
        case subtle
        case accent
        case onBright
        case onGradient
    }

    let text: String
    var tone: Tone = .subtle

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, 4.5)
            .frame(height: 15)
            .background(backgroundColor)
            .clipShape(RoundedRectangle(cornerRadius: 3.5))
            .overlay(
                RoundedRectangle(cornerRadius: 3.5)
                    .stroke(borderColor, lineWidth: 0.75)
            )
    }

    private var foregroundColor: Color {
        switch tone {
        case .subtle: return .white.opacity(0.62)
        case .accent: return Color.brandOrange.opacity(0.95)
        case .onBright: return .black.opacity(0.75)
        case .onGradient: return .white.opacity(0.92)
        }
    }

    private var backgroundColor: Color {
        switch tone {
        case .subtle: return Color.white.opacity(0.08)
        case .accent: return Color.brandOrange.opacity(0.16)
        case .onBright: return Color.black.opacity(0.14)
        case .onGradient: return Color.black.opacity(0.20)
        }
    }

    private var borderColor: Color {
        switch tone {
        case .subtle: return Color.white.opacity(0.14)
        case .accent: return Color.brandOrange.opacity(0.32)
        case .onBright: return Color.black.opacity(0.18)
        case .onGradient: return Color.white.opacity(0.22)
        }
    }
}

private struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, 6)
            .frame(minWidth: 20)
            .frame(height: 20)
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 4.5))
            .overlay(
                RoundedRectangle(cornerRadius: 4.5)
                    .stroke(Color.white.opacity(0.14), lineWidth: 0.75)
            )
    }
}
#endif

/// 全局桌面端按钮悬停/按压反馈样式：hover 时柔和提亮 + 切换手型光标，按下时轻微缩放反馈。
struct DesktopHoverButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverBody(configuration: configuration)
    }

    private struct HoverBody: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .brightness(isHovered ? 0.08 : 0)
                .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
                .opacity(configuration.isPressed ? 0.88 : 1.0)
                .animation(.easeOut(duration: 0.12), value: isHovered)
                .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
                .onHover { hovering in
                    guard hovering != isHovered else { return }
                    isHovered = hovering
                    #if os(macOS)
                    if hovering {
                        NSCursor.pointingHand.push()
                    } else {
                        NSCursor.pop()
                    }
                    #endif
                }
                .onDisappear {
                    #if os(macOS)
                    if isHovered {
                        isHovered = false
                        NSCursor.pop()
                    }
                    #endif
                }
        }
    }
}

extension ButtonStyle where Self == DesktopHoverButtonStyle {
    static var desktopHover: DesktopHoverButtonStyle { DesktopHoverButtonStyle() }
}
