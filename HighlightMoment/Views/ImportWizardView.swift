//
//  ImportWizardView.swift
//  HighlightMoment
//
//  导入二级页面：步骤条 + 独立步骤页。
//  默认 3 步（视频 → 画面 → 开始）；用户主动开启手动标注后才插入「篮筐」步骤。
//

import SwiftUI

struct ImportWizardView: View {
    @EnvironmentObject var localization: LocalizationManager
    @StateObject private var session: ImportSession

    let onConfirm: ([VideoTaskItem]) -> Void
    let onCancel: () -> Void

    @State private var currentStep: WizardStep = .video
    @State private var furthestStep: WizardStep = .video
    /// 1 = 前进，-1 = 后退，决定切页的滑动方向
    @State private var stepDirection: Int = 1

    enum WizardStep: Int, CaseIterable {
        case video
        case orientation
        case rim
        case output

        var titleKey: String {
            switch self {
            case .video: return "import_step_video"
            case .orientation: return "import_step_orientation"
            case .rim: return "import_step_rim"
            case .output: return "import_step_output"
            }
        }

        var icon: String {
            switch self {
            case .video: return "film"
            case .orientation: return "rectangle.portrait.rotate"
            case .rim: return "scope"
            case .output: return "play.circle"
            }
        }
    }

    let initialSessionName: String?

    init(
        videoURLs: [URL],
        videoDuration: Double,
        initialManualRim: Bool = false,
        initialStep: WizardStep = .video,
        initialRotate180: Bool = false,
        initialSessionName: String? = nil,
        onConfirm: @escaping ([VideoTaskItem]) -> Void,
        onCancel: @escaping () -> Void
    ) {
        let s = ImportSession(videoURLs: videoURLs, videoDuration: videoDuration)
        s.manualRimEnabled = initialManualRim
        s.rotate180 = initialRotate180
        _session = StateObject(wrappedValue: s)
        _currentStep = State(initialValue: initialStep)
        _furthestStep = State(initialValue: initialStep)
        self.initialSessionName = initialSessionName
        self.onConfirm = onConfirm
        self.onCancel = onCancel
    }

    /// 当前生效的步骤序列
    private var activeSteps: [WizardStep] {
        session.manualRimEnabled
            ? [.video, .orientation, .rim, .output]
            : [.video, .orientation, .output]
    }

    private var currentIndex: Int {
        activeSteps.firstIndex(of: currentStep) ?? 0
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            stepBar
            Divider().overlay(Color.white.opacity(0.08))
            content
                .id(currentStep)
                .transition(.stepSlide(stepDirection))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            // 底栏直接作为 VStack 的固定高度子项：
            // 内容先拿剩余空间，窗口再小底栏也不会被顶出可视区
            footer
        }
        .background(
            LinearGradient(
                colors: [Color.darkBg, Color(red: 0.05, green: 0.06, blue: 0.09)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .onChange(of: session.manualRimEnabled) { _, enabled in
            // 关掉手动标注时，若正停在「篮筐」步骤，直接跳到「开始」
            if !enabled, currentStep == .rim {
                stepDirection = 1
                withAnimation(.easeInOut(duration: 0.22)) { currentStep = .output }
                furthestStep = .output
            }
        }
        .onChange(of: session.videoURLs.isEmpty) { _, isEmpty in
            // 视频被删光了就没有可分析的内容，退回首页重新选
            guard isEmpty else { return }
            onCancel()
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(localization.t("import_wizard_title"))
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                Text(localization.t("import_wizard_subtitle", session.videoURLs.count))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }

            Spacer()

            Button(action: onCancel) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                    Text(localization.t("import_back_home"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.07))
                .foregroundColor(.white.opacity(0.9))
                .cornerRadius(8)
            }
            .buttonStyle(PressablePlainButtonStyle())
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 18)
        .background(Color.black.opacity(0.25))
    }

    // MARK: - Step bar

    private var stepBar: some View {
        HStack(spacing: 0) {
            ForEach(Array(activeSteps.enumerated()), id: \.element) { index, step in
                stepNode(step, index: index)

                if index < activeSteps.count - 1 {
                    Rectangle()
                        .fill(index < currentIndex ? Color.brandOrange : Color.white.opacity(0.12))
                        .frame(height: 2)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 6)
                }
            }
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 16)
    }

    private func stepNode(_ step: WizardStep, index: Int) -> some View {
        let isActive = step == currentStep
        let isDone = index < currentIndex
        let isReachable = step.rawValue <= furthestStep.rawValue
        let tint: Color = isDone ? .neonGreen : (isActive ? .brandOrange : .white.opacity(0.35))

        return Button {
            guard isReachable, step != currentStep else { return }
            let targetIndex = activeSteps.firstIndex(of: step) ?? 0
            stepDirection = targetIndex > currentIndex ? 1 : -1
            withAnimation(.easeInOut(duration: 0.24)) { currentStep = step }
        } label: {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(isActive ? tint : Color.white.opacity(0.06))
                        .frame(width: 28, height: 28)
                    if isDone {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(Color.darkBg)
                    } else {
                        Image(systemName: step.icon)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(isActive ? Color.darkBg : tint)
                    }
                }
                .overlay(
                    Circle().stroke(isActive ? tint : Color.white.opacity(0.12), lineWidth: 1)
                )

                Text(localization.t(step.titleKey))
                    .font(.system(size: 12, weight: isActive ? .bold : .medium))
                    .foregroundColor(isActive ? .white : tint)
            }
        }
        .buttonStyle(PressablePlainButtonStyle())
        .disabled(!isReachable)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch currentStep {
        case .video:
            ImportStepVideoView(session: session)
        case .orientation:
            ImportStepOrientationView(session: session)
        case .rim:
            ImportStepRimMarkView(session: session)
        case .output:
            ImportStepOutputView(session: session)
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 12) {
            if currentIndex > 0 {
                Button {
                    goPrevious()
                } label: {
                    Text(localization.t("import_prev"))
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.07))
                        .foregroundColor(.white.opacity(0.9))
                        .cornerRadius(10)
                }
                .buttonStyle(PressablePlainButtonStyle())
            }

            Spacer()

            if currentStep != .output {
                Button {
                    goNext()
                } label: {
                    HStack(spacing: 6) {
                        Text(localization.t("import_next"))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .font(.system(size: 13, weight: .bold))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                    .background(canGoNext ? Color.brandOrange : Color.white.opacity(0.1))
                    .foregroundColor(canGoNext ? .white : .white.opacity(0.4))
                    .cornerRadius(10)
                }
                .buttonStyle(PressablePlainButtonStyle())
                .disabled(!canGoNext)
            } else {
                Button {
                    onConfirm(session.buildTasks())
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "sparkles")
                        Text(localization.t("import_start"))
                    }
                    .font(.system(size: 13, weight: .bold))
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    .background(LinearGradient(colors: [.brandOrange, .neonBlue], startPoint: .leading, endPoint: .trailing))
                    .foregroundColor(.white)
                    .cornerRadius(10)
                    .shadow(color: .brandOrange.opacity(0.35), radius: 10)
                }
                .buttonStyle(PressablePlainButtonStyle())
                .disabled(session.videoURLs.isEmpty)
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 14)
        .background(Color(red: 0.04, green: 0.05, blue: 0.07))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
        }
    }

    private var canGoNext: Bool {
        guard !session.videoURLs.isEmpty else { return false }
        // 手动标注至少要标够 3 张才放行
        if currentStep == .rim, !session.canProceedFromRim { return false }
        return true
    }

    private func goNext() {
        let steps = activeSteps
        guard let index = steps.firstIndex(of: currentStep), index < steps.count - 1 else { return }
        let next = steps[index + 1]
        stepDirection = 1
        withAnimation(.easeInOut(duration: 0.24)) {
            currentStep = next
            if next.rawValue > furthestStep.rawValue {
                furthestStep = next
            }
        }
    }

    private func goPrevious() {
        let steps = activeSteps
        guard let index = steps.firstIndex(of: currentStep), index > 0 else { return }
        stepDirection = -1
        withAnimation(.easeInOut(duration: 0.24)) {
            currentStep = steps[index - 1]
        }
    }
}
