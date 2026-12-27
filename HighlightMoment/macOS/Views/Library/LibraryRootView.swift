//
//  LibraryRootView.swift
//  HighlightMoment
//
//  精彩库首层：场次列表 → 选中场次后进入审核台（ModernResultsView）
//

import SwiftUI

struct LibraryRootView: View {
    @ObservedObject private var viewModel = ResultsViewModel.shared
    @State private var selectedSession: String?
    let initialSession: String?
    let onConsumeInitialSession: (() -> Void)?
    let onImmersiveChange: (Bool) -> Void
    let onReanalyzeSession: (SessionReanalysisRequest) -> Void

    init(
        initialSession: String? = nil,
        onConsumeInitialSession: (() -> Void)? = nil,
        onImmersiveChange: @escaping (Bool) -> Void = { _ in },
        onReanalyzeSession: @escaping (SessionReanalysisRequest) -> Void = { _ in }
    ) {
        self.initialSession = initialSession
        self.onConsumeInitialSession = onConsumeInitialSession
        self.onImmersiveChange = onImmersiveChange
        self.onReanalyzeSession = onReanalyzeSession
    }

    var body: some View {
        Group {
            if let session = selectedSession {
                ModernResultsView(
                    session: session,
                    onBack: { selectedSession = nil }
                )
            } else {
                SessionListView(
                    viewModel: viewModel,
                    onOpen: { selectedSession = $0 },
                    onReanalyzeGoals: onReanalyzeSession
                )
            }
        }
        .onAppear {
            if viewModel.clips.isEmpty {
                viewModel.loadClips()
            }
            applyInitialSessionIfNeeded()
        }
        .onChange(of: initialSession) { _, _ in
            applyInitialSessionIfNeeded()
        }
        .onDisappear {
            // 离开精彩库（切 Tab 等）时恢复侧栏，避免沉浸状态泄漏到其他页面
            onImmersiveChange(false)
        }
        .onChange(of: selectedSession) { _, newValue in
            onImmersiveChange(newValue != nil)
        }
        .onChange(of: viewModel.sessionAggregates) { _, aggregates in
            if let selectedSession, !aggregates.contains(where: { $0.name == selectedSession }) {
                self.selectedSession = nil
            }
        }
    }

    /// 从实时分析托盘的进球卡片跳转：直接打开对应场次的两阶段复核台
    private func applyInitialSessionIfNeeded() {
        guard let session = initialSession, !session.isEmpty else { return }
        if viewModel.clips.isEmpty {
            viewModel.loadClips()
        }
        if viewModel.sessionAggregates.contains(where: { $0.name == session }) {
            selectedSession = session
        } else if viewModel.sessionAggregates.isEmpty {
            // 片段仍在写入时先进入该场次，等二进制观察者回填后自动刷新
            selectedSession = session
        }
        onConsumeInitialSession?()
    }
}
