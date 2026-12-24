//
//  SessionListView.swift
//  HighlightMoment
//
//  精彩库首层：场次主推卡 + 其他场次片单
//

import SwiftUI

struct SessionListView: View {
    @ObservedObject var viewModel: ResultsViewModel
    @ObservedObject private var theme = ThemeManager.shared
    let onOpen: (String) -> Void
    let onReanalyzeGoals: (SessionReanalysisRequest) -> Void
    @State private var renamingSession: String?
    @State private var renameDraft = ""
    @State private var renameError: String?
    @FocusState private var isRenameFieldFocused: Bool
    @State private var regroupingSession: SessionAggregate?
    @State private var reanalyzingSource: SessionAnalysisSource?
    @State private var missingSourceAlertMessage: String?
    @State private var showAllSessions = false

    init(
        viewModel: ResultsViewModel,
        onOpen: @escaping (String) -> Void,
        onReanalyzeGoals: @escaping (SessionReanalysisRequest) -> Void = { _ in }
    ) {
        self.viewModel = viewModel
        self.onOpen = onOpen
        self.onReanalyzeGoals = onReanalyzeGoals
    }

    private var hero: SessionAggregate? {
        viewModel.sessionAggregates.first { $0.pendingCount > 0 }
            ?? viewModel.sessionAggregates.first
    }

    private var rest: [SessionAggregate] {
        viewModel.sessionAggregates.filter { $0.id != hero?.id }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("library_title".localized).font(.system(size: 30, weight: .bold))
                    Spacer()
                    Text("library_sessions".localized(viewModel.sessionAggregates.count))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                if viewModel.sessionAggregates.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "film.stack")
                            .font(.system(size: 28, weight: .light))
                        Text("library_empty_title".localized)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                        Button("library_empty_action".localized) {
                            NotificationCenter.default.post(name: .switchAppTab, object: "dashboard")
                        }
                        .buttonStyle(.desktopHover)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.brandOrange)
                    }
                    .frame(maxWidth: .infinity, minHeight: 220)
                }
                if let hero {
                    SessionHeroCard(
                        session: hero,
                        onOpen: { onOpen(hero.name) },
                        onRename: { name in
                            renameDraft = name
                            renameError = nil
                            renamingSession = name
                        },
                        onRegroup: { handleRegroupRequest($0) },
                        onReanalyzeGoals: { handleReanalyzeGoalsRequest($0) }
                    )
                }
                if !rest.isEmpty {
                    HStack {
                        Text("library_other_sessions".localized).font(.headline)
                        Spacer()
                        if rest.count > 4 {
                            Button(showAllSessions
                                   ? "library_collapse".localized
                                   : "library_view_all_sessions".localized(rest.count)) {
                                showAllSessions.toggle()
                            }
                            .buttonStyle(.desktopHover)
                            .font(.caption)
                            .foregroundStyle(Color.brandOrange)
                        }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                        ForEach(showAllSessions ? rest : Array(rest.prefix(4))) { item in
                            SessionPosterCard(
                                session: item,
                                onOpen: { onOpen(item.name) },
                                onRename: { name in
                            renameDraft = name
                            renameError = nil
                            renamingSession = name
                        },
                                onRegroup: { handleRegroupRequest($0) },
                                onReanalyzeGoals: { handleReanalyzeGoalsRequest($0) }
                            )
                        }
                    }
                }
            }
            .padding(22)
        }
        .background(Color.darkBg)
        .sheet(isPresented: Binding(
            get: { renamingSession != nil },
            set: { if !$0 { renamingSession = nil; renameError = nil } }
        )) {
            renameSessionSheet
        }
        .alert("results_regroup_confirm_title".localized, isPresented: Binding(
            get: { regroupingSession != nil },
            set: { if !$0 { regroupingSession = nil } }
        )) {
            Button("cancel".localized, role: .cancel) { regroupingSession = nil }
            Button("results_regroup_confirm_action".localized, role: .destructive) {
                if let target = regroupingSession {
                    viewModel.enqueueGrouping(for: target.name, replaceManual: true)
                }
                regroupingSession = nil
            }
        } message: {
            Text("results_regroup_confirm_message".localized)
        }
        .overlay {
            if let source = reanalyzingSource {
                ZStack {
                    Color.black.opacity(0.58)
                        .ignoresSafeArea()
                        .onTapGesture { reanalyzingSource = nil }

                    ReanalyzeGoalsSheet(
                        source: source,
                        onSelect: { mode in
                            onReanalyzeGoals(SessionReanalysisRequest(source: source, mode: mode))
                            reanalyzingSource = nil
                        },
                        onCancel: {
                            reanalyzingSource = nil
                        }
                    )
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
                }
                .animation(.easeOut(duration: 0.16), value: reanalyzingSource != nil)
            }
        }
        .alert("library_reanalyze_unavailable_title".localized, isPresented: Binding(
            get: { missingSourceAlertMessage != nil },
            set: { if !$0 { missingSourceAlertMessage = nil } }
        )) {
            Button("ok".localized, role: .cancel) { missingSourceAlertMessage = nil }
        } message: {
            Text(missingSourceAlertMessage ?? "")
        }
    }

    private var renameSessionSheet: some View {
        let oldName = renamingSession ?? ""
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("library_rename_session".localized, systemImage: "pencil")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
            }

            TextField("library_session_name_placeholder".localized, text: $renameDraft)
                .textFieldStyle(.roundedBorder)
                .focused($isRenameFieldFocused)
                .onChange(of: renameDraft) { _, _ in
                    renameError = nil
                }
                .onSubmit {
                    commitSessionRename(from: oldName)
                }

            if let renameError {
                Text(renameError)
                    .font(.system(size: 11.5))
                    .foregroundColor(.brandRed)
            }

            HStack {
                Spacer()
                Button("cancel".localized) {
                    renamingSession = nil
                    renameError = nil
                }
                .buttonStyle(.app(.secondary, size: .compact))

                Button("library_save".localized) {
                    commitSessionRename(from: oldName)
                }
                .buttonStyle(.app(.primary, size: .compact))
                .disabled(trimmed.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 360)
        .background(Color.panelBg)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                isRenameFieldFocused = true
            }
        }
    }

    private func commitSessionRename(from oldName: String) {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !oldName.isEmpty, !trimmed.isEmpty else { return }
        if trimmed == oldName {
            renamingSession = nil
            renameError = nil
            return
        }
        let existsInClips = ClipManager.shared.clips.contains { $0.sessionName == trimmed }
        if existsInClips {
            renameError = "library_rename_duplicate_error".localized
            return
        }
        ClipManager.shared.renameSession(from: oldName, to: trimmed)
        renamingSession = nil
        renameError = nil
    }

    private func handleRegroupRequest(_ session: SessionAggregate) {
        if session.playerCount == 0 {
            viewModel.enqueueGrouping(for: session.name, replaceManual: false)
        } else {
            regroupingSession = session
        }
    }

    private func handleReanalyzeGoalsRequest(_ session: SessionAggregate) {
        guard let source = ClipManager.shared.sessionAnalysisSource(for: session.name) else {
            missingSourceAlertMessage = "library_reanalyze_no_source".localized
            return
        }
        let existingURLs = source.sourceVideoURLs.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existingURLs.isEmpty else {
            let separator = LocalizationManager.shared.isChinese ? "、" : ", "
            let paths = source.sourceVideoURLs.map(\.lastPathComponent).joined(separator: separator)
            missingSourceAlertMessage = "library_reanalyze_missing_files".localized(paths)
            return
        }
        reanalyzingSource = SessionAnalysisSource(
            sessionName: source.sessionName,
            sourceVideoURLs: existingURLs,
            savedRimBox: source.savedRimBox,
            isManualRim: source.isManualRim,
            rotate180: source.rotate180
        )
    }
}

private func durationLabel(_ seconds: TimeInterval) -> String {
    let total = Int(seconds.rounded())
    if total >= 3600 {
        return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }
    return String(format: "%d:%02d", total / 60, total % 60)
}

private func groupingLabel(_ state: SessionGroupingState) -> String {
    switch state {
    case .notStarted(let manual):
        return manual > 0
            ? "library_grouping_manual".localized(manual)
            : "library_grouping_not_started".localized
    case .queued:
        return "library_grouping_queued".localized
    case .running(let done, let total):
        return "library_grouping_running".localized(done, total)
    case .done(let players, let review, _):
        if players == 0 {
            return "library_grouping_done_zero".localized
        }
        return review > 0
            ? "library_grouping_done_review".localized(players, review)
            : "library_grouping_done".localized(players)
    }
}

private struct SessionCover: View {
    let thumbnail: PlatformImage?
    var body: some View {
        ZStack {
            Color.white.opacity(0.06)
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "sportscourt")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.secondary)
            }
        }
        .clipped()
    }
}

private struct SessionAvatar: View {
    let path: String?
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Circle().fill(Color.white.opacity(0.10))
            }
        }
        .frame(width: 24, height: 24)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.darkBg, lineWidth: 2))
        .onAppear(perform: loadImage)
        .onChange(of: path) { _, _ in loadImage() }
    }

    /// 使用进程级内存缓存，避免列表重绘或切换场次时重复读盘解码头像。
    private func loadImage() {
        image = path.flatMap { AvatarImageCache.image(atPath: $0) }
    }
}

struct SessionHeroCard: View {
    let session: SessionAggregate
    let onOpen: () -> Void
    let onRename: (String) -> Void
    let onRegroup: (SessionAggregate) -> Void
    let onReanalyzeGoals: (SessionAggregate) -> Void

    private var isGroupingActive: Bool {
        switch session.groupingState {
        case .running, .queued:
            return true
        case .notStarted, .done:
            return false
        }
    }

    private let heroHeight: CGFloat = 340

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            SessionCover(thumbnail: session.coverClip?.thumbnail)
                .frame(maxWidth: .infinity)
                .frame(height: heroHeight)

            // 与设计稿一致：左侧压暗给文字让位，底部再压一层让 CTA 站得住
            LinearGradient(
                colors: [Color.black.opacity(0.88), Color.black.opacity(0.48), Color.black.opacity(0.06)],
                startPoint: .leading,
                endPoint: .trailing
            )
            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.62)],
                startPoint: .top,
                endPoint: .bottom
            )

            heroContent
                .padding(.leading, 32)
                .padding(.bottom, 28)
                .padding(.trailing, 330)
        }
        .frame(height: heroHeight)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.brandOrange.opacity(0.28), lineWidth: 1)
        )
        .overlay(alignment: .bottomTrailing) { heroActions.padding(28) }
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture(perform: onOpen)
        .contextMenu {
            Button {
                onReanalyzeGoals(session)
            } label: {
                Label("library_reanalyze_goals".localized, systemImage: "arrow.clockwise.circle")
            }
            Button {
                onRegroup(session)
            } label: {
                Label("results_regroup_shooters".localized, systemImage: "sparkles")
            }
            .disabled(isGroupingActive)
            Button("library_rename_session".localized) { onRename(session.name) }
        }
        .onAppear { loadCover() }
    }

    private var heroContent: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 7) {
                Circle()
                    .fill(Color.brandOrange)
                    .frame(width: 6, height: 6)
                Text(session.pendingCount > 0
                     ? "library_hero_continue_tag".localized(session.pendingCount)
                     : "library_hero_ready".localized)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(Color(red: 1.0, green: 0.77, blue: 0.61))
            .padding(.horizontal, 9)
            .frame(height: 25)
            .background(Color.brandOrange.opacity(0.16))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.brandOrange.opacity(0.34), lineWidth: 1)
            )

            Text(session.name)
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .shadow(color: .black.opacity(0.35), radius: 12, y: 3)

            HStack(spacing: 22) {
                heroMetric(session.clipCount, "library_goal_count_short".localized)
                heroMetric(session.playerCount, "library_player_count_short".localized)
                heroMetric(session.sourceVideoCount, "library_source_video_count_short".localized)
                if session.pendingCount > 0 {
                    heroMetric(session.pendingCount, "library_pending_count_short".localized, highlight: true)
                }
            }

            HStack(spacing: 9) {
                HStack(spacing: -6) {
                    ForEach(Array(session.playerAvatars.prefix(4)), id: \.self) { path in
                        SessionAvatar(path: path)
                    }
                }
                Text(groupingLabel(session.groupingState))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.white.opacity(0.66))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: 640, alignment: .leading)
    }

    private func heroMetric(_ value: Int, _ label: String, highlight: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text("\(value)")
                .font(.system(size: 20, weight: .semibold, design: .monospaced))
                .foregroundStyle(highlight ? Color.yellow : .white)
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.white.opacity(0.68))
        }
    }

    private var heroActions: some View {
        HStack(spacing: 10) {
            Button(action: { onReanalyzeGoals(session) }) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                    Text("library_reanalyze_goals".localized)
                }
            }
            .buttonStyle(.app(.secondary, size: .large))

            Button(action: { onRename(session.name) }) {
                Text("library_rename".localized)
            }
            .buttonStyle(.app(.secondary, size: .large))

            Button(action: onOpen) {
                HStack(spacing: 7) {
                    Text("library_hero_enter".localized)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                }
            }
            .buttonStyle(.app(.primary, size: .large))
        }
    }

    /// 只对可见封面按需加载缩略图/时长，避免首屏为所有场次解码。
    private func loadCover() {
        guard let clip = session.coverClip else { return }
        if clip.thumbnail == nil {
            ClipManager.shared.requestThumbnail(for: clip)
        }
        if clip.duration == 0 {
            ClipManager.shared.requestDuration(for: clip)
        }
    }
}

struct SessionPosterCard: View {
    let session: SessionAggregate
    let onOpen: () -> Void
    let onRename: (String) -> Void
    let onRegroup: (SessionAggregate) -> Void
    let onReanalyzeGoals: (SessionAggregate) -> Void

    private var isGroupingActive: Bool {
        switch session.groupingState {
        case .running, .queued:
            return true
        case .notStarted, .done:
            return false
        }
    }

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    SessionCover(thumbnail: session.coverClip?.thumbnail)
                        .frame(height: 150)
                    LinearGradient(
                        colors: [Color.clear, Color.black.opacity(0.72)],
                        startPoint: .center,
                        endPoint: .bottom
                    )
                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusDotColor)
                            .frame(width: 6, height: 6)
                        Text(groupingLabel(session.groupingState))
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Color.white.opacity(0.86))
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Color.black.opacity(0.55))
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(Color.white.opacity(0.12), lineWidth: 1)
                    )
                    .padding(10)

                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.16))
                        .clipShape(Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.22), lineWidth: 1))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(12)
                }
                .frame(height: 150)
                .clipped()

                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(session.name)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                        Text("library_source_videos_duration".localized(
                            session.sourceVideoCount,
                            durationLabel(session.totalDuration)
                        ))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if session.pendingCount > 0 {
                            Text("library_pending_count".localized(session.pendingCount))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.brandOrange)
                        }
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(session.clipCount)")
                            .font(.system(size: 22, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.brandOrange)
                        Text("library_poster_score_subtitle".localized(session.playerCount))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .fixedSize()
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 12)
            }
            .background(Color.white.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 13))
            .overlay(
                RoundedRectangle(cornerRadius: 13)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.desktopHover)
        .contextMenu {
            Button {
                onReanalyzeGoals(session)
            } label: {
                Label("library_reanalyze_goals".localized, systemImage: "arrow.clockwise.circle")
            }
            Button {
                onRegroup(session)
            } label: {
                Label("results_regroup_shooters".localized, systemImage: "sparkles")
            }
            .disabled(isGroupingActive)
            Button("library_rename_session".localized) { onRename(session.name) }
        }
        .onAppear { loadCover() }
    }

    private var statusDotColor: Color {
        switch session.groupingState {
        case .done:
            return .green
        case .running, .queued:
            return .yellow
        case .notStarted:
            return Color.white.opacity(0.45)
        }
    }

    /// 只对可见封面按需加载缩略图/时长，避免首屏为所有场次解码。
    private func loadCover() {
        guard let clip = session.coverClip else { return }
        if clip.thumbnail == nil {
            ClipManager.shared.requestThumbnail(for: clip)
        }
        if clip.duration == 0 {
            ClipManager.shared.requestDuration(for: clip)
        }
    }
}

private struct ReanalyzeGoalsSheet: View {
    let source: SessionAnalysisSource
    let onSelect: (SessionReanalysisMode) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.brandOrange.opacity(0.16))
                        .frame(width: 38, height: 38)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.brandOrange.opacity(0.35), lineWidth: 1)
                        )
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.brandOrange)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("library_reanalyze_goals".localized)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                    Text(source.sessionName)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                }

                Spacer()

                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.desktopHover)
            }

            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.brandOrange)
                Text(source.isManualRim && source.savedRimBox != nil
                     ? "library_reanalyze_notice_manual".localized
                     : "library_reanalyze_notice_default".localized)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.76))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.brandOrange.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.brandOrange.opacity(0.22), lineWidth: 1)
            )

            VStack(spacing: 10) {
                if source.savedRimBox != nil {
                    optionCard(
                        icon: "scope",
                        title: source.isManualRim ? "library_reanalyze_reuse_manual_title".localized : "library_reanalyze_reuse_saved_title".localized,
                        subtitle: "library_reanalyze_reuse_subtitle".localized,
                        accent: true
                    ) {
                        onSelect(.reuseSavedRim)
                    }
                }

                optionCard(
                    icon: "viewfinder",
                    title: source.isManualRim ? "library_reanalyze_reselect_manual_title".localized : "library_reanalyze_switch_manual_title".localized,
                    subtitle: "library_reanalyze_manual_subtitle".localized,
                    accent: source.savedRimBox == nil
                ) {
                    onSelect(.reselectManualRim)
                }

                if !source.isManualRim {
                    optionCard(
                        icon: "sparkles",
                        title: "library_reanalyze_auto_title".localized,
                        subtitle: "library_reanalyze_auto_subtitle".localized,
                        accent: false
                    ) {
                        onSelect(.autoRim)
                    }
                }
            }

            HStack {
                Spacer()
                Button("cancel".localized, action: onCancel)
                    .buttonStyle(.desktopHover)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .padding(.horizontal, 16)
                    .frame(height: 34)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(22)
        .frame(width: 440)
        .background(Color(red: 0.08, green: 0.09, blue: 0.12))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.55), radius: 32, y: 12)
    }

    private func optionCard(
        icon: String,
        title: String,
        subtitle: String,
        accent: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(accent ? Color.brandOrange : Color.white.opacity(0.8))
                    .frame(width: 34, height: 34)
                    .background(accent ? Color.brandOrange.opacity(0.16) : Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.white.opacity(0.56))
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent ? Color.brandOrange : Color.white.opacity(0.35))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(accent ? Color.brandOrange.opacity(0.10) : Color.white.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .overlay(
                RoundedRectangle(cornerRadius: 11)
                    .stroke(accent ? Color.brandOrange.opacity(0.45) : Color.white.opacity(0.08), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.desktopHover)
    }
}
