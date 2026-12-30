import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const appRoot = path.resolve(__dirname, '..');
const repoRoot = path.resolve(appRoot, '../../..');

const enStringsPath = path.join(repoRoot, 'HighlightMoment/en.lproj/Localizable.strings');
const zhStringsPath = path.join(repoRoot, 'HighlightMoment/zh-Hans.lproj/Localizable.strings');

// Keys removed for ClipHoop V1 (all features free in V1 beta, 100% bundled offline, no BYOK / cloud API key / paywall)
const EXCLUDED_BYOK_KEYS = new Set([
  'settings_provider_openai_compat',
  'settings_provider_none',
  'settings_provider_configured',
  'settings_ai_providers_title',
  'settings_ai_providers_desc',
  'settings_gemini_desc',
  'settings_gemini_base_url_placeholder',
  'settings_openai_compat_title',
  'settings_openai_compat_desc',
  'settings_openai_compat_key_placeholder',
  'settings_openai_base_url_placeholder',
  'settings_goal_engine_title',
  'settings_goal_engine_desc',
  'settings_goal_engine_local',
  'settings_goal_engine_ai',
  'settings_goal_engine_ai_badge',
  'settings_goal_strategy_desc',
  'settings_goal_strategy_gemini_video',
  'settings_goal_strategy_openai_vlm',
  'settings_goal_key_bound',
  'settings_goal_key_missing',
  'settings_goal_model_name',
  'settings_goal_decision_endpoint',
  'settings_goal_confirm_threshold',
  'settings_goal_concurrency',
  'settings_goal_ai_note',
  'settings_goal_local_note',
  'settings_shooter_badge_openai',
  'settings_shooter_engine_gemini',
  'settings_shooter_engine_openai',
  'settings_shooter_openai_note',
  'settings_shooter_model_picker',
  'settings_shooter_fetch_models',
  'settings_shooter_fetching_models',
  'settings_shooter_fetch_models_help',
  'settings_shooter_test_connection',
  'settings_shooter_testing_connection',
  'settings_shooter_models_fetched',
  'settings_shooter_models_empty',
  'settings_model_label_flash_latest',
  'settings_model_label_3_flash',
  'settings_model_label_3_1_flash_lite',
  'settings_model_label_2_5_pro',
  'import_goal_engine_ai_short',
  'import_goal_ai_dynamic_hint',
  'import_goal_ai_fixed_hint',
  'import_goal_ai_missing_key',
]);

const KNOWN_NAMESPACES = [
  'nav',
  'dashboard',
  'timerange',
  'results',
  'settings',
  'import',
  'summary',
  'merge',
  'guide',
  'retrim',
  'update',
  'island',
  'library',
  'coach',
  'theme',
  'editor',
];

function parseStringsFile(filePath) {
  const raw = fs.readFileSync(filePath, 'utf8');
  const entries = new Map();
  const regex = /^"([^"]+)"\s*=\s*"((?:\\.|[^"\\])*)";\s*$/gm;
  let match;
  while ((match = regex.exec(raw)) !== null) {
    const key = match[1];
    const value = match[2]
      .replace(/\\"/g, '"')
      .replace(/\\n/g, '\n')
      .replace(/\\\\/g, '\\');
    entries.set(key, value);
  }
  return entries;
}

function sanitizeBrandAndPlatform(key, value, locale) {
  let out = value
    .replace(/HighlightMoment AI/g, 'ClipHoop')
    .replace(/Highlight Moment/g, 'ClipHoop')
    .replace(/HighlightMoment/g, 'ClipHoop');

  if (locale === 'en') {
    out = out
      .replace(
        '100% On-Device Apple Silicon Inference — Footage Never Leaves Your Mac',
        '100% On-Device Local Inference — Footage Never Leaves Your Device'
      )
      .replace('Reveal in Finder', 'Show in Folder')
      .replace(' (100% offline, no API cost)', ' (100% offline on-device)')
      .replace('⌘⌫', 'Del')
      .replace('⌘Z', 'Ctrl+Z');
  } else {
    out = out
      .replace(
        '100% Apple 芯片本地离线识别，视频绝不上传云端',
        '100% 本地端侧离线识别，视频绝不上传云端'
      )
      .replace('在 Finder 中显示', '在文件夹中显示')
      .replace('（纯端侧离线运行，零 API 费用）', '（纯端侧离线运行，内置模型开箱即用）')
      .replace('⌘⌫', 'Del')
      .replace('⌘Z', 'Ctrl+Z');
  }

  if (key === 'settings_app_title') {
    return 'ClipHoop';
  }
  return out;
}

function splitNamespace(flatKey) {
  for (const ns of KNOWN_NAMESPACES) {
    const prefix = `${ns}_`;
    if (flatKey.startsWith(prefix)) {
      return [ns, flatKey.slice(prefix.length)];
    }
  }
  return ['common', flatKey];
}

// ClipHoop V1 additions (dual-end Windows + Android, iOS V3 mobile swipe review, free beta)
const EXTRA_EN = {
  beta: {
    badge: 'V1 Free Beta',
    banner_title: 'V1 Public Beta — All Features Unlocked',
    banner_desc: 'All detection, player grouping, and 9:16 export features run locally with bundled models — completely free during V1.',
    bundled_models_title: 'Bundled Offline Models',
    bundled_models_ready: 'Included in installer · No cloud download required',
    updater_title: 'Desktop Auto-Update',
    updater_desc: 'Windows NSIS updates are delivered via ClipHoop signed releases.',
  },
  desktop: {
    sessions_rail_title: 'Sessions',
    new_import_cta: 'Import Game',
    search_sessions_placeholder: 'Search sessions...',
    workspace_import: 'Import Wizard',
    workspace_analysis: 'Live Analysis',
    workspace_review: 'Review Desk',
    workspace_export: 'Export Studio',
    workspace_settings: 'Settings',
    player_sidebar_title: 'Player Grouping',
    latest_clips_strip: 'Latest Clips',
    preview_placeholder_title: 'Interactive Highlight Preview',
    preview_placeholder_sub: 'Mock player active in browser preview · Native decoder ready for cliphoop-core',
    camera_mode_title: 'Camera Mode',
    manual_rim_canvas_title: 'Interactive Hoop Box Canvas',
    manual_rim_drag_hint: 'Drag directly on the court frame to mark the hoop',
    export_panel_title: 'Export Highlights',
    export_scope_label: 'Export Scope',
    export_per_goal_desc: 'Export each confirmed make as an individual MP4 file.',
    export_full_game_desc: 'Merge all confirmed makes into a chronological full-game reel.',
    export_by_player_desc: 'Generate a dedicated highlight reel for each grouped player.',
    viewport_preview_label: 'Preview Mode',
    viewport_auto: 'Auto',
    viewport_desktop: 'Desktop',
    viewport_mobile: 'Mobile',
  },
  mobile: {
    splash_tagline: 'On-device basketball highlight studio',
    splash_enter: 'Enter ClipHoop',
    tab_home: 'Home',
    tab_me: 'Me',
    home_search_placeholder: 'Search games or courts...',
    home_import_cta: 'Import Game',
    home_empty_search: 'No matching sessions found',
    home_sessions_count: '%d Sessions',
    back: 'Back',
    swipe_hint: 'Swipe up or down to switch shots',
    action_drop: 'Drop',
    action_share: 'Share',
    action_save: 'Save',
    dropped_auto_next: 'Clip excluded · Moved to next shot',
    shared_toast: 'Ready to share clip',
    saved_toast: 'Saved to device gallery',
    all_reviewed_title: 'All shots reviewed',
    all_reviewed_desc: 'Tap Restore or head back to Sessions to export.',
    me_title: 'Me',
    me_beta_status: 'V1 Free Public Beta · All features unlocked',
    me_engine_offline: 'Bundled Local Engine · Zero Cloud Upload',
    me_detection_section: 'Detection & Clipping',
    me_language_section: 'Language',
    me_about_section: 'About ClipHoop',
  },
};

const EXTRA_ZH = {
  beta: {
    badge: 'V1 免费公测',
    banner_title: 'V1 全功能免费公测',
    banner_desc: '进球检测、球员分组与原比例 / 9:16 导出全部内置离线模型运行，V1 公测期间全功能免费开放。',
    bundled_models_title: '全内置离线模型',
    bundled_models_ready: '已随安装包内置 · 首次启动无需联网下载模型',
    updater_title: '桌面自动更新',
    updater_desc: 'Windows NSIS 安装包已预留官方签名更新通道。',
  },
  desktop: {
    sessions_rail_title: '比赛场次',
    new_import_cta: '导入比赛',
    search_sessions_placeholder: '搜索场次...',
    workspace_import: '导入向导',
    workspace_analysis: '实时分析',
    workspace_review: '审核台',
    workspace_export: '导出面板',
    workspace_settings: '设置',
    player_sidebar_title: '球员分组',
    latest_clips_strip: '最新片段',
    preview_placeholder_title: '高光片段预览播放器',
    preview_placeholder_sub: '浏览器预览使用交互占位播放器 · 原生解码待合入 cliphoop-core',
    camera_mode_title: '机位模式',
    manual_rim_canvas_title: '手动标筐画布',
    manual_rim_drag_hint: '在球场预览帧上按住拖拽即可框选篮筐坐标',
    export_panel_title: '导出精彩集锦',
    export_scope_label: '导出范围',
    export_per_goal_desc: '将每个确认进球分别导出为独立的单条 MP4 文件。',
    export_full_game_desc: '将本场所有确认进球按时间顺序合并为整场集锦。',
    export_by_player_desc: '按球员分组为每位进球人分别生成个人高光集锦。',
    viewport_preview_label: '预览视图',
    viewport_auto: '自适应',
    viewport_desktop: '桌面端',
    viewport_mobile: '移动端',
  },
  mobile: {
    splash_tagline: '本地离线篮球高光剪辑工作台',
    splash_enter: '进入 ClipHoop',
    tab_home: '首页',
    tab_me: '我的',
    home_search_placeholder: '搜索场次或球馆...',
    home_import_cta: '导入比赛',
    home_empty_search: '未找到匹配的场次',
    home_sessions_count: '共 %d 场',
    back: '返回',
    swipe_hint: '上下滑动快速切球审片',
    action_drop: '剔除',
    action_share: '转发',
    action_save: '保存',
    dropped_auto_next: '已剔除该球 · 自动切换下一条',
    shared_toast: '已调起系统转发面板',
    saved_toast: '已保存到本地相册',
    all_reviewed_title: '本场片段已全部审完',
    all_reviewed_desc: '可点击撤销恢复，或返回首页导出集锦。',
    me_title: '我的',
    me_beta_status: 'V1 全功能免费公测 · 离线开箱即用',
    me_engine_offline: '内置本地检测引擎 · 视频绝不上传云端',
    me_detection_section: '检测与切片参数',
    me_language_section: '界面语言',
    me_about_section: '关于 ClipHoop',
  },
};

function buildLocaleJson(entries, extras, locale) {
  const result = {};
  for (const [flatKey, rawValue] of entries.entries()) {
    if (EXCLUDED_BYOK_KEYS.has(flatKey)) {
      continue;
    }
    const [ns, leaf] = splitNamespace(flatKey);
    if (!result[ns]) {
      result[ns] = {};
    }
    result[ns][leaf] = sanitizeBrandAndPlatform(flatKey, rawValue, locale);
  }

  for (const [ns, obj] of Object.entries(extras)) {
    result[ns] = { ...(result[ns] ?? {}), ...obj };
  }

  return result;
}

const enEntries = parseStringsFile(enStringsPath);
const zhEntries = parseStringsFile(zhStringsPath);

if (enEntries.size !== zhEntries.size) {
  throw new Error(`Key count mismatch in source .strings: en=${enEntries.size}, zh=${zhEntries.size}`);
}

const enJson = buildLocaleJson(enEntries, EXTRA_EN, 'en');
const zhJson = buildLocaleJson(zhEntries, EXTRA_ZH, 'zh-CN');

const outDir = path.join(appRoot, 'src/i18n/locales');
fs.mkdirSync(outDir, { recursive: true });
fs.writeFileSync(path.join(outDir, 'en.json'), `${JSON.stringify(enJson, null, 2)}\n`, 'utf8');
fs.writeFileSync(path.join(outDir, 'zh-CN.json'), `${JSON.stringify(zhJson, null, 2)}\n`, 'utf8');

function countLeaves(obj) {
  let count = 0;
  for (const val of Object.values(obj)) {
    if (typeof val === 'string') count += 1;
    else if (val && typeof val === 'object') count += countLeaves(val);
  }
  return count;
}

console.log(
  JSON.stringify(
    {
      sourceStringsCount: enEntries.size,
      excludedByokKeys: EXCLUDED_BYOK_KEYS.size,
      enTotalKeys: countLeaves(enJson),
      zhTotalKeys: countLeaves(zhJson),
      namespaces: Object.keys(enJson),
    },
    null,
    2
  )
);
