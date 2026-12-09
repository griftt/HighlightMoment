//
//  ShortcutTipsSheet.swift
//  HighlightMoment
//
//  审核台「剪辑技巧」快捷键说明页。
//

#if os(macOS)
import SwiftUI

struct ShortcutTipsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("library_tips_title".localized)
                    .font(.system(size: 17, weight: .bold))
                Spacer()
                Button(action: { dismiss() }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.06))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }

            Text("library_tips_intro".localized)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            shortcutSection(title: "library_tips_playback".localized) {
                shortcutRow(keys: ["空格"], label: "library_tips_play".localized)
                shortcutRow(keys: ["↑", "↓"], label: "library_tips_navigate".localized)
                shortcutRow(keys: ["←", "→"], label: "library_tips_seek".localized)
            }

            shortcutSection(title: "library_tips_verdict".localized) {
                shortcutRow(keys: ["X"], label: "library_tips_exclude".localized)
                shortcutRow(keys: ["↩"], label: "library_tips_confirm".localized)
            }

            shortcutSection(title: "library_tips_players".localized) {
                shortcutRow(keys: ["1–9"], label: "library_tips_assign".localized)
                shortcutRow(keys: ["0"], label: "library_tips_clear".localized)
                shortcutRow(keys: ["M", "1–9"], label: "library_tips_merge".localized)
                shortcutRow(keys: ["N"], label: "library_tips_add".localized)
            }

            shortcutSection(title: "library_tips_edit".localized) {
                shortcutRow(keys: ["⌘Z"], label: "library_tips_undo".localized)
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(Color.darkBg)
    }

    @ViewBuilder
    private func shortcutSection(title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.orange)
            rows()
        }
    }

    private func shortcutRow(keys: [String], label: String) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                    KeyCap(text: key)
                }
            }
            .frame(width: 96, alignment: .leading)
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.82))
            Spacer(minLength: 0)
        }
    }
}

private struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
    }
}
#endif
