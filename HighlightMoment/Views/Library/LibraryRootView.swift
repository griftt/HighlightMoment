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
    let onImmersiveChange: (Bool) -> Void
    let onReanalyzeSession: (SessionReanalysisRequest) -> Void

    init(
        onImmersiveChange: @escaping (Bool) -> Void = { _ in },
        onReanalyzeSession: @escaping (SessionReanalysisRequest) -> Void = { _ in }
    ) {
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
}
