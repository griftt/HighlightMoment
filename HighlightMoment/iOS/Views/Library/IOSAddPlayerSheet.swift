#if os(iOS)
//
//  IOSAddPlayerSheet.swift
//  HighlightMoment
//
//  iOS V1 新增手动球员弹窗：原生 insetGrouped Form、ManualPlayerDraft 校验、可选头像与分配当前片段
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

    private var accentColor: Color {
        IOSDesign.accent(for: theme.currentTheme, colorScheme: colorScheme)
    }

    private var existingPlayerNames: [String] {
        store.players(inSession: sessionName).map(\.displayName)
    }

    var body: some View {
        let _ = localization.currentLanguage

        NavigationStack {
            Form {
                Section {
                    TextField(
                        IOSLocalization.t("ios_player_name_placeholder"),
                        text: $name
                    )
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .focused($isNameFocused)
                    .onChange(of: name) { _, _ in
                        validationError = nil
                        duplicateWarning = false
                        confirmedDuplicate = false
                    }
                    .onSubmit {
                        submit()
                    }
                } header: {
                    Text(IOSLocalization.t("ios_player_name_label"))
                } footer: {
                    if let validationError {
                        Text(
                            validationError == .emptyName
                                ? IOSLocalization.t("ios_player_err_empty_name")
                                : IOSLocalization.t("library_player_name_too_long")
                        )
                        .foregroundStyle(Color(uiColor: .systemRed))
                    } else if duplicateWarning {
                        Text(IOSLocalization.t("ios_player_err_duplicate_name"))
                            .foregroundStyle(accentColor)
                    }
                }

                Section {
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
                                    .frame(width: 40, height: 40)
                                    .clipShape(Circle())
                            } else {
                                Image(systemName: "person.crop.circle.badge.plus")
                                    .font(.title2)
                                    .foregroundStyle(accentColor)
                                    .frame(width: 40, height: 40)
                            }

                            Text(
                                avatarData == nil
                                    ? IOSLocalization.t("library_player_avatar")
                                    : IOSLocalization.t("library_player_avatar_selected")
                            )
                            .foregroundStyle(.primary)

                            Spacer()
                        }
                    }

                    if currentClipId != nil {
                        Toggle(IOSLocalization.t("ios_player_assign_toggle"), isOn: $assignToCurrent)
                            .tint(accentColor)
                    }
                }
            }
            .navigationTitle(IOSLocalization.t("ios_player_add_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(IOSLocalization.t("ios_common_cancel")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(
                        confirmedDuplicate
                            ? IOSLocalization.t("library_create_anyway")
                            : IOSLocalization.t("ios_player_add_confirm")
                    ) {
                        submit()
                    }
                    .fontWeight(.semibold)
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
