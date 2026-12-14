//
//  AddPlayerSheet.swift
//  HighlightMoment
//
//  新增手动球员：名称校验、可选头像，以及是否把当前片段分配给新球员。
//

import Foundation

enum ManualPlayerValidationError: Error, Equatable {
    case emptyName
    case tooLong
}

enum ManualPlayerWarning: Equatable {
    case duplicateName
}

enum ManualPlayerDraft {
    static func validate(name: String, existing: [String]) -> Result<ManualPlayerWarning?, ManualPlayerValidationError> {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .failure(.emptyName) }
        if trimmed.count > 20 { return .failure(.tooLong) }
        if existing.contains(trimmed) { return .success(.duplicateName) }
        return .success(nil)
    }
}

#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

struct AddPlayerSheet: View {
    let existingNames: [String]
    /// 无场次时无法落库，保留弹窗并给出内联提示
    let sessionAvailable: Bool
    let onCancel: () -> Void
    let onCreate: (String, URL?, Bool) -> Void

    @State private var name = ""
    @State private var avatarURL: URL?
    @State private var assignCurrent = true
    @State private var error: ManualPlayerValidationError?
    @State private var warning: ManualPlayerWarning?
    @State private var confirmedDuplicate = false
    @State private var showAvatarImporter = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("library_add_player".localized).font(.headline)
            TextField("library_player_name".localized, text: $name)
                .onChange(of: name) { _, _ in
                    error = nil
                    warning = nil
                    confirmedDuplicate = false
                }
            Button(avatarURL == nil
                   ? "library_player_avatar".localized
                   : "library_player_avatar_selected".localized) {
                showAvatarImporter = true
            }
            .fileImporter(
                isPresented: $showAvatarImporter,
                allowedContentTypes: [.image],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result {
                    avatarURL = urls.first
                }
            }
            Toggle("library_player_assign_current".localized, isOn: $assignCurrent)
            if !sessionAvailable {
                Text("library_session_required".localized).foregroundStyle(.red)
            }
            if let error {
                Text(error == .emptyName
                     ? "library_player_name_required".localized
                     : "library_player_name_too_long".localized)
                    .foregroundStyle(.red)
            }
            if warning == .duplicateName {
                Text("library_player_duplicate_warning".localized)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.brandOrange)
            }
            HStack {
                Spacer()
                Button("cancel".localized, action: onCancel)
                Button(confirmedDuplicate
                       ? "library_create_anyway".localized
                       : "library_create".localized) {
                    switch ManualPlayerDraft.validate(name: name, existing: existingNames) {
                    case .failure(let e):
                        error = e
                        warning = nil
                        confirmedDuplicate = false
                    case .success(let w):
                        if w == .duplicateName && !confirmedDuplicate {
                            warning = .duplicateName
                            confirmedDuplicate = true
                        } else {
                            onCreate(name.trimmingCharacters(in: .whitespacesAndNewlines), avatarURL, assignCurrent)
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!sessionAvailable)
            }
        }
        .padding(20)
        .frame(width: 360)
    }
}
#endif
