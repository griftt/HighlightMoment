#if os(iOS)
//
//  IOSAddPlayerSheet.swift
//  HighlightMoment
//
//  iOS V1 新增手动球员弹窗（复用 ManualPlayerDraft.validate 校验、可选头像与分配当前片段）
//

import SwiftUI
import PhotosUI
import UIKit

struct IOSAddPlayerSheet: View {
    let sessionName: String
    let currentClipId: UUID?
    let onPlayerCreated: ((IOSPlayerGroup) -> Void)?

    @ObservedObject private var store = IOSLibraryStore.shared
    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var localization = LocalizationManager.shared

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var name: String = ""
    @State private var assignToCurrent: Bool
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var avatarData: Data?
    @State private var avatarPreview: UIImage?
    @State private var validationError: ManualPlayerValidationError?
    @State private var duplicateWarning: Bool = false
    @State private var confirmedDuplicate: Bool = false

    @FocusState private var isNameFocused: Bool

    init(
        sessionName: String,
        currentClipId: UUID?,
        onPlayerCreated: ((IOSPlayerGroup) -> Void)? = nil
    ) {
        self.sessionName = sessionName
        self.currentClipId = currentClipId
        self.onPlayerCreated = onPlayerCreated
        self._assignToCurrent = State(initialValue: currentClipId != nil)
    }

    private var existingPlayerNames: [String] {
        store.players(inSession: sessionName).map(\.displayName)
    }

    var body: some View {
        let _ = localization.currentLanguage
        let isDark = colorScheme == .dark
        let palette = theme.palette

        NavigationStack {
            ZStack {
                IOSGlassBackground()

                ScrollView {
                    VStack(spacing: 16) {
                        IOSGlassCard(cornerRadius: 20, padding: 16, isHighlighted: true) {
                            VStack(alignment: .leading, spacing: 14) {
                                Text(IOSLocalization.t("ios_player_name_label"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(isDark ? .white : .primary)

                                TextField(
                                    IOSLocalization.t("ios_player_name_placeholder"),
                                    text: $name
                                )
                                .textInputAutocapitalization(.words)
                                .submitLabel(.done)
                                .focused($isNameFocused)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 46)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(
                                            validationError != nil
                                                ? Color.brandRed.opacity(0.75)
                                                : Color.white.opacity(isDark ? 0.16 : 0.35),
                                            lineWidth: 1
                                        )
                                )
                                .onChange(of: name) { _, _ in
                                    validationError = nil
                                    duplicateWarning = false
                                    confirmedDuplicate = false
                                }
                                .onSubmit {
                                    submit()
                                }

                                if let validationError {
                                    Label(
                                        validationError == .emptyName
                                            ? IOSLocalization.t("ios_player_err_empty_name")
                                            : IOSLocalization.t("library_player_name_too_long"),
                                        systemImage: "exclamationmark.circle.fill"
                                    )
                                    .font(.caption)
                                    .foregroundStyle(Color.brandRed)
                                }

                                if duplicateWarning {
                                    Label(
                                        IOSLocalization.t("ios_player_err_duplicate_name"),
                                        systemImage: "exclamationmark.triangle.fill"
                                    )
                                    .font(.caption)
                                    .foregroundStyle(palette.accent)
                                }
                            }
                        }

                        IOSGlassCard(cornerRadius: 20, padding: 16) {
                            VStack(spacing: 14) {
                                PhotosPicker(
                                    selection: $selectedPhotoItem,
                                    matching: .images,
                                    photoLibrary: .shared()
                                ) {
                                    HStack(spacing: 12) {
                                        if let avatarPreview {
                                            Image(uiImage: avatarPreview)
                                                .resizable()
                                                .scaledToFill()
                                                .frame(width: 44, height: 44)
                                                .clipShape(Circle())
                                        } else {
                                            ZStack {
                                                Circle()
                                                    .fill(palette.accent.opacity(0.16))
                                                    .frame(width: 44, height: 44)
                                                Image(systemName: "person.crop.circle.badge.plus")
                                                    .font(.title3)
                                                    .foregroundStyle(palette.accentLight)
                                            }
                                        }

                                        Text(
                                            avatarData == nil
                                                ? IOSLocalization.t("library_player_avatar")
                                                : IOSLocalization.t("library_player_avatar_selected")
                                        )
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(isDark ? .white : .primary)

                                        Spacer(minLength: 8)

                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if currentClipId != nil {
                                    Divider()
                                        .opacity(isDark ? 0.25 : 0.45)

                                    Toggle(isOn: $assignToCurrent) {
                                        Text(IOSLocalization.t("ios_player_assign_toggle"))
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(isDark ? .white : .primary)
                                    }
                                    .tint(palette.accent)
                                    .frame(minHeight: 44)
                                }
                            }
                        }

                        Button {
                            submit()
                        } label: {
                            Label(
                                confirmedDuplicate
                                    ? IOSLocalization.t("library_create_anyway")
                                    : IOSLocalization.t("ios_player_add_confirm"),
                                systemImage: "person.badge.plus"
                            )
                        }
                        .buttonStyle(.iosGlass(.primary, expandsHorizontally: true))
                    }
                    .padding(18)
                }
            }
            .navigationTitle(IOSLocalization.t("ios_player_add_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(IOSLocalization.t("ios_common_cancel")) {
                        dismiss()
                    }
                    .frame(minWidth: 44, minHeight: 44)
                }
            }
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                isNameFocused = true
            }
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            Task {
                await loadAvatar(from: newItem)
            }
        }
    }

    private func loadAvatar(from item: PhotosPickerItem?) async {
        guard let item else { return }
        guard let rawData = try? await item.loadTransferable(type: Data.self),
              let uiImage = UIImage(data: rawData) else {
            return
        }
        let resized = downscaledAvatar(uiImage, maxDimension: 256)
        let jpeg = resized.jpegData(compressionQuality: 0.85) ?? rawData
        await MainActor.run {
            self.avatarPreview = resized
            self.avatarData = jpeg
        }
    }

    private func downscaledAvatar(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        guard max(size.width, size.height) > maxDimension, size.width > 0, size.height > 0 else {
            return image
        }
        let ratio = maxDimension / max(size.width, size.height)
        let targetSize = CGSize(width: size.width * ratio, height: size.height * ratio)
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    private func submit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch ManualPlayerDraft.validate(name: trimmed, existing: existingPlayerNames) {
        case .failure(let error):
            IOSHaptics.warning()
            withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                validationError = error
                duplicateWarning = false
                confirmedDuplicate = false
            }
        case .success(let warning):
            if warning == .duplicateName && !confirmedDuplicate {
                IOSHaptics.warning()
                withAnimation(IOSMotion.adaptive(IOSMotion.snappy, reduceMotion: reduceMotion)) {
                    duplicateWarning = true
                    confirmedDuplicate = true
                }
                return
            }

            if let created = store.addManualPlayer(
                name: trimmed,
                inSession: sessionName,
                assignToClipId: assignToCurrent ? currentClipId : nil,
                avatarData: avatarData
            ) {
                IOSHaptics.success()
                onPlayerCreated?(created)
                dismiss()
            }
        }
    }
}
#endif
