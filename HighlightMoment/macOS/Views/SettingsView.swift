//
//  SettingsView.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/12/1.
//

import SwiftUI
import VideoAnalysisSDK

struct SettingsView: View {
    @ObservedObject var settings = SettingsService.shared
    @ObservedObject private var theme = ThemeManager.shared
    @EnvironmentObject var localization: LocalizationManager
    // 与 HUD 顶栏开关共用同一 UserDefaults key，保持双向实时同步
    @AppStorage(LiveVisionSettings.liveVisionPreviewKey) private var liveVisionPreviewEnabled: Bool = LiveVisionSettings.liveVisionPreviewDefault
    @AppStorage(LiveVisionSettings.goalFlyCaptureKey) private var goalFlyEnabled: Bool = LiveVisionSettings.goalFlyCaptureDefault
    @State private var showAdvancedOptions = false
    @State private var revealGeminiKey = false
    @State private var revealDecisionKey = false
    @State private var isTestingGemini = false
    @State private var isLoadingGeminiModels = false
    @State private var availableGeminiModels: [String] = [
        "gemini-flash-latest",
        "gemini-3-flash-preview",
        "gemini-3.1-flash-lite",
        "gemini-2.5-pro"
    ]
    @State private var availableOpenAIModels: [String] = [
        "gpt-4o-mini",
        "gpt-4o",
        "Qwen/Qwen2.5-VL-72B-Instruct",
        "qwen2.5-vl-7b-instruct"
    ]
    @State private var geminiTestResult: (ok: Bool, message: String)?
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // 1. 通用设置（语言切换 + 4 套深色主题 + 背景动效）
                settingsCard(
                    icon: "paintbrush.pointed.fill",
                    iconColor: .brandOrange,
                    title: localization.t("settings_section_general")
                ) {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 16) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(localization.t("settings_language"))
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundColor(.white)
                                Text(localization.t("settings_language_desc"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            
                            Spacer()
                            
                            Picker("", selection: Binding(
                                get: { localization.currentLanguage },
                                set: { localization.switchLanguage(to: $0) }
                            )) {
                                Text("简体中文").tag("zh-Hans")
                                Text("English").tag("en")
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 180)
                        }

                        Divider().background(Color.white.opacity(0.08))

                        // 4 套深色主题色卡选择器
                        VStack(alignment: .leading, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(localization.t("settings_theme_title"))
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundColor(.white)
                                Text(localization.t("settings_theme_desc"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }

                            HStack(spacing: 10) {
                                ForEach(AppTheme.allCases) { item in
                                    themeSwatchCard(for: item)
                                }
                            }
                        }

                        Divider().background(Color.white.opacity(0.08))

                        // 首页字符矩阵背景开关
                        HStack(spacing: 16) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(localization.t("settings_matrix_bg_title"))
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundColor(.white)
                                Text(localization.t("settings_matrix_bg_desc"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $theme.enableMatrixBackground)
                                .toggleStyle(.switch)
                                .labelsHidden()
                                .tint(.brandOrange)
                        }
                    }
                }

                // 1.5 工作台视觉（实时识别可视化 + 进球飞入托盘，与分析 HUD 顶栏开关实时同步）
                settingsCard(
                    icon: "sparkles",
                    iconColor: .neonGreen,
                    title: localization.t("settings_section_vision_title")
                ) {
                    VStack(alignment: .leading, spacing: 14) {
                        toggleRow(
                            icon: "eye.fill",
                            iconColor: .neonGreen,
                            title: localization.t("settings_live_vision_title"),
                            subtitle: localization.t("settings_live_vision_desc"),
                            isOn: Binding(
                                get: { liveVisionPreviewEnabled },
                                set: { newValue in
                                    liveVisionPreviewEnabled = newValue
                                    settings.liveVisionPreview = newValue
                                }
                            ),
                            tint: .neonGreen
                        )

                        Divider().background(Color.white.opacity(0.08))

                        toggleRow(
                            icon: "sparkles",
                            iconColor: .brandOrange,
                            title: localization.t("settings_goal_fly_title"),
                            subtitle: localization.t("settings_goal_fly_desc"),
                            isOn: Binding(
                                get: { goalFlyEnabled },
                                set: { newValue in
                                    goalFlyEnabled = newValue
                                    settings.goalFlyCapture = newValue
                                }
                            ),
                            tint: .brandOrange
                        )
                    }
                }

                // 2. 检测与剪辑（核心常用配置）
                settingsCard(
                    icon: "scissors",
                    iconColor: .brandOrange,
                    title: localization.t("settings_section_detection_clipping"),
                    badge: localization.t(
                        "settings_clip_duration_summary",
                        settings.clipLeadSeconds + settings.clipTrailSeconds
                    )
                ) {
                    VStack(alignment: .leading, spacing: 14) {
                        // 判定模式
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 12) {
                                Text(localization.t("settings_detection_mode"))
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(.white.opacity(0.85))
                                
                                Spacer()
                                
                                Picker("", selection: $settings.detectionSensitivity) {
                                    Text(localization.t("settings_mode_strict")).tag("balanced")
                                    Text(localization.t("settings_mode_balanced")).tag("highRecall")
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .frame(maxWidth: 220)
                            }
                            
                            Text(modeDescription)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }

                        Divider()
                            .background(Color.white.opacity(0.08))

                        // 机位模式（固定机位 / 动态机位每帧追踪篮筐）
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 12) {
                                Text(localization.t("settings_camera_mode"))
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(.white.opacity(0.85))

                                Spacer()

                                Picker("", selection: $settings.cameraMode) {
                                    Text(localization.t("settings_camera_mode_fixed")).tag(CameraMode.fixed.rawValue)
                                    Text(localization.t("settings_camera_mode_dynamic")).tag(CameraMode.dynamic.rawValue)
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .frame(maxWidth: 220)
                            }

                            Text(
                                settings.cameraMode == CameraMode.dynamic.rawValue
                                    ? localization.t("settings_camera_mode_dynamic_desc")
                                    : localization.t("settings_camera_mode_fixed_desc")
                            )
                            .font(.caption)
                            .foregroundColor(.secondary)
                        }

                        Divider()
                            .background(Color.white.opacity(0.08))

                        // 进球判定冷却：连续进球间隔短时调低，避免后一球被吞
                        VStack(alignment: .leading, spacing: 5) {
                            sliderRow(
                                icon: "timer",
                                iconColor: .brandOrange,
                                title: localization.t("settings_goal_cooldown"),
                                valueText: String(format: "%.1fs", settings.goalCooldown),
                                value: $settings.goalCooldown,
                                range: 0.3...5.0,
                                step: 0.1,
                                tint: .brandOrange,
                                minLabel: "0.3s",
                                maxLabel: "5.0s"
                            )
                            Text(localization.t("settings_goal_cooldown_desc"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }

                        Divider()
                            .background(Color.white.opacity(0.08))

                        // 剪辑前后时长
                        sliderRow(
                            icon: "backward.fill",
                            iconColor: .brandOrange,
                            title: localization.t("settings_lead_time"),
                            valueText: String(format: "%.1fs", settings.clipLeadSeconds),
                            value: $settings.clipLeadSeconds,
                            range: 0.0...10.0,
                            step: 0.5,
                            tint: .brandOrange,
                            minLabel: "0.0s",
                            maxLabel: "10.0s"
                        )

                        sliderRow(
                            icon: "forward.fill",
                            iconColor: .brandOrange,
                            title: localization.t("settings_trail_time"),
                            valueText: String(format: "%.1fs", settings.clipTrailSeconds),
                            value: $settings.clipTrailSeconds,
                            range: 0.0...10.0,
                            step: 0.5,
                            tint: .brandOrange,
                            minLabel: "0.0s",
                            maxLabel: "10.0s"
                        )
                        
                        Divider()
                            .background(Color.white.opacity(0.08))
                        
                        // 自定义导出目录
                        HStack(spacing: 12) {
                            Image(systemName: "folder.badge.gearshape")
                                .font(.system(size: 14))
                                .foregroundColor(.neonBlue)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(localization.t("settings_output_dir"))
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(.white)
                                Text(ClipManager.shared.clipsDirectory.path)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            if !settings.customOutputDirectory.isEmpty {
                                Button(localization.t("settings_output_dir_reset")) {
                                    settings.customOutputDirectory = ""
                                    SecurityScopedBookmarkStore.shared.clearBookmark(forKey: SecurityScopedBookmarkStore.outputDirectoryKey)
                                    ClipManager.shared.reloadClips()
                                }
                                .buttonStyle(.desktopHover)
                                .font(.caption)
                                .foregroundColor(.secondary)
                            }
                            Button(localization.t("settings_output_dir_choose")) {
                                let panel = NSOpenPanel()
                                panel.canChooseFiles = false
                                panel.canChooseDirectories = true
                                panel.canCreateDirectories = true
                                panel.allowsMultipleSelection = false
                                if panel.runModal() == .OK, let url = panel.url {
                                    SecurityScopedBookmarkStore.shared.saveBookmark(
                                        for: url,
                                        key: SecurityScopedBookmarkStore.outputDirectoryKey
                                    )
                                    settings.customOutputDirectory = url.path
                                    ClipManager.shared.reloadClips()
                                }
                            }
                            .buttonStyle(.desktopHover)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.08))
                            .cornerRadius(7)
                        }
                    }
                }
                
                // 2.5 AI 服务商与密钥（独立配置：一个厂家只填一次，全 App 通用）
                aiProvidersSettingsCard

                // 2.6 进球检测引擎（只选择模式与策略，不再重复填 Key）
                goalDecisionSettingsCard

                // 3. 进球人识别与分组引擎
                geminiSettingsCard

                // 3.5 高级设置（专家/开发者选项，默认折叠，整行可点击展开）
                advancedSettingsCard
                
                // 4. 关于 & 恢复默认
                HStack(alignment: .center, spacing: 16) {
                    Image(systemName: "sportscourt.fill")
                        .font(.system(size: 26))
                        .foregroundColor(.brandOrange)
                        .frame(width: 44, height: 44)
                        .background(Color.brandOrange.opacity(0.12))
                        .cornerRadius(12)
                    
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(localization.t("settings_app_title"))
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.white)
                            Text(localization.t("settings_version", DistributionChannel.appVersion))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.08))
                                .cornerRadius(4)
                        }
                        Text(localization.t("settings_app_desc"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    
                    Spacer()
                    
                    Button(action: {
                        NotificationCenter.default.post(name: .replayDashboardTour, object: nil)
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.brandOrange)
                            Text(localization.t("settings_replay_tour"))
                        }
                    }
                    .buttonStyle(.app(.tinted, size: .regular))
                    
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            settings.resetToDefaults()
                        }
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 12, weight: .semibold))
                            Text(localization.t("settings_reset"))
                        }
                    }
                    .buttonStyle(.app(.secondary, size: .regular))
                }
                .padding(18)
                .background(Color.white.opacity(0.03))
                .cornerRadius(16)
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                )
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 36)
        }
        .background(Color.clear)
    }
    
    // MARK: - 高级设置（整行可点击展开/收起）

    private var advancedSettingsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showAdvancedOptions.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.secondary)
                        .rotationEffect(.degrees(showAdvancedOptions ? 90 : 0))
                        .frame(width: 14)
                    Image(systemName: "gearshape.2.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.secondary)
                    Text(localization.t("settings_section_advanced"))
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundColor(.white.opacity(0.88))
                    Spacer()
                    Text(localization.t("settings_section_advanced_hint"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.desktopHover)

            if showAdvancedOptions {
                VStack(alignment: .leading, spacing: 14) {
                    Divider()
                        .background(Color.white.opacity(0.08))

                    // 球跟踪器：影响轨迹连续性与穿框判定的稳定性
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            Text(localization.t("settings_ball_tracker"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.white.opacity(0.85))

                            Spacer()

                            Picker("", selection: $settings.ballTracker) {
                                Text(localization.t("settings_ball_tracker_legacy")).tag("legacy")
                                Text("ByteTrack").tag("byteTrack")
                                Text("OC-SORT").tag("ocSort")
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(maxWidth: 300)
                        }

                        ballTrackerDescription
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Divider()
                        .background(Color.white.opacity(0.08))

                    // 是否保留阶段 2 证据不足的「待确认」片段（默认关闭，只出确认进球）
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 12) {
                            Text(localization.t("settings_emit_ambiguous"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.white.opacity(0.85))
                            Spacer()
                            Toggle("", isOn: $settings.emitAmbiguousGoals)
                                .toggleStyle(.switch)
                                .tint(.brandOrange)
                                .labelsHidden()
                        }
                        Text(localization.t("settings_emit_ambiguous_desc"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Divider()
                        .background(Color.white.opacity(0.08))

                    // 篮网正下方像素复核：用于把待确认事件升级为进球，不再过滤已确认进球
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 12) {
                            Text(localization.t("settings_net_motion_verify"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.white.opacity(0.85))
                            Spacer()
                            Toggle("", isOn: $settings.netMotionVerification)
                                .toggleStyle(.switch)
                                .tint(.brandOrange)
                                .labelsHidden()
                        }
                        Text(localization.t("settings_net_motion_verify_desc"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Divider()
                        .background(Color.white.opacity(0.08))

                    sliderRow(
                        icon: "circle.dashed",
                        iconColor: .brandOrange,
                        title: localization.t("settings_conf_rim"),
                        valueText: String(format: "%.2f", settings.confRim),
                        value: $settings.confRim,
                        range: 0.1...0.9,
                        step: 0.05,
                        tint: .brandOrange,
                        minLabel: "0.10",
                        maxLabel: "0.90"
                    )

                    sliderRow(
                        icon: "basketball.fill",
                        iconColor: .brandOrange,
                        title: localization.t("settings_conf_ball"),
                        valueText: String(format: "%.2f", settings.confBall),
                        value: $settings.confBall,
                        range: 0.1...0.9,
                        step: 0.05,
                        tint: .brandOrange,
                        minLabel: "0.10",
                        maxLabel: "0.90"
                    )

                    confReferenceCard

                    Divider()
                        .background(Color.white.opacity(0.08))

                    toggleRow(
                        icon: "folder.fill.badge.plus",
                        iconColor: .neonGreen,
                        title: localization.t("settings_group_by_session"),
                        subtitle: localization.t("settings_group_by_session_desc"),
                        isOn: $settings.clipGroupBySession,
                        tint: .neonGreen
                    )

                    toggleRow(
                        icon: "text.badge.plus",
                        iconColor: .neonGreen,
                        title: localization.t("settings_include_timestamp"),
                        subtitle: localization.t("settings_include_timestamp_desc"),
                        isOn: $settings.clipFilenameIncludeTimestamp,
                        tint: .neonGreen
                    )

                    Divider()
                        .background(Color.white.opacity(0.08))

                    HStack {
                        Label {
                            Text(localization.t("settings_max_concurrent"))
                                .font(.system(size: 13))
                                .foregroundColor(.white.opacity(0.85))
                        } icon: {
                            Image(systemName: "bolt.fill")
                                .foregroundColor(.neonPurple)
                        }
                        Spacer()
                        Text("\(settings.clipMaxConcurrent)")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white)
                        Stepper("", value: $settings.clipMaxConcurrent, in: 1...8)
                            .labelsHidden()
                    }

                    HStack {
                        Label {
                            Text(localization.t("settings_export_timeout"))
                                .font(.system(size: 13))
                                .foregroundColor(.white.opacity(0.85))
                        } icon: {
                            Image(systemName: "timer")
                                .foregroundColor(.neonBlue)
                        }
                        Spacer()
                        Text(localization.t("settings_unit_seconds", Int(settings.clipExportTimeout)))
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white)
                        Stepper("", value: $settings.clipExportTimeout, in: 30...300, step: 30)
                            .labelsHidden()
                    }

                    Divider()
                        .background(Color.white.opacity(0.08))

                    toggleRow(
                        icon: "ladybug.fill",
                        iconColor: .neonPurple,
                        title: localization.t("settings_debug_mode"),
                        subtitle: localization.t("settings_debug_mode_desc"),
                        isOn: $settings.debugMode,
                        tint: .neonPurple
                    )
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        }
        .background(Color.black.opacity(0.28))
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - AI 服务商与密钥（独立配置：一个厂家一份 Key，全 App 通用）

    @State private var revealOpenAIKey = false

    private var configuredProviderBadge: String {
        var names: [String] = []
        if !settings.effectiveGoalDecisionGeminiAPIKey.isEmpty { names.append("Gemini") }
        if !settings.effectiveGoalDecisionOpenAIAPIKey.isEmpty { names.append(localization.t("settings_provider_openai_compat")) }
        return names.isEmpty
            ? localization.t("settings_provider_none")
            : localization.t("settings_provider_configured", arguments: [names.joined(separator: " / ")])
    }

    private var aiProvidersSettingsCard: some View {
        settingsCard(
            icon: "key.fill",
            iconColor: .neonBlue,
            title: localization.t("settings_ai_providers_title"),
            badge: configuredProviderBadge
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Text(localization.t("settings_ai_providers_desc"))
                    .font(.caption)
                    .foregroundColor(.secondary)

                // Google Gemini
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(settings.effectiveGoalDecisionGeminiAPIKey.isEmpty ? Color.white.opacity(0.25) : Color.neonGreen)
                            .frame(width: 7, height: 7)
                        Text("Google Gemini")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                        Text(localization.t("settings_gemini_desc"))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    HStack(spacing: 8) {
                        Group {
                            if revealDecisionKey {
                                TextField("Gemini API Key", text: $settings.geminiAPIKey)
                            } else {
                                SecureField("Gemini API Key", text: $settings.geminiAPIKey)
                            }
                        }
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))

                        Button {
                            revealDecisionKey.toggle()
                        } label: {
                            Image(systemName: revealDecisionKey ? "eye.slash" : "eye")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)
                    }
                    TextField(localization.t("settings_gemini_base_url_placeholder"), text: $settings.geminiBaseURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                }

                Divider().background(Color.white.opacity(0.08))

                // OpenAI 兼容
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(settings.effectiveGoalDecisionOpenAIAPIKey.isEmpty ? Color.white.opacity(0.25) : Color.neonGreen)
                            .frame(width: 7, height: 7)
                        Text(localization.t("settings_openai_compat_title"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                        Text(localization.t("settings_openai_compat_desc"))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    HStack(spacing: 8) {
                        Group {
                            if revealOpenAIKey {
                                TextField(localization.t("settings_openai_compat_key_placeholder"), text: $settings.openAIAPIKey)
                            } else {
                                SecureField(localization.t("settings_openai_compat_key_placeholder"), text: $settings.openAIAPIKey)
                            }
                        }
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))

                        Button {
                            revealOpenAIKey.toggle()
                        } label: {
                            Image(systemName: revealOpenAIKey ? "eye.slash" : "eye")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)
                    }
                    TextField(localization.t("settings_openai_base_url_placeholder"), text: $settings.openAIBaseURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    // MARK: - 进球检测引擎（只选模式、策略与参数，密钥统一来自上方）

    private var activeGoalDecisionKeyBinding: Binding<String> {
        settings.goalDecisionStrategy == "openai_compatible"
            ? $settings.openAIAPIKey
            : $settings.geminiAPIKey
    }

    private var activeGoalDecisionProviderName: String {
        settings.goalDecisionStrategy == "openai_compatible" ? localization.t("settings_provider_openai_compat") : "Google Gemini"
    }

    private var activeGoalDecisionModelBinding: Binding<String> {
        settings.goalDecisionStrategy == "openai_compatible"
            ? $settings.goalDecisionOpenAIModel
            : $settings.goalDecisionGeminiModel
    }

    private var activeGoalDecisionEndpointBinding: Binding<String> {
        settings.goalDecisionStrategy == "openai_compatible"
            ? $settings.openAIBaseURL
            : $settings.goalDecisionGeminiEndpoint
    }

    private var activeGoalDecisionKeyConfigured: Bool {
        if settings.goalDecisionStrategy == "openai_compatible" {
            return !settings.effectiveGoalDecisionOpenAIAPIKey.isEmpty
        }
        return !settings.effectiveGoalDecisionGeminiAPIKey.isEmpty
    }

    private var goalDecisionSettingsCard: some View {
        settingsCard(
            icon: "wand.and.stars",
            iconColor: .brandOrange,
            title: localization.t("settings_goal_engine_title"),
            badge: settings.goalDecisionSummaryLabel
        ) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(localization.t("settings_goal_engine_desc"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Picker("", selection: $settings.goalDetectionMode) {
                        Text(localization.t("settings_goal_engine_local")).tag("local")
                        Text(localization.t("settings_goal_engine_ai")).tag("ai_decision")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                if settings.isAIDecisionMode {
                    Divider().background(Color.white.opacity(0.08))

                    VStack(alignment: .leading, spacing: 6) {
                        Text(localization.t("settings_goal_strategy_desc"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Picker("", selection: $settings.goalDecisionStrategy) {
                            Text(localization.t("settings_goal_strategy_gemini_video")).tag("gemini-decision-2")
                            Text(localization.t("settings_goal_strategy_openai_vlm")).tag("openai_compatible")
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }

                    // 密钥状态指示（不在业务卡片重复填 Key）
                    HStack(spacing: 6) {
                        Image(systemName: activeGoalDecisionKeyConfigured ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(activeGoalDecisionKeyConfigured ? .neonGreen : .brandOrange)
                        Text(
                            activeGoalDecisionKeyConfigured
                                ? localization.t("settings_goal_key_bound", arguments: [activeGoalDecisionProviderName])
                                : localization.t("settings_goal_key_missing", arguments: [activeGoalDecisionProviderName])
                        )
                        .font(.caption)
                        .foregroundColor(activeGoalDecisionKeyConfigured ? .secondary : .brandOrange)
                    }

                    // 模型名（Decision 2 的专用 Endpoint 仅高级代理需要，默认自动使用）
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(localization.t("settings_goal_model_name"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white.opacity(0.85))
                            TextField(localization.t("settings_goal_model_name"), text: activeGoalDecisionModelBinding)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                        }
                        .frame(maxWidth: 260)

                        if settings.goalDecisionStrategy == "gemini-decision-2" {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(localization.t("settings_goal_decision_endpoint"))
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(.white.opacity(0.85))
                                TextField("https://generativelanguage.googleapis.com/v1beta/decisions", text: $settings.goalDecisionGeminiEndpoint)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11, design: .monospaced))
                            }
                        }
                    }

                    // 确认阈值滑块
                    sliderRow(
                        icon: "checkmark.seal.fill",
                        iconColor: .brandOrange,
                        title: localization.t("settings_goal_confirm_threshold"),
                        valueText: String(format: "%.2f", settings.goalDecisionConfirmThreshold),
                        value: $settings.goalDecisionConfirmThreshold,
                        range: 0.50...0.98,
                        step: 0.01,
                        tint: .brandOrange,
                        minLabel: "0.50",
                        maxLabel: "0.98"
                    )

                    // 并发数
                    HStack {
                        Label {
                            Text(localization.t("settings_goal_concurrency"))
                                .font(.system(size: 13))
                                .foregroundColor(.white.opacity(0.85))
                        } icon: {
                            Image(systemName: "arrow.triangle.branch")
                                .foregroundColor(.neonBlue)
                        }
                        Spacer()
                        Text("\(settings.goalDecisionConcurrency)")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white)
                        Stepper("", value: $settings.goalDecisionConcurrency, in: 1...8)
                            .labelsHidden()
                    }

                    if !activeGoalDecisionKeyConfigured {
                        EmptyView()
                    }

                    Text(localization.t("settings_goal_ai_note"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(localization.t("settings_goal_local_note"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    // MARK: - 进球人识别与分组引擎设置（纯本地 / Gemini / OpenAI 兼容一键切换）

    private var activeLocalStrategyLabel: String {
        switch settings.activeLocalShooterStrategy {
        case .standard: return localization.t("settings_shooter_strategy_standard")
        case .maskDebackground: return localization.t("settings_shooter_strategy_mask")
        case .clipMaskTracking: return localization.t("settings_shooter_strategy_clip_mask")
        case .teamUniform: return localization.t("settings_shooter_strategy_team")
        case .fullGameTracking: return localization.t("settings_shooter_strategy_full_game")
        }
    }

    private var activeLocalStrategyDescription: String {
        switch settings.activeLocalShooterStrategy {
        case .standard:
            return localization.t("settings_shooter_strategy_standard_desc")
        case .maskDebackground:
            return localization.t("settings_shooter_strategy_mask_desc")
        case .clipMaskTracking:
            return localization.t("settings_shooter_strategy_clip_mask_desc")
        case .teamUniform:
            return localization.t("settings_shooter_strategy_team_desc")
        case .fullGameTracking:
            return localization.t("settings_shooter_strategy_full_game_desc")
        }
    }

    private var activeEngineBadge: String {
        switch settings.shooterEngine {
        case "gemini": return "Gemini: \(settings.geminiModel)"
        case "openai_compatible": return localization.t("settings_shooter_badge_openai", arguments: [settings.openAIModel])
        default: return localization.t("settings_shooter_badge_local", arguments: [activeLocalStrategyLabel])
        }
    }

    private var activeAPIKeyBinding: Binding<String> {
        settings.shooterEngine == "openai_compatible" ? $settings.openAIAPIKey : $settings.geminiAPIKey
    }

    private var activeModelBinding: Binding<String> {
        settings.shooterEngine == "openai_compatible" ? $settings.openAIModel : $settings.geminiModel
    }

    private var activeBaseURLBinding: Binding<String> {
        settings.shooterEngine == "openai_compatible" ? $settings.openAIBaseURL : $settings.geminiBaseURL
    }

    private var currentActiveAPIKey: String {
        (settings.shooterEngine == "openai_compatible" ? settings.openAIAPIKey : settings.geminiAPIKey)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var geminiSettingsCard: some View {
        settingsCard(
            icon: "sparkles",
            iconColor: .brandOrange,
            title: localization.t("settings_shooter_title"),
            badge: activeEngineBadge
        ) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(localization.t("settings_shooter_desc"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Picker("", selection: $settings.shooterEngine) {
                        Text(localization.t("settings_shooter_engine_builtin")).tag("builtIn")
                        Text(localization.t("settings_shooter_engine_gemini")).tag("gemini")
                        Text(localization.t("settings_shooter_engine_openai")).tag("openai_compatible")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: settings.shooterEngine) { _, newValue in
                        settings.geminiEnabled = (newValue != "builtIn")
                        geminiTestResult = nil
                    }
                }

                if settings.shooterEngine == "builtIn" {
                    Divider().background(Color.white.opacity(0.08))

                    VStack(alignment: .leading, spacing: 8) {
                        Text(localization.t("settings_shooter_local_policy_desc"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Picker("", selection: $settings.localShooterStrategy) {
                            Text(localization.t("settings_shooter_strategy_mask")).tag(LocalShooterStrategy.maskDebackground.rawValue)
                            Text(localization.t("settings_shooter_strategy_clip_mask")).tag(LocalShooterStrategy.clipMaskTracking.rawValue)
                            Text(localization.t("settings_shooter_strategy_team")).tag(LocalShooterStrategy.teamUniform.rawValue)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()

                        Text(activeLocalStrategyDescription)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Divider().background(Color.white.opacity(0.08))

                    if settings.shooterEngine == "openai_compatible" {
                        Text(localization.t("settings_shooter_openai_note"))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(settings.shooterEngine == "gemini" ? "Gemini API Key" : "API Key")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        HStack(spacing: 8) {
                            Group {
                                if revealGeminiKey {
                                    TextField(
                                        settings.shooterEngine == "gemini" ? "AIza..." : "sk-...",
                                        text: activeAPIKeyBinding
                                    )
                                } else {
                                    SecureField(
                                        settings.shooterEngine == "gemini" ? "AIza..." : "sk-...",
                                        text: activeAPIKeyBinding
                                    )
                                }
                            }
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))

                            Button(action: { revealGeminiKey.toggle() }) {
                                Image(systemName: revealGeminiKey ? "eye.slash" : "eye")
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                                    .frame(width: 28, height: 26)
                                    .background(Color.white.opacity(0.07))
                                    .cornerRadius(6)
                            }
                            .buttonStyle(.desktopHover)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(localization.t("settings_shooter_model_picker"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                        HStack(spacing: 6) {
                            Picker("", selection: activeModelBinding) {
                                ForEach(mergedModelOptions, id: \.self) { modelId in
                                    Text(modelDisplayLabel(modelId)).tag(modelId)
                                }
                            }
                            .labelsHidden()

                            Button(action: refreshGeminiModels) {
                                HStack(spacing: 4) {
                                    if isLoadingGeminiModels {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "arrow.clockwise")
                                            .font(.system(size: 11, weight: .semibold))
                                    }
                                    Text(isLoadingGeminiModels
                                         ? localization.t("settings_shooter_fetching_models")
                                         : localization.t("settings_shooter_fetch_models"))
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .foregroundColor(.white.opacity(0.85))
                                .padding(.horizontal, 8)
                                .frame(height: 24)
                                .background(Color.white.opacity(0.08))
                                .cornerRadius(6)
                            }
                            .buttonStyle(.desktopHover)
                            .disabled(isLoadingGeminiModels || currentActiveAPIKey.isEmpty)
                            .help(localization.t("settings_shooter_fetch_models_help"))
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("API Base URL")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        TextField(
                            settings.shooterEngine == "gemini"
                                ? "https://generativelanguage.googleapis.com"
                                : "https://api.openai.com/v1",
                            text: activeBaseURLBinding
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                    }

                    HStack(spacing: 10) {
                        Button(action: runGeminiConnectionTest) {
                            HStack(spacing: 6) {
                                if isTestingGemini {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "network")
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                Text(isTestingGemini
                                     ? localization.t("settings_shooter_testing_connection")
                                     : localization.t("settings_shooter_test_connection"))
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.brandOrange.opacity(0.85))
                            .cornerRadius(7)
                        }
                        .buttonStyle(.desktopHover)
                        .disabled(isTestingGemini || currentActiveAPIKey.isEmpty)

                        if let result = geminiTestResult {
                            Text(result.message)
                                .font(.caption)
                                .foregroundColor(result.ok ? .neonGreen : .brandRed)
                                .lineLimit(2)
                        }
                    }
                }
            }
        }
    }

    private var mergedModelOptions: [String] {
        var list = settings.shooterEngine == "openai_compatible" ? availableOpenAIModels : availableGeminiModels
        let current = activeModelBinding.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !current.isEmpty && !list.contains(current) {
            list.insert(current, at: 0)
        }
        return list
    }

    private func modelDisplayLabel(_ id: String) -> String {
        if id == "gemini-flash-latest" { return localization.t("settings_model_label_flash_latest") }
        if id == "gemini-3-flash-preview" { return localization.t("settings_model_label_3_flash") }
        if id == "gemini-3.1-flash-lite" { return localization.t("settings_model_label_3_1_flash_lite") }
        if id == "gemini-2.5-pro" { return localization.t("settings_model_label_2_5_pro") }
        return id
    }

    private func buildCurrentAIConfig() -> GeminiShooterConfig {
        if settings.shooterEngine == "openai_compatible" {
            return GeminiShooterConfig(
                provider: .openAICompatible,
                apiKey: settings.openAIAPIKey,
                model: settings.openAIModel,
                baseURL: settings.openAIBaseURL
            )
        }
        return GeminiShooterConfig(
            provider: .gemini,
            apiKey: settings.geminiAPIKey,
            model: settings.geminiModel,
            baseURL: settings.geminiBaseURL
        )
    }

    private func refreshGeminiModels() {
        isLoadingGeminiModels = true
        let cfg = buildCurrentAIConfig()
        Task {
            let res = await GeminiShooterResolver.fetchAvailableModels(config: cfg)
            await MainActor.run {
                isLoadingGeminiModels = false
                switch res {
                case .success(let models):
                    if !models.isEmpty {
                        if cfg.provider == .openAICompatible {
                            availableOpenAIModels = models
                            if !models.contains(settings.openAIModel), let first = models.first {
                                settings.openAIModel = first
                            }
                        } else {
                            availableGeminiModels = models
                            if !models.contains(settings.geminiModel), let first = models.first {
                                settings.geminiModel = first
                            }
                        }
                        geminiTestResult = (true, localization.t("settings_shooter_models_fetched", arguments: [models.count]))
                    } else {
                        geminiTestResult = (false, localization.t("settings_shooter_models_empty"))
                    }
                case .failure(let err):
                    geminiTestResult = (false, err.localizedDescription)
                }
            }
        }
    }

    private func runGeminiConnectionTest() {
        isTestingGemini = true
        geminiTestResult = nil
        let cfg = buildCurrentAIConfig()
        Task {
            let res = await GeminiShooterResolver.testConnection(config: cfg)
            await MainActor.run {
                isTestingGemini = false
                switch res {
                case .success(let msg):
                    geminiTestResult = (true, msg)
                case .failure(let err):
                    geminiTestResult = (false, err.localizedDescription)
                }
            }
        }
    }

    // MARK: - 归纳组件
    
    private var modeDescription: String {
        switch settings.detectionSensitivity {
        case "highRecall": return localization.t("settings_mode_balanced_desc")
        default: return localization.t("settings_mode_strict_desc")
        }
    }

    private var ballTrackerDescription: Text {
        let prefixKey: String
        let keywordKey: String
        let suffixKey: String
        switch settings.ballTracker {
        case "byteTrack":
            prefixKey = "settings_ball_tracker_bytetrack_prefix"
            keywordKey = "settings_ball_tracker_bytetrack_keyword"
            suffixKey = "settings_ball_tracker_bytetrack_suffix"
        case "ocSort":
            prefixKey = "settings_ball_tracker_ocsort_prefix"
            keywordKey = "settings_ball_tracker_ocsort_keyword"
            suffixKey = "settings_ball_tracker_ocsort_suffix"
        default:
            prefixKey = "settings_ball_tracker_legacy_prefix"
            keywordKey = "settings_ball_tracker_legacy_keyword"
            suffixKey = "settings_ball_tracker_legacy_suffix"
        }
        return Text(localization.t(prefixKey))
            .foregroundColor(.secondary)
            + Text(localization.t(keywordKey))
            .foregroundColor(.brandOrange)
            .fontWeight(.medium)
            + Text(localization.t(suffixKey))
            .foregroundColor(.secondary)
    }
    
    @ViewBuilder
    private func themeSwatchCard(for item: AppTheme) -> some View {
        let p = item.palette
        let isSelected = theme.currentTheme == item
        Button(action: { theme.select(item) }) {
            VStack(alignment: .leading, spacing: 8) {
                // 迷你界面色板预览
                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [p.darkBg, p.panelBg],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RadialGradient(
                                colors: [p.ambientGlow.opacity(0.32), .clear],
                                center: .bottomTrailing,
                                startRadius: 2,
                                endRadius: 56
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        )
                        .frame(height: 36)

                    HStack(spacing: 5) {
                        Circle()
                            .fill(p.accent)
                            .frame(width: 9, height: 9)
                        Capsule()
                            .fill(p.accentLight.opacity(0.85))
                            .frame(width: 24, height: 4)
                        Spacer()
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(p.accent)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 7)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(localization.t(item.titleKey))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(isSelected ? 0.98 : 0.85))
                        .lineLimit(1)
                    Text(localization.t(item.subtitleKey))
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? p.accent.opacity(0.12) : Color.white.opacity(0.03))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isSelected ? p.accent.opacity(0.8) : Color.white.opacity(0.09),
                        lineWidth: isSelected ? 1.4 : 1
                    )
            )
        }
        .buttonStyle(.desktopHover)
        .focusEffectDisabled()
    }

    private func settingsCard<Content: View>(
        icon: String,
        iconColor: Color,
        title: String,
        badge: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(iconColor)
                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                Spacer()
                if let badge = badge {
                    Text(badge)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(.brandOrange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.brandOrange.opacity(0.14))
                        .cornerRadius(6)
                }
            }
            
            content()
        }
        .padding(20)
        .background(Color.black.opacity(0.28))
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
    
    @ViewBuilder
    private func sliderRow(
        icon: String,
        iconColor: Color,
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        tint: Color,
        minLabel: String? = nil,
        maxLabel: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundColor(iconColor)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white.opacity(0.85))
                Spacer()
                Text(valueText)
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
            }
            Slider(value: value, in: range, step: step)
                .accentColor(tint)
            if minLabel != nil || maxLabel != nil {
                HStack {
                    Text(minLabel ?? "")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.secondary.opacity(0.75))
                    Spacer()
                    Text(maxLabel ?? "")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.secondary.opacity(0.75))
                }
            }
        }
    }

    private var confReferenceCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(localization.isChinese
                 ? "参数参考（可调 0.10 ~ 0.90，步进 0.05，默认 0.15）"
                 : "Reference (Range 0.10–0.90, step 0.05, default 0.15)")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white.opacity(0.8))

            confReferenceRow(
                badge: "0.15 ~ 0.30",
                color: .neonGreen,
                text: localization.isChinese
                    ? "推荐日常区间：兼顾远机位、逆光与高速出手模糊，不易漏检"
                    : "Recommended: handles distance, backlight & motion blur without misses"
            )
            confReferenceRow(
                badge: "0.35 ~ 0.50",
                color: .neonBlue,
                text: localization.isChinese
                    ? "画面清晰、近机位且误检偏多时，可适当调高"
                    : "Clear close-up footage with occasional false positives"
            )
            confReferenceRow(
                badge: "> 0.60",
                color: .brandRed,
                text: localization.isChinese
                    ? "一般不建议：高速飞行或遮挡时置信度常掉到 0.2~0.4，容易漏球"
                    : "Not recommended: fast shots or occlusion often drop to 0.2–0.4"
            )
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.035))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func confReferenceRow(badge: String, color: Color, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(badge)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(color)
                .frame(width: 72, alignment: .leading)
            Text(text)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    
    @ViewBuilder
    private func toggleRow(
        icon: String,
        iconColor: Color,
        title: String,
        subtitle: String,
        isOn: Binding<Bool>,
        tint: Color
    ) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundColor(iconColor)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .toggleStyle(SwitchToggleStyle(tint: tint))
    }
}

struct SettingsView_Previews: PreviewProvider {
    static var previews: some View {
        SettingsView()
            .environmentObject(LocalizationManager.shared)
    }
}
