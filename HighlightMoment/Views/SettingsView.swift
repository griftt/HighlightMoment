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
                                Text("机位模式")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(.white.opacity(0.85))

                                Spacer()

                                Picker("", selection: $settings.cameraMode) {
                                    Text("固定机位").tag(CameraMode.fixed.rawValue)
                                    Text("动态机位").tag(CameraMode.dynamic.rawValue)
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .frame(maxWidth: 220)
                            }

                            Text(
                                settings.cameraMode == CameraMode.dynamic.rawValue
                                    ? "检测阶段每帧识别篮筐（hoop 原生篮网分区优先，无网时 rim 兜底），支持手持摇镜与切镜大范围跳变。"
                                    : "开局校准（hoop 优先 / rim 兜底）后锁定篮筐，检测阶段仅追踪篮球并每 60s 静默微调一次；适合三脚架固定机位。"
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
                            Text(localization.t("settings_version", UpdateChecker.shared.currentVersion))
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
                            Text("保留待确认进球片段")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.white.opacity(0.85))
                            Spacer()
                            Toggle("", isOn: $settings.emitAmbiguousGoals)
                                .toggleStyle(.switch)
                                .tint(.brandOrange)
                                .labelsHidden()
                        }
                        Text("默认关闭，只导出穿网确认的进球；开启后若球进筐后被遮挡丢球，也会生成待确认片段供人工筛选。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Divider()
                        .background(Color.white.opacity(0.08))

                    // 篮网正下方像素复核：用于把待确认事件升级为进球，不再过滤已确认进球
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 12) {
                            Text("篮网像素复核（升级待确认进球）")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.white.opacity(0.85))
                            Spacer()
                            Toggle("", isOn: $settings.netMotionVerification)
                                .toggleStyle(.switch)
                                .tint(.brandOrange)
                                .labelsHidden()
                        }
                        Text("进球确认后再观察篮筐正下方 0.9 秒：过筐丢球但篮网明显摆动的待确认项会自动升级为确认进球。默认关闭，每个进球晚约 0.9 秒生成片段；机位过远或篮网与背景颜色接近时建议保持关闭。开启后也不会丢弃已确认的进球。")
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
        if !settings.effectiveGoalDecisionOpenAIAPIKey.isEmpty { names.append("OpenAI 兼容") }
        return names.isEmpty ? "未配置" : "已配置：\(names.joined(separator: " / "))"
    }

    private var aiProvidersSettingsCard: some View {
        settingsCard(
            icon: "key.fill",
            iconColor: .neonBlue,
            title: "AI 服务商与密钥",
            badge: configuredProviderBadge
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Text("每个厂家只需配置一次 Key，下方「进球检测」与「进球人识别与分组」自动共用。")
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
                        Text("支持 Decision 2 视频判球 / Flash 分组")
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
                    TextField("Base URL（默认 https://generativelanguage.googleapis.com）", text: $settings.geminiBaseURL)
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
                        Text("OpenAI 兼容接口")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                        Text("GPT-4o / Qwen-VL / 豆包 / 硅基流动 / 自建网关")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    HStack(spacing: 8) {
                        Group {
                            if revealOpenAIKey {
                                TextField("OpenAI 兼容 API Key", text: $settings.openAIAPIKey)
                            } else {
                                SecureField("OpenAI 兼容 API Key", text: $settings.openAIAPIKey)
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
                    TextField("Base URL（默认 https://api.openai.com/v1）", text: $settings.openAIBaseURL)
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
        settings.goalDecisionStrategy == "openai_compatible" ? "OpenAI 兼容" : "Google Gemini"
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
            title: "进球检测引擎",
            badge: settings.goalDecisionSummaryLabel
        ) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("在原有本地穿框算法与 AI 决策模型（复刻 CLI 流程）之间一键切换")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Picker("", selection: $settings.goalDetectionMode) {
                        Text("本地算法").tag("local")
                        Text("AI 决策（推荐远景）").tag("ai_decision")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                if settings.isAIDecisionMode {
                    Divider().background(Color.white.opacity(0.08))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("模型策略（开放接口，可按支持能力自动准备素材）")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Picker("", selection: $settings.goalDecisionStrategy) {
                            Text("Gemini Decision 2（视频）").tag("gemini-decision-2")
                            Text("OpenAI 兼容 VLM（拼图）").tag("openai_compatible")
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
                                ? "已绑定上方「AI 服务商与密钥」中的 \(activeGoalDecisionProviderName) 密钥"
                                : "尚未配置 \(activeGoalDecisionProviderName) 密钥，请先在上方「AI 服务商与密钥」填写。"
                        )
                        .font(.caption)
                        .foregroundColor(activeGoalDecisionKeyConfigured ? .secondary : .brandOrange)
                    }

                    // 模型名（Decision 2 的专用 Endpoint 仅高级代理需要，默认自动使用）
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("模型名称")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white.opacity(0.85))
                            TextField("模型名称", text: activeGoalDecisionModelBinding)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                        }
                        .frame(maxWidth: 260)

                        if settings.goalDecisionStrategy == "gemini-decision-2" {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Decision 接口地址（可选反代）")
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
                        title: "确认进球阈值",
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
                            Text("并发请求数")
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

                    Text("说明：篮筐定位继续复用系统校准；远景小篮筐（宽 < 6%）自动裁剪放大为 720×720 并 2.0× 慢放静音，近景保持 1080p 1.5× 慢放静音。仅上传几秒局部无声送审素材，不上传完整录像或现场原声；仅确认进球会导出，存疑与拒绝项自动隐藏。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("默认使用本地双阶段穿框状态机离线运行，零上传、零费用；远景正面机位或复杂场地推荐切换到「AI 决策」。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    // MARK: - 进球人识别与分组引擎设置（纯本地 / Gemini / OpenAI 兼容一键切换）

    private var activeLocalStrategyLabel: String {
        switch settings.activeLocalShooterStrategy {
        case .standard: return "标准模式"
        case .maskDebackground: return "人体分割"
        case .clipMaskTracking: return "掩码追踪"
        case .teamUniform: return "队服模式"
        case .fullGameTracking: return "全场追踪"
        }
    }

    private var activeLocalStrategyDescription: String {
        switch settings.activeLocalShooterStrategy {
        case .standard:
            return "基于局部姿态定位与 OSNet + Vision 双骨干融合特征聚类，识别速度最快，适合日常野球等球员着装差异明显的场景。"
        case .maskDebackground:
            return "默认推荐。通过端侧人体实例分割精准去除球场背景与邻近防守干扰，再提取双骨干融合特征，适合贴身防守或背景复杂的画面。"
        case .clipMaskTracking:
            return "在出手窗口内结合人体掩码纯度过滤遮挡与重影帧，提升多人篮下对抗时的出手人锁定与特征稳定性。"
        case .teamUniform:
            return "只按队服明暗把进球片段分成浅色队 / 深色队两组，不区分个人，适合需要先按阵营整理素材的统一队服比赛。"
        case .fullGameTracking:
            return "基于原始整场视频执行 ByteTrack 连续人物追踪，并结合双骨干融合特征做断链重连，将每次进球直接绑定至连续轨迹 ID，适合统一队服且无号码的比赛录像（耗时略长）。"
        }
    }

    private var activeEngineBadge: String {
        switch settings.shooterEngine {
        case "gemini": return "Gemini: \(settings.geminiModel)"
        case "openai_compatible": return "OpenAI 兼容: \(settings.openAIModel)"
        default: return "纯本地 · \(activeLocalStrategyLabel)"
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
            title: "进球人识别与分组引擎",
            badge: activeEngineBadge
        ) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("点击切换识别引擎（找人与分组完全独立，不混合）")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Picker("", selection: $settings.shooterEngine) {
                        Text("本地内置算法").tag("builtIn")
                        Text("Gemini AI").tag("gemini")
                        Text("OpenAI 兼容").tag("openai_compatible")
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
                        Text("本地分组策略（纯端侧离线运行，零 API 费用）")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Picker("", selection: $settings.localShooterStrategy) {
                            Text("人体分割").tag(LocalShooterStrategy.maskDebackground.rawValue)
                            Text("掩码追踪").tag(LocalShooterStrategy.clipMaskTracking.rawValue)
                            Text("队服模式").tag(LocalShooterStrategy.teamUniform.rawValue)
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
                        Text("支持标准 OpenAI 兼容视觉接口（/v1/chat/completions），可接入 OpenAI、硅基流动、OpenRouter 或本地 Ollama 视觉模型。")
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
                        Text("模型（点击切换或拉取最新列表）")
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
                                    Text(isLoadingGeminiModels ? "获取中" : "获取模型")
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
                            .help("从接口拉取当前 Key 可用的模型列表")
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
                                Text(isTestingGemini ? "测试中..." : "测试连接")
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
        if id == "gemini-flash-latest" { return "gemini-flash-latest（推荐 · 自动最新）" }
        if id == "gemini-3-flash-preview" { return "gemini-3-flash-preview（高精度高性价比）" }
        if id == "gemini-3.1-flash-lite" { return "gemini-3.1-flash-lite（极速低成本）" }
        if id == "gemini-2.5-pro" { return "gemini-2.5-pro（高精度）" }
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
                        geminiTestResult = (true, "已获取 \(models.count) 个可用模型")
                    } else {
                        geminiTestResult = (false, "未返回可用模型")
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
