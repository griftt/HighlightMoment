//
//  ImportStepOrientationView.swift
//  HighlightMoment
//
//  导入向导 · 第二步：画面方向校正
//

import SwiftUI
import VideoAnalysisSDK
#if os(macOS)
import AppKit
#endif

struct ImportStepOrientationView: View {
    @EnvironmentObject var localization: LocalizationManager
    @ObservedObject var session: ImportSession
    @ObservedObject private var settings = SettingsService.shared

    /// 除预览外，内边距、标题、提示和配置选项至少需要的高度
    private static let minimumBodyHeight: CGFloat = 520

    var body: some View {
        GeometryReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                stepContent
                    // 高度锁到当前可用空间：预览弹性伸缩；
                    // 窗口过矮时页面内部滚动，而不是把底部操作栏顶出窗口
                    .frame(height: max(proxy.size.height, Self.minimumBodyHeight))
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var stepContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(localization.t("import_orientation_title"))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
                rotateButton
            }

            preview

            Text(localization.t("import_rotate_hint"))
                .font(.caption)
                .foregroundColor(.secondary)

            cameraModeCard

            goalEngineCard

            manualRimToggle
        }
        .padding(26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: settings.cameraMode) { _, mode in
            // 动态机位每帧自动追踪篮筐，切过去时自动关闭手动标记
            if mode == CameraMode.dynamic.rawValue && session.manualRimEnabled {
                session.manualRimEnabled = false
            }
        }
    }

    private var isDynamicCamera: Bool {
        settings.cameraMode == CameraMode.dynamic.rawValue
    }

    private var cameraModeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: isDynamicCamera ? "video.and.waveform" : "video.fill")
                        .foregroundColor(.brandOrange)
                    Text(localization.t("settings_camera_mode"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                }
                Spacer()
                Picker("", selection: $settings.cameraMode) {
                    Text(localization.t("settings_camera_mode_fixed")).tag(CameraMode.fixed.rawValue)
                    Text(localization.t("settings_camera_mode_dynamic")).tag(CameraMode.dynamic.rawValue)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)
            }

            Text(
                isDynamicCamera
                    ? localization.t("import_camera_mode_dynamic_desc")
                    : localization.t("import_camera_mode_fixed_desc")
            )
            .font(.caption)
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(Color.white.opacity(0.04))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        )
    }

    private var goalEngineCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: settings.isAIDecisionMode ? "wand.and.stars" : "cpu")
                        .foregroundColor(.brandOrange)
                    Text(localization.t("settings_goal_engine_title"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                }
                Spacer()
                Picker("", selection: $settings.goalDetectionMode) {
                    Text(localization.t("settings_goal_engine_local")).tag("local")
                    Text(localization.t("import_goal_engine_ai_short")).tag("ai_decision")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)
            }

            if settings.isAIDecisionMode {
                let hasKey = settings.makeGoalDecisionStrategy() != nil
                Text(
                    hasKey
                        ? (isDynamicCamera
                            ? localization.t("import_goal_ai_dynamic_hint", arguments: [settings.goalDecisionSummaryLabel])
                            : localization.t("import_goal_ai_fixed_hint", arguments: [settings.goalDecisionSummaryLabel, String(format: "%.2f", settings.goalDecisionConfirmThreshold)]))
                        : localization.t("import_goal_ai_missing_key")
                )
                .font(.caption)
                .foregroundColor(hasKey ? .secondary : .brandOrange)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.04))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        )
    }

    private var manualRimToggle: some View {
        Toggle(isOn: $session.manualRimEnabled) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Image(systemName: "scope")
                        .foregroundColor(isDynamicCamera ? .secondary : .brandOrange)
                    Text(localization.t("import_manual_rim_toggle"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(isDynamicCamera ? .secondary : .white)
                }
                Text(
                    isDynamicCamera
                        ? localization.t("import_manual_rim_dynamic_desc")
                        : localization.t("import_manual_rim_desc")
                )
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(SwitchToggleStyle(tint: .brandOrange))
        .disabled(isDynamicCamera)
        .opacity(isDynamicCamera ? 0.65 : 1.0)
        .padding(14)
        .background(Color.brandOrange.opacity(session.manualRimEnabled ? 0.08 : 0.02))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(session.manualRimEnabled ? Color.brandOrange.opacity(0.32) : Color.white.opacity(0.06), lineWidth: 1)
        )
    }

    private var rotateButton: some View {
        Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                session.rotate180.toggle()
                // 已标注的框跟着画面一起转
                if session.rimMarks.count > 0 {
                    var rotated = RimMarkSet()
                    for mark in session.rimMarks.marks {
                        rotated.set(mark.box.rotated180(), at: mark.time)
                    }
                    session.rimMarks = rotated
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "rotate.right.fill")
                    .font(.system(size: 12, weight: .semibold))
                Text(session.rotate180
                     ? localization.t("import_rotate_on")
                     : localization.t("import_rotate_180"))
                    .font(.system(size: 12, weight: .semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(session.rotate180 ? Color.brandOrange.opacity(0.28) : Color.white.opacity(0.08))
            .foregroundColor(session.rotate180 ? .brandOrange : .white.opacity(0.9))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(session.rotate180 ? Color.brandOrange : Color.white.opacity(0.15), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.black.opacity(0.6))

            if let image = session.previewImage {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .rotationEffect(.degrees(session.rotate180 ? 180 : 0))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else if session.isLoadingPreview {
                ProgressView().scaleEffect(0.9)
            } else {
                Image(systemName: "video.slash")
                    .font(.title)
                    .foregroundColor(.secondary)
            }

            if session.rotate180 {
                VStack {
                    HStack {
                        Spacer()
                        Text("180°")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.brandOrange)
                            .foregroundColor(.white)
                            .cornerRadius(6)
                            .padding(12)
                    }
                    Spacer()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minHeight: 110)
    }
}
