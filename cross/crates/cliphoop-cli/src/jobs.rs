use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};
use serde_json::Value;

pub const STATE_FILE_NAME: &str = "state.json";
pub const STATE_JS_NAME: &str = "progress-state.js";
pub const PROGRESS_HTML_NAME: &str = "progress.html";
pub const RESULT_FILE_NAME: &str = "result.json";
pub const LOG_FILE_NAME: &str = "analyze.log";
pub const MAX_EVENTS_IN_STATE: usize = 200;

/// Compact event item shown live inside `state.json` and `progress.html`.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProgressEventItem {
    pub index: usize,
    pub timestamp: f64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub start: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub end: Option<f64>,
    pub status: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub verdict: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub probability: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub outcome: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub clip: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub evidence: Option<Value>,
}

/// Optional AI decision live counters for `progress.html` and `state.json`.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProgressAiCounters {
    pub total: usize,
    pub confirmed: usize,
    pub review: usize,
    pub rejected: usize,
    pub fallback: usize,
    pub errors: usize,
}

/// Persistent job state written atomically to `<job-dir>/state.json` and `<job-dir>/progress-state.js`.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct JobState {
    pub schema_version: u32,
    pub job_dir: String,
    pub pid: Option<u32>,
    pub status: String,
    pub stage: String,
    pub stage_label: String,
    pub progress: f64,
    pub percent: u32,
    pub activity: String,
    pub video: String,
    pub mode: String,
    pub ai_decision: bool,
    #[serde(default)]
    pub ai_mode: String,
    pub frames_read: usize,
    pub frames_inferred: usize,
    pub made_count: usize,
    pub ambiguous_count: usize,
    pub events_count: usize,
    pub elapsed_seconds: f64,
    pub started_at_unix: u64,
    pub updated_at_unix: u64,
    pub state_path: String,
    pub log_path: String,
    pub progress_html: String,
    pub result_path: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ai_counters: Option<ProgressAiCounters>,
    #[serde(default)]
    pub events: Vec<ProgressEventItem>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

impl JobState {
    pub fn is_terminal(&self) -> bool {
        matches!(self.status.as_str(), "completed" | "failed" | "cancelled")
    }
}

pub fn stage_label_cn(stage: &str) -> &'static str {
    match stage {
        "starting" => "启动中",
        "opening" => "读取视频",
        "calibrating" => "校准篮筐",
        "detecting" => "端侧检测",
        "scanning" => "宽召回扫球",
        "cutting" => "切取复核片段",
        "evaluating" => "云端裁决",
        "reviewing" => "决策模型复核",
        "finalizing" => "保存结果",
        "completed" => "检测完成",
        "failed" => "检测失败",
        "cancelled" => "已取消",
        _ => "处理中",
    }
}

pub fn unix_now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

/// Atomically writes `bytes` to `path` via a unique sibling `.tmp` file + rename.
pub fn write_atomic(path: &Path, bytes: &[u8]) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)
                .map_err(|e| format!("failed to create dir {}: {e}", parent.display()))?;
        }
    }
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let tmp_name = format!(
        ".{}.{}.{}.tmp",
        path.file_name()
            .and_then(|s| s.to_str())
            .unwrap_or("state"),
        std::process::id(),
        nanos
    );
    let tmp_path = path.with_file_name(tmp_name);
    fs::write(&tmp_path, bytes)
        .map_err(|e| format!("failed to write temp file {}: {e}", tmp_path.display()))?;
    if let Err(err) = fs::rename(&tmp_path, path) {
        // On Windows, rename over an existing file can fail; fall back to remove + rename.
        let _ = fs::remove_file(path);
        fs::rename(&tmp_path, path).map_err(|e2| {
            let _ = fs::remove_file(&tmp_path);
            format!(
                "failed to replace {} ({err}; retry: {e2})",
                path.display()
            )
        })?;
    }
    Ok(())
}

const BRAND_LOGO_SVG: &str = include_str!("../../../apps/cliphoop-app/public/app-icon.svg");

pub fn brand_logo_data_uri() -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let bytes = BRAND_LOGO_SVG.as_bytes();
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4 + 26);
    out.push_str("data:image/svg+xml;base64,");
    let mut i = 0;
    while i < bytes.len() {
        let b0 = bytes[i] as u32;
        let b1 = if i + 1 < bytes.len() { bytes[i + 1] as u32 } else { 0 };
        let b2 = if i + 2 < bytes.len() { bytes[i + 2] as u32 } else { 0 };
        let n = (b0 << 16) | (b1 << 8) | b2;
        out.push(TABLE[((n >> 18) & 0x3f) as usize] as char);
        out.push(TABLE[((n >> 12) & 0x3f) as usize] as char);
        out.push(if i + 1 < bytes.len() { TABLE[((n >> 6) & 0x3f) as usize] as char } else { '=' });
        out.push(if i + 2 < bytes.len() { TABLE[(n & 0x3f) as usize] as char } else { '=' });
        i += 3;
    }
    out
}

/// Renders a lightweight, self-contained HTML progress page that polls `progress-state.js`
/// without `file://` CORS issues and stops polling automatically once completed/failed/cancelled.
pub fn render_progress_html(initial_state: &JobState) -> Result<String, String> {
    let initial_json = serde_json::to_string(initial_state)
        .map_err(|e| format!("failed to serialize initial progress state: {e}"))?
        .replace("</", "<\\/");
    let logo_uri = brand_logo_data_uri();
    let title_video = Path::new(&initial_state.video)
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("ClipHoop Analysis");
    let escaped_title = html_escape(title_video);
    let template = r#####"<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1" />
<link rel="icon" type="image/svg+xml" href="__LOGO_DATA_URI__" />
<title>ClipHoop · __TITLE__</title>
<link rel="preconnect" href="https://fonts.googleapis.com" />
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
<link href="https://fonts.googleapis.com/css2?family=IBM+Plex+Mono:wght@400;500&family=IBM+Plex+Sans:wght@400;500;600&display=swap" rel="stylesheet" />
<style>
:root {
  --ground: #f4f6f8;
  --surface: #ffffff;
  --raised: #f7f8fa;
  --active: #e9ecef;
  --border: #e8eaec;
  --rule: #f0f1f2;
  --control: #cdced1;
  --text: #131416;
  --muted: #52575e;
  --subtle: #5f666d;
  --accent: #1b6c80;
  --accent-soft: #e8f2f5;
  --positive: #1e7b4f;
  --negative: #c4242a;
  --warning: #92400e;
  --pill-pos-bg: #dcfae5; --pill-pos-ink: #04250e;
  --pill-neg-bg: #ffedea; --pill-neg-ink: #831c1e;
  --pill-warn-bg: #fffbeb; --pill-warn-ink: #92400e;
  --pill-neutral-bg: #ebedee; --pill-neutral-ink: #353736;
  --radius-card: 8px;
  --radius-control: 6px;
  --radius-sheet: 14px;
  --sidebar-w: 224px;
  --topbar-h: 48px;
  --gap: 20px;
  --font-sans: "IBM Plex Sans", "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", system-ui, -apple-system, sans-serif;
  --font-mono: "IBM Plex Mono", ui-monospace, SFMono-Regular, Menlo, monospace;
}
* { box-sizing: border-box; }
html, body { margin: 0; padding: 0; height: 100%; background: var(--ground); color: var(--text); font: 14px/1.45 var(--font-sans); -webkit-font-smoothing: antialiased; }
button, input, select { font: inherit; color: inherit; }
.num { font-variant-numeric: tabular-nums; }
.mono { font-family: var(--font-mono); font-variant-numeric: tabular-nums; }
.hidden { display: none !important; }

/* Framed L-shell */
.app-shell { display: grid; grid-template-columns: var(--sidebar-w) 1fr; grid-template-rows: var(--topbar-h) 1fr; min-height: 100vh; }
.brand-bar { grid-column: 1; grid-row: 1; display: flex; align-items: center; gap: 8px; padding: 0 16px; background: var(--ground); }
.brand-mark { width: 28px; height: 28px; flex: none; display: block; }
.mobile-logo { display: none; width: 24px; height: 24px; flex: none; }
.brand-name { font-weight: 600; font-size: 14px; letter-spacing: -0.01em; color: var(--text); }
.brand-scope { font-size: 12px; color: var(--subtle); margin-left: auto; }

.topbar { grid-column: 2; grid-row: 1; display: flex; align-items: center; justify-content: space-between; gap: 12px; padding: 0 16px 0 6px; background: var(--ground); min-width: 0; }
.breadcrumb { display: flex; align-items: center; gap: 8px; min-width: 0; font-size: 13px; color: var(--muted); }
.breadcrumb > span:first-of-type { white-space: nowrap; flex: none; }
.breadcrumb-file { color: var(--text); font-weight: 500; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.topbar-actions { display: flex; align-items: center; gap: 8px; flex: none; }

.sidebar { grid-column: 1; grid-row: 2; display: flex; flex-direction: column; padding: 10px 10px 16px; background: var(--ground); gap: 2px; }
.nav-group-label { font-size: 12px; color: var(--subtle); padding: 10px 10px 6px; font-weight: 500; }
.nav-item { display: flex; align-items: center; gap: 9px; height: 34px; padding: 0 10px; border: 0; border-radius: var(--radius-control); background: transparent; color: var(--muted); font-size: 13px; font-weight: 400; cursor: pointer; text-align: left; width: 100%; }
.nav-item:hover { background: rgba(19, 20, 22, 0.04); color: var(--text); }
.nav-item.active { background: var(--active); color: var(--text); font-weight: 500; }
.nav-item svg { width: 15px; height: 15px; flex: none; stroke-width: 1.6; }
.nav-count { margin-left: auto; font-size: 12px; color: var(--muted); font-variant-numeric: tabular-nums; }
.nav-item.active .nav-count { color: var(--text); }

.sidebar-foot { margin-top: auto; padding: 12px 10px 0; border-top: 1px solid var(--border); display: flex; flex-direction: column; gap: 8px; font-size: 12px; color: var(--muted); }
.meta-kv { display: flex; justify-content: space-between; align-items: baseline; gap: 8px; }
.meta-kv span:first-child { white-space: nowrap; flex: none; }
.meta-kv span:last-child { color: var(--text); font-weight: 500; text-align: right; }
.kbd-list { display: flex; flex-direction: column; gap: 4px; padding-top: 8px; border-top: 1px solid var(--rule); font-size: 11px; color: var(--subtle); }
.kbd-row { display: flex; justify-content: space-between; }
kbd { font-family: var(--font-mono); font-size: 11px; color: var(--text); background: var(--surface); border: 1px solid var(--border); border-radius: 4px; padding: 0 4px; }

/* White inset sheet */
.sheet { grid-column: 2; grid-row: 2; background: var(--surface); border: 1px solid var(--border); border-radius: var(--radius-sheet); margin: 0 8px 8px 0; padding: 18px 26px 32px; min-width: 0; overflow-x: hidden; }
.mobile-tabs { display: none; }

/* Header row inside sheet */
.page-head { display: flex; align-items: flex-start; justify-content: space-between; gap: 16px; flex-wrap: wrap; margin-bottom: 14px; }
.page-title-wrap { min-width: 0; flex: 1; }
.title-row { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
h1 { margin: 0; font-size: 22px; font-weight: 600; letter-spacing: -0.02em; line-height: 1.25; color: var(--text); }
.page-sub { margin: 3px 0 0; font-size: 12px; color: var(--muted); overflow-wrap: anywhere; }
.page-head-actions { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }

/* Controls & buttons */
.btn { display: inline-flex; align-items: center; justify-content: center; gap: 6px; height: 32px; padding: 0 11px; border-radius: var(--radius-control); border: 1px solid var(--control); background: var(--surface); color: var(--text); font-size: 13px; font-weight: 500; cursor: pointer; white-space: nowrap; }
.btn:hover { background: var(--raised); }
.btn:focus-visible { outline: 2px solid var(--accent); outline-offset: 1px; }
.btn svg { width: 14px; height: 14px; flex: none; }
.btn-primary { background: var(--text); border-color: var(--text); color: #ffffff; }
.btn-primary:hover { background: #26282c; }
.btn-ghost { border-color: transparent; background: transparent; color: var(--muted); padding: 0 8px; }
.btn-ghost:hover { background: var(--raised); color: var(--text); }
.btn-sm { height: 28px; padding: 0 9px; font-size: 12px; }
.btn-pos.active { background: var(--pill-pos-bg); border-color: #93d6ac; color: var(--pill-pos-ink); }
.btn-neg.active { background: var(--pill-neg-bg); border-color: #f3b5b2; color: var(--pill-neg-ink); }
.btn-neutral.active { background: var(--active); border-color: var(--control); color: var(--text); }

/* Status pills */
.pill { display: inline-flex; align-items: center; gap: 5px; height: 22px; padding: 0 8px; border-radius: 999px; font-size: 12px; font-weight: 500; white-space: nowrap; flex: none; }
.pill-dot { width: 6px; height: 6px; border-radius: 999px; background: currentColor; }
.pill-running { background: var(--accent-soft); color: var(--accent); }
.pill-ok { background: var(--pill-pos-bg); color: var(--pill-pos-ink); }
.pill-warn { background: var(--pill-warn-bg); color: var(--pill-warn-ink); }
.pill-bad { background: var(--pill-neg-bg); color: var(--pill-neg-ink); }
.pill-neutral { background: var(--pill-neutral-bg); color: var(--pill-neutral-ink); }

/* Progress tray + KPI strip (all critical info pinned at top) */
.tray { background: var(--raised); border: 1px solid var(--border); border-radius: 10px; padding: 6px; margin-bottom: 16px; }
.progress-panel { background: var(--surface); border: 1px solid var(--border); border-radius: 8px; padding: 12px 16px; }
.progress-top { display: flex; align-items: baseline; justify-content: space-between; gap: 12px; margin-bottom: 8px; }
.progress-stage { font-size: 14px; font-weight: 500; color: var(--text); }
.progress-activity { font-size: 12px; color: var(--muted); margin-top: 2px; }
.progress-pct { font-size: 24px; font-weight: 500; color: var(--accent); font-variant-numeric: tabular-nums; letter-spacing: -0.02em; }
.progress-track { height: 7px; border-radius: 999px; background: var(--active); overflow: hidden; }
.progress-fill { height: 100%; width: 0%; background: var(--accent); transition: width 0.25s ease; }

.kpi-strip { display: grid; grid-template-columns: repeat(5, minmax(0, 1fr)); background: var(--surface); border: 1px solid var(--border); border-radius: 8px; margin-top: 6px; overflow: hidden; }
.kpi-cell { padding: 11px 16px; border-right: 1px solid var(--rule); min-width: 0; }
.kpi-cell:last-child { border-right: 0; }
.kpi-label { font-size: 12px; font-weight: 500; color: var(--muted); margin-bottom: 3px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.kpi-value { font-size: 22px; font-weight: 500; color: var(--text); letter-spacing: -0.02em; line-height: 1.15; font-variant-numeric: tabular-nums; }
.kpi-value.accent { color: var(--accent); }
.kpi-unit { font-size: 12px; color: var(--subtle); margin-left: 3px; font-weight: 400; }

/* Inline compact AI summary inside top tray */
.ai-inline { display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-wrap: wrap; padding: 8px 14px; margin-top: 6px; background: var(--surface); border: 1px solid var(--border); border-radius: 8px; font-size: 12px; color: var(--muted); }
.ai-inline-items { display: flex; align-items: center; gap: 14px; flex-wrap: wrap; }
.ai-inline-item { display: inline-flex; align-items: baseline; gap: 5px; white-space: nowrap; }
.ai-inline-item b { font-size: 13px; font-weight: 600; color: var(--text); font-variant-numeric: tabular-nums; }
.ai-inline-item.ok b { color: var(--positive); }
.ai-inline-item.bad b { color: var(--negative); }
.ai-inline-item.warn b { color: var(--warning); }

/* Signature: Event Timeline Strip */
.section { margin-top: 18px; }
.section-head { display: flex; align-items: baseline; justify-content: space-between; gap: 12px; margin-bottom: 8px; flex-wrap: wrap; }
.section-title { margin: 0; font-size: 14px; font-weight: 600; color: var(--text); }
.section-meta { font-size: 12px; color: var(--muted); }
.timeline-box { border: 1px solid var(--border); border-radius: var(--radius-card); padding: 10px 14px 8px; background: var(--surface); }
.timeline-track { position: relative; height: 34px; background: var(--raised); border-radius: 4px; overflow: hidden; }
.timeline-elapsed { position: absolute; left: 0; top: 0; bottom: 0; background: var(--accent-soft); pointer-events: none; }
.timeline-tick { position: absolute; top: 5px; bottom: 5px; width: 5px; margin-left: -2.5px; border-radius: 2px; background: var(--accent); border: 0; padding: 0; cursor: pointer; z-index: 1; }
.timeline-tick.dense { width: 3px; margin-left: -1.5px; }
.timeline-tick.ambiguous { background: var(--warning); }
.timeline-tick.correct { background: var(--positive); }
.timeline-tick.wrong { background: var(--negative); }
.timeline-tick:hover { top: 2px; bottom: 2px; box-shadow: 0 0 0 2px var(--accent-soft); }
.timeline-axis { display: flex; justify-content: space-between; margin-top: 5px; font-size: 11px; color: var(--subtle); font-variant-numeric: tabular-nums; }
.timeline-legend { display: flex; gap: 12px; align-items: center; font-size: 12px; color: var(--muted); }
.legend-item { display: inline-flex; align-items: center; gap: 5px; }
.legend-swatch { width: 8px; height: 8px; border-radius: 2px; background: var(--accent); }

.error-banner { margin-top: 10px; padding: 9px 12px; border-radius: var(--radius-control); background: var(--pill-neg-bg); color: var(--pill-neg-ink); font-size: 13px; white-space: pre-wrap; }

/* Tables */
.table-wrap { width: 100%; overflow-x: auto; border: 1px solid var(--border); border-radius: var(--radius-card); }
table { width: 100%; border-collapse: collapse; font-size: 13px; }
th { text-align: left; font-size: 12px; font-weight: 500; color: var(--muted); padding: 7px 12px; background: var(--raised); white-space: nowrap; }
td { padding: 7px 12px; border-top: 1px solid var(--rule); vertical-align: middle; }
tr.clickable:hover td { background: var(--raised); cursor: pointer; }
.tr { text-align: right; }
.muted-dash { color: var(--subtle); }

/* Review underline tabs + toolbar */
.utabs { display: flex; align-items: center; gap: 20px; border-bottom: 1px solid var(--border); margin-bottom: 16px; overflow-x: auto; }
.utab { position: relative; padding: 0 0 10px; border: 0; background: transparent; color: var(--muted); font-size: 13px; font-weight: 500; cursor: pointer; white-space: nowrap; display: inline-flex; align-items: center; gap: 6px; }
.utab:hover { color: var(--text); }
.utab.active { color: var(--text); }
.utab.active::after { content: ""; position: absolute; left: 0; right: 0; bottom: -1px; height: 2px; background: var(--accent); }
.utab-count { font-size: 12px; color: var(--subtle); font-variant-numeric: tabular-nums; }
.utab.active .utab-count { color: var(--accent); }

.toolbar { display: flex; align-items: center; justify-content: space-between; gap: 10px; flex-wrap: wrap; margin-bottom: 16px; }
.toolbar-left, .toolbar-right { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
.input, .select { height: 32px; padding: 0 10px; border: 1px solid var(--control); border-radius: var(--radius-control); background: var(--surface); font-size: 13px; }
.input:focus, .select:focus { outline: 2px solid var(--accent-soft); border-color: var(--accent); }
.search-input { width: 256px; }
.seg { display: inline-flex; border: 1px solid var(--control); border-radius: var(--radius-control); overflow: hidden; height: 32px; }
.seg button { border: 0; background: var(--surface); padding: 0 10px; font-size: 12px; color: var(--muted); cursor: pointer; }
.seg button + button { border-left: 1px solid var(--border); }
.seg button.active { background: var(--active); color: var(--text); font-weight: 500; }

/* Review cards grid */
.grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(316px, 1fr)); gap: 16px; }
.r-card { border: 1px solid var(--border); border-radius: var(--radius-card); background: var(--surface); overflow: hidden; display: flex; flex-direction: column; min-width: 0; }
.r-card.selected { border-color: var(--accent); }
.r-card.correct { border-color: #93d6ac; }
.r-card.wrong { border-color: #f3b5b2; }
.video-box { position: relative; aspect-ratio: 16 / 9; background: #131416; }
.video-box video { width: 100%; height: 100%; object-fit: contain; display: block; }
.video-box.is-error { background: var(--raised); border-bottom: 1px solid var(--border); }
.video-box.is-error video { display: none; }
.video-err { position: absolute; inset: 0; display: none; flex-direction: column; align-items: center; justify-content: center; gap: 6px; text-align: center; padding: 14px; font-size: 12px; color: var(--muted); background: var(--raised); line-height: 1.45; }
.video-box.is-error .video-err { display: flex; }
.video-err svg { width: 22px; height: 22px; color: var(--subtle); }
.video-err-title { font-weight: 500; color: var(--text); font-size: 12px; }
.video-err-sub { font-size: 11px; color: var(--subtle); max-width: 90%; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.r-body { padding: 12px 14px; display: flex; flex-direction: column; gap: 10px; }
.r-head { display: flex; align-items: center; justify-content: space-between; gap: 8px; }
.r-id { display: flex; align-items: baseline; gap: 8px; min-width: 0; }
.r-id strong { font-family: var(--font-mono); font-size: 13px; font-weight: 500; color: var(--text); }
.r-time { font-family: var(--font-mono); font-size: 12px; color: var(--muted); }
.r-meta-line { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; font-size: 12px; color: var(--muted); }
.ev-grid { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 6px; padding: 8px 10px; background: var(--raised); border-radius: 6px; font-size: 11px; }
.ev-item { display: flex; flex-direction: column; gap: 1px; min-width: 0; }
.ev-item span { color: var(--subtle); }
.ev-item b { font-family: var(--font-mono); font-weight: 500; color: var(--text); font-variant-numeric: tabular-nums; }
.r-actions { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; }
.r-fields { display: grid; grid-template-columns: 1fr 1fr; gap: 8px; }
.r-fields input { height: 28px; padding: 0 8px; font-size: 12px; border: 1px solid var(--border); border-radius: 5px; background: var(--surface); width: 100%; min-width: 0; }
.r-fields input:focus { outline: 2px solid var(--accent-soft); border-color: var(--accent); }
.tag-list { display: flex; flex-wrap: wrap; gap: 4px; }
.tag { display: inline-flex; align-items: center; gap: 4px; height: 22px; padding: 0 7px; font-size: 12px; border-radius: 4px; background: var(--accent-soft); color: var(--accent); }
.tag button { border: 0; background: transparent; color: inherit; cursor: pointer; padding: 0; line-height: 1; font-size: 13px; }

/* AI handoff bar pinned near top of review */
.handoff-bar { margin: 0 0 14px; border: 1px solid var(--border); border-radius: var(--radius-card); padding: 9px 12px; background: var(--raised); display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-wrap: wrap; }
.handoff-copy { flex: 1; min-width: 220px; display: flex; align-items: baseline; gap: 8px; flex-wrap: wrap; }
.handoff-title { font-size: 12px; font-weight: 600; color: var(--text); white-space: nowrap; flex: none; }
.handoff-cmd { font-family: var(--font-mono); font-size: 12px; color: var(--muted); word-break: break-all; line-height: 1.4; }

.empty-state { border: 1px dashed var(--control); border-radius: var(--radius-card); padding: 36px 20px; text-align: center; color: var(--muted); font-size: 13px; }
.toast { position: fixed; right: 20px; bottom: 20px; background: var(--text); color: #ffffff; padding: 9px 14px; border-radius: 8px; font-size: 13px; opacity: 0; pointer-events: none; transition: opacity 0.18s; }
.toast.show { opacity: 1; }
.sheet-foot { margin-top: 28px; padding-top: 14px; border-top: 1px solid var(--rule); font-size: 12px; color: var(--subtle); display: flex; justify-content: space-between; gap: 12px; flex-wrap: wrap; }

@media (max-width: 900px) {
  .app-shell { grid-template-columns: 1fr; grid-template-rows: var(--topbar-h) auto 1fr; }
  .brand-bar { display: none; }
  .mobile-logo { display: block; }
  .breadcrumb > span:not(.breadcrumb-file) { display: none; }
  .sidebar { display: none; }
  .topbar { grid-column: 1; padding: 0 16px; }
  .mobile-tabs { display: flex; grid-column: 1; grid-row: 2; gap: 18px; padding: 0 16px; background: var(--ground); border-bottom: 1px solid var(--border); }
  .sheet { grid-column: 1; grid-row: 3; margin: 0; border-radius: 0; border-left: 0; border-right: 0; padding: 18px 16px 32px; }
  .page-head { flex-direction: column; gap: 10px; }
  .page-title-wrap { width: 100%; }
  .kpi-strip { grid-template-columns: repeat(2, minmax(0, 1fr)); }
  .kpi-cell { border-bottom: 1px solid var(--rule); }
  .kpi-cell:nth-child(2n) { border-right: 0; }
  .kpi-cell:last-child { grid-column: 1 / -1; border-right: 0; border-bottom: 0; display: flex; align-items: baseline; justify-content: space-between; gap: 12px; }
  .kpi-cell:last-child .kpi-label { margin-bottom: 0; }
  .search-input { width: 100%; }
  .toolbar-left, .toolbar-right { width: 100%; }
  .r-fields { grid-template-columns: 1fr; }
}
</style>
</head>
<body>
<div class="app-shell">
  <div class="brand-bar">
    <img class="brand-mark" src="__LOGO_DATA_URI__" alt="ClipHoop" />
    <span class="brand-name">ClipHoop</span>
    <span class="brand-scope" id="scope-mode">local</span>
  </div>

  <header class="topbar">
    <div class="breadcrumb">
      <img class="mobile-logo" src="__LOGO_DATA_URI__" alt="ClipHoop" />
      <span>分析任务</span>
      <span>/</span>
      <span class="breadcrumb-file" id="topbar-file">视频</span>
    </div>
    <div class="topbar-actions">
      <span class="pill pill-running" id="status-pill"><span class="pill-dot"></span><span id="status-text">运行中</span></span>
      <button type="button" class="btn btn-sm" id="top-export-ai">导出 AI 复核数据</button>
    </div>
  </header>

  <aside class="sidebar" aria-label="主导航">
    <div class="nav-group-label">工作区</div>
    <button type="button" class="nav-item active" id="nav-progress">
      <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path d="M3 12h4l3-7 4 14 3-7h4"/></svg>
      <span>实时进度</span>
    </button>
    <button type="button" class="nav-item" id="nav-review">
      <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="4" width="18" height="14" rx="2"/><path d="M10 9l5 2.5-5 2.5V9z"/></svg>
      <span>审核台</span>
      <span class="nav-count" id="nav-review-count">0</span>
    </button>

    <div class="sidebar-foot">
      <div class="meta-kv"><span>检测模式</span><span id="side-mode">-</span></div>
      <div class="meta-kv"><span>机位策略</span><span id="side-camera">-</span></div>
      <div class="meta-kv"><span>已用时</span><span class="num" id="side-elapsed">0 秒</span></div>
      <div class="kbd-list">
        <div class="kbd-row"><span>切换片段</span><span><kbd>J</kbd> <kbd>K</kbd></span></div>
        <div class="kbd-row"><span>播放 / 暂停</span><span><kbd>Space</kbd></span></div>
        <div class="kbd-row"><span>正确 / 错误</span><span><kbd>Y</kbd> <kbd>N</kbd></span></div>
        <div class="kbd-row"><span>跳到进球点</span><span><kbd>R</kbd></span></div>
      </div>
    </div>
  </aside>

  <nav class="mobile-tabs" aria-label="视图切换">
    <button type="button" class="utab active" id="mtab-progress">实时进度</button>
    <button type="button" class="utab" id="mtab-review">审核台 <span class="utab-count" id="mtab-review-count">0</span></button>
  </nav>

  <main class="sheet">
    <div class="page-head">
      <div class="page-title-wrap">
        <div class="title-row">
          <h1 id="page-h1">分析进度</h1>
          <span class="pill pill-neutral" id="head-mode-pill">固定机位</span>
        </div>
        <p class="page-sub" id="video-path"></p>
        <p class="page-sub hidden" id="review-summary-line">0 条检出片段</p>
      </div>
      <div class="page-head-actions" id="head-actions-progress">
        <button type="button" class="btn btn-primary" id="btn-goto-review">进入审核台</button>
      </div>
      <div class="page-head-actions hidden" id="head-actions-review">
        <button type="button" class="btn" id="btn-export-review">导出审核结果 JSON</button>
        <button type="button" class="btn btn-primary" id="btn-export-ai">导出 AI 复核数据</button>
      </div>
    </div>

    <!-- PROGRESS VIEW -->
    <section id="view-progress">

      <div class="tray">
        <div class="progress-panel">
          <div class="progress-top">
            <div>
              <div class="progress-stage" id="stage-label">启动中</div>
              <div class="progress-activity" id="activity-text">准备开始分析…</div>
            </div>
            <div class="progress-pct num" id="progress-pct">0%</div>
          </div>
          <div class="progress-track"><div class="progress-fill" id="progress-fill"></div></div>
          <div class="error-banner hidden" id="error-box"></div>
        </div>
        <div class="kpi-strip">
          <div class="kpi-cell">
            <div class="kpi-label">确认进球</div>
            <div class="kpi-value accent" id="stat-made">0</div>
          </div>
          <div class="kpi-cell">
            <div class="kpi-label">待审核</div>
            <div class="kpi-value" id="stat-unset">0</div>
          </div>
          <div class="kpi-cell">
            <div class="kpi-label">存疑候选</div>
            <div class="kpi-value" id="stat-ambig">0</div>
          </div>
          <div class="kpi-cell">
            <div class="kpi-label">已推理帧</div>
            <div class="kpi-value" id="stat-frames">0</div>
          </div>
          <div class="kpi-cell">
            <div class="kpi-label">已用时</div>
            <div class="kpi-value" id="stat-elapsed">0<span class="kpi-unit">s</span></div>
          </div>
        </div>
        <div class="ai-inline hidden" id="ai-section">
          <span style="font-weight:600;color:var(--text);white-space:nowrap;">云端复核</span>
          <div class="ai-inline-items" id="ai-strip"></div>
          <span class="section-meta">Gemini Decision / OpenAI 兼容</span>
        </div>
      </div>

      <div class="section">
        <div class="section-head">
          <h2 class="section-title">进球时间分布</h2>
          <div class="timeline-legend">
            <span class="legend-item"><span class="legend-swatch"></span>确认</span>
            <span class="legend-item"><span class="legend-swatch" style="background:var(--warning)"></span>存疑</span>
            <span class="legend-item"><span class="legend-swatch" style="background:var(--negative)"></span>标为错误</span>
          </div>
        </div>
        <div class="timeline-box">
          <div class="timeline-track" id="timeline-track"><div class="timeline-elapsed" id="timeline-elapsed"></div></div>
          <div class="timeline-axis"><span id="tl-start">0:00</span><span id="tl-mid">–</span><span id="tl-end">–</span></div>
        </div>
      </div>

      <div class="section">
        <div class="section-head">
          <h2 class="section-title">检出事件</h2>
          <span class="section-meta" id="events-meta">0 条</span>
        </div>
        <div id="events-empty" class="empty-state">检出候选进球后会实时列出，点击任意行可跳转审核。</div>
        <div class="table-wrap hidden" id="events-table-wrap">
          <table>
            <thead>
              <tr>
                <th>编号</th>
                <th>时刻</th>
                <th>判定</th>
                <th class="tr">置信度</th>
                <th class="tr">篮下帧</th>
                <th class="tr">下落距离</th>
                <th class="tr">入框偏移</th>
              </tr>
            </thead>
            <tbody id="events-tbody"></tbody>
          </table>
        </div>
      </div>
    </section>

    <!-- REVIEW VIEW -->
    <section id="view-review" class="hidden">
      <div class="handoff-bar">
        <div class="handoff-copy">
          <span class="handoff-title">AI 复核交接</span>
          <span class="handoff-cmd" id="ai-cmd-box"></span>
        </div>
        <button type="button" class="btn btn-sm" id="btn-copy-ai">复制指令</button>
      </div>

      <div class="utabs" role="tablist">
        <button type="button" class="utab active" data-filter="all">全部 <span class="utab-count" id="c-all">0</span></button>
        <button type="button" class="utab" data-filter="correct">正确 <span class="utab-count" id="c-correct">0</span></button>
        <button type="button" class="utab" data-filter="wrong">错误 <span class="utab-count" id="c-wrong">0</span></button>
        <button type="button" class="utab" data-filter="unset">未判定 <span class="utab-count" id="c-unset">0</span></button>
      </div>

      <div class="toolbar">
        <div class="toolbar-left">
          <input type="search" class="input search-input" id="r-search" placeholder="搜索编号、时刻、标签或分组" />
          <select class="select" id="r-group"><option value="all">全部分组</option></select>
        </div>
        <div class="toolbar-right">
          <div class="seg" role="group" aria-label="视图模式">
            <button type="button" class="active" id="view-mode-grid">网格</button>
            <button type="button" id="view-mode-list">列表</button>
          </div>
          <label class="btn" style="cursor:pointer;">导入标注<input type="file" id="r-import" accept="application/json" style="display:none" /></label>
          <button type="button" class="btn btn-ghost" id="btn-reset">重置</button>
        </div>
      </div>

      <datalist id="r-group-options"></datalist>
      <div id="r-empty" class="empty-state hidden">没有符合条件的片段。</div>
      <div class="grid" id="r-grid"></div>
      <div class="table-wrap hidden" id="r-list-wrap">
        <table>
          <thead>
            <tr>
              <th>编号</th>
              <th>时刻</th>
              <th>状态</th>
              <th class="tr">置信度 / 下落</th>
              <th>分组与标签</th>
              <th>操作</th>
            </tr>
          </thead>
          <tbody id="r-list-tbody"></tbody>
        </table>
      </div>
    </section>

    <div class="sheet-foot">
      <span id="refresh-note">每秒自动轮询 progress-state.js，结束后自动停刷并切换审核台。</span>
      <span>标注自动保存在本浏览器</span>
    </div>
  </main>
</div>
<div class="toast" id="toast" role="status"></div>

<script>
window.__CLIPHOOP_PROGRESS_STATE__ = __INITIAL_JSON__;
(function () {
  var pollTimer = null;
  var activeView = "progress";
  var layoutMode = "grid";
  var statusFilter = "all";
  var autoSwitched = false;
  var lastRenderSig = "";
  var selectedIdx = 0;
  var latestState = window.__CLIPHOOP_PROGRESS_STATE__ || {};
  var annotations = {};
  var reviewItems = [];
  var statusLabels = { running: "运行中", completed: "已完成", failed: "失败", cancelled: "已取消" };

  function esc(s) {
    return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) {
      return {"&":"&amp;","<":"&lt;",">":"&gt;","\"":"&quot;","'":"&#39;"}[c];
    });
  }
  function toast(msg) {
    var el = document.getElementById("toast");
    el.textContent = msg;
    el.classList.add("show");
    clearTimeout(toast._t);
    toast._t = setTimeout(function () { el.classList.remove("show"); }, 2200);
  }
  function fmtTs(sec) {
    var v = Math.max(0, Number(sec) || 0);
    var m = Math.floor(v / 60);
    var s = v % 60;
    return m + ":" + (s < 10 ? "0" : "") + s.toFixed(1);
  }
  function fmtElapsed(sec) {
    var v = Math.max(0, Math.round(Number(sec) || 0));
    var m = Math.floor(v / 60);
    var s = v % 60;
    if (m >= 60) return Math.floor(m / 60) + "h " + (m % 60) + "m";
    return m > 0 ? (m + "m " + s + "s") : (s + "s");
  }
  function baseName(p) {
    if (!p) return "视频";
    var parts = String(p).replace(/\\/g, "/").split("/");
    return parts[parts.length - 1] || p;
  }
  function pathToFileUrl(p) {
    if (!p) return "";
    if (/^https?:|^file:/i.test(p)) return p;
    var norm = String(p).replace(/\\/g, "/");
    if (/^[a-zA-Z]:\//.test(norm)) norm = "/" + norm;
    return "file://" + norm.split("/").map(function (seg) { return encodeURIComponent(seg); }).join("/").replace(/^%2F/, "/");
  }
  function storageKey(st) { return "cliphoop-progress-review:" + (st.jobDir || st.video || "job"); }
  function loadAnnotations(st) {
    try { var raw = localStorage.getItem(storageKey(st)); annotations = raw ? (JSON.parse(raw) || {}) : {}; } catch (_) { annotations = {}; }
  }
  function saveAnnotations(st) {
    try { localStorage.setItem(storageKey(st), JSON.stringify(annotations)); } catch (_) {}
  }
  function evKey(ev) { return String(ev.index) + "@" + Number(ev.timestamp || 0).toFixed(2); }
  function getAnn(ev) {
    var k = evKey(ev);
    if (!annotations[k]) annotations[k] = { reviewVerdict: "unset", tags: [], groupId: "" };
    return annotations[k];
  }
  function setView(name) {
    activeView = name;
    var isReview = name === "review";
    document.getElementById("view-progress").classList.toggle("hidden", isReview);
    document.getElementById("view-review").classList.toggle("hidden", !isReview);
    document.getElementById("page-h1").textContent = isReview ? "审核台" : "分析进度";
    document.getElementById("video-path").classList.toggle("hidden", isReview);
    document.getElementById("review-summary-line").classList.toggle("hidden", !isReview);
    document.getElementById("head-actions-progress").classList.toggle("hidden", isReview);
    document.getElementById("head-actions-review").classList.toggle("hidden", !isReview);
    document.getElementById("nav-progress").classList.toggle("active", !isReview);
    document.getElementById("nav-review").classList.toggle("active", isReview);
    document.getElementById("mtab-progress").classList.toggle("active", !isReview);
    document.getElementById("mtab-review").classList.toggle("active", isReview);
    document.getElementById("top-export-ai").classList.toggle("hidden", isReview);
    if (isReview) renderReview(latestState, true);
  }
  function groupList() {
    var seen = {};
    reviewItems.forEach(function (ev) { var g = (getAnn(ev).groupId || "").trim(); if (g) seen[g] = true; });
    return Object.keys(seen).sort(function (a, b) { return a.localeCompare(b, "zh-CN"); });
  }
  function refreshGroupOptions() {
    var gs = groupList();
    document.getElementById("r-group-options").innerHTML = gs.map(function (g) { return '<option value="' + esc(g) + '"></option>'; }).join("");
    var sel = document.getElementById("r-group");
    var cur = sel.value || "all";
    sel.innerHTML = '<option value="all">全部分组</option>' + gs.map(function (g) { return '<option value="' + esc(g) + '">' + esc(g) + '</option>'; }).join("");
    sel.value = gs.indexOf(cur) >= 0 ? cur : "all";
  }
  function computeCounts() {
    var c = { total: reviewItems.length, correct: 0, wrong: 0, unset: 0 };
    reviewItems.forEach(function (ev) {
      var v = getAnn(ev).reviewVerdict;
      c[v === "correct" || v === "wrong" ? v : "unset"]++;
    });
    return c;
  }
  function updateCounts() {
    var c = computeCounts();
    document.getElementById("c-all").textContent = String(c.total);
    document.getElementById("c-correct").textContent = String(c.correct);
    document.getElementById("c-wrong").textContent = String(c.wrong);
    document.getElementById("c-unset").textContent = String(c.unset);
    document.getElementById("stat-unset").textContent = String(c.unset);
    document.getElementById("review-summary-line").textContent =
      "共 " + c.total + " 条 · 正确 " + c.correct + " · 错误 " + c.wrong + " · 未判定 " + c.unset;
    renderTimeline(latestState);
  }
  function filteredIndices() {
    var q = (document.getElementById("r-search").value || "").trim().toLowerCase();
    var group = document.getElementById("r-group").value || "all";
    var out = [];
    reviewItems.forEach(function (ev, idx) {
      var ann = getAnn(ev);
      var v = ann.reviewVerdict || "unset";
      var hay = [ev.index, fmtTs(ev.timestamp), ev.status, ev.verdict, ev.outcome, ann.groupId].concat(ann.tags || []).filter(Boolean).join(" ").toLowerCase();
      if ((statusFilter === "all" || v === statusFilter) && (group === "all" || ann.groupId === group) && (!q || hay.indexOf(q) >= 0)) {
        out.push(idx);
      }
    });
    return out;
  }
  function applyFilters() {
    var vis = filteredIndices();
    var visSet = {};
    vis.forEach(function (i) { visSet[i] = true; });
    document.querySelectorAll("#r-grid .r-card").forEach(function (el) { el.style.display = visSet[Number(el.dataset.idx)] ? "" : "none"; });
    document.querySelectorAll("#r-list-tbody tr").forEach(function (el) { el.style.display = visSet[Number(el.dataset.idx)] ? "" : "none"; });
    var empty = document.getElementById("r-empty");
    if (!reviewItems.length) { empty.textContent = "暂无可审核片段。"; empty.classList.remove("hidden"); }
    else if (!vis.length) { empty.textContent = "没有符合筛选条件的片段。"; empty.classList.remove("hidden"); }
    else { empty.classList.add("hidden"); }
    document.getElementById("r-grid").classList.toggle("hidden", layoutMode !== "grid" || !vis.length);
    document.getElementById("r-list-wrap").classList.toggle("hidden", layoutMode !== "list" || !vis.length);
  }
  function highlightSelected() {
    document.querySelectorAll("#r-grid .r-card").forEach(function (el) { el.classList.toggle("selected", Number(el.dataset.idx) === selectedIdx); });
    document.querySelectorAll("#r-list-tbody tr").forEach(function (el) { el.style.background = Number(el.dataset.idx) === selectedIdx ? "var(--raised)" : ""; });
  }
  function selectCard(idx, scroll) {
    selectedIdx = idx;
    highlightSelected();
    var el = document.querySelector((layoutMode === "grid" ? '#r-grid .r-card' : '#r-list-tbody tr') + '[data-idx="' + idx + '"]');
    if (el && scroll) el.scrollIntoView({ block: "nearest", behavior: "smooth" });
  }
  function seekToGoal(idx) {
    var ev = reviewItems[idx];
    if (!ev) return;
    setView("review");
    if (layoutMode !== "grid") setLayoutMode("grid");
    var card = document.querySelector('#r-grid .r-card[data-idx="' + idx + '"]');
    var video = card && card.querySelector("video");
    if (video) {
      var target = ev.clip ? 2.0 : Math.max(0, Number(ev.timestamp || 0) - 2.0);
      try { video.currentTime = target; video.play().catch(function () {}); } catch (_) {}
    }
    selectCard(idx, true);
  }
  function setLayoutMode(mode) {
    layoutMode = mode;
    document.getElementById("view-mode-grid").classList.toggle("active", mode === "grid");
    document.getElementById("view-mode-list").classList.toggle("active", mode === "list");
    applyFilters();
  }
  function verdictPill(v) {
    if (v === "correct") return '<span class="pill pill-ok">正确</span>';
    if (v === "wrong") return '<span class="pill pill-bad">错误</span>';
    return '<span class="pill pill-neutral">未判定</span>';
  }
  function setVerdict(idx, verdict) {
    var ev = reviewItems[idx];
    if (!ev) return;
    getAnn(ev).reviewVerdict = verdict;
    saveAnnotations(latestState);
    var card = document.querySelector('#r-grid .r-card[data-idx="' + idx + '"]');
    if (card) {
      card.classList.remove("correct", "wrong");
      if (verdict === "correct" || verdict === "wrong") card.classList.add(verdict);
      card.querySelector(".r-verdict-slot").innerHTML = verdictPill(verdict);
      card.querySelectorAll("[data-verdict]").forEach(function (b) { b.classList.toggle("active", b.dataset.verdict === verdict); });
    }
    var row = document.querySelector('#r-list-tbody tr[data-idx="' + idx + '"]');
    if (row) {
      row.querySelector(".r-verdict-slot").innerHTML = verdictPill(verdict);
      row.querySelectorAll("[data-verdict]").forEach(function (b) { b.classList.toggle("active", b.dataset.verdict === verdict); });
    }
    updateCounts();
    applyFilters();
  }
  function renderTags(card, ev) {
    var ann = getAnn(ev);
    card.querySelector(".tag-list").innerHTML = (ann.tags || []).map(function (t, i) {
      return '<span class="tag">' + esc(t) + '<button type="button" aria-label="移除标签" data-rm-tag="' + i + '">×</button></span>';
    }).join("");
  }
  function renderTimeline(st) {
    var events = (st && st.events) || [];
    var track = document.getElementById("timeline-track");
    var pct = Math.max(0, Math.min(100, Number(st && st.percent) || 0));
    track.innerHTML = '<div class="timeline-elapsed" style="width:' + pct + '%"></div>';
    if (!events.length) {
      document.getElementById("tl-mid").textContent = "–";
      document.getElementById("tl-end").textContent = "–";
      return;
    }
    var maxT = events.reduce(function (m, e) { return Math.max(m, Number(e.end || e.timestamp || 0)); }, 10);
    var span = Math.max(maxT * 1.05, 10);
    document.getElementById("tl-mid").textContent = fmtTs(span * 0.5);
    document.getElementById("tl-end").textContent = fmtTs(span);
    var dense = events.length > 60;
    events.forEach(function (ev, idx) {
      var ann = getAnn(ev);
      var btn = document.createElement("button");
      btn.type = "button";
      btn.className = "timeline-tick" + (dense ? " dense" : "") + (ann.reviewVerdict === "wrong" ? " wrong" : (ann.reviewVerdict === "correct" ? " correct" : (ev.status !== "confirmed" ? " ambiguous" : "")));
      btn.style.left = Math.max(0.5, Math.min(99.5, (Number(ev.timestamp || 0) / span) * 100)).toFixed(2) + "%";
      btn.title = "#" + String(ev.index).padStart(3, "0") + " · " + fmtTs(ev.timestamp);
      btn.setAttribute("aria-label", btn.title);
      btn.addEventListener("click", function () { seekToGoal(idx); });
      track.appendChild(btn);
    });
  }
  function renderReview(st, force) {
    var events = (st && st.events) || [];
    var sig = (st.status || "") + ":" + events.length + ":" + (events.length ? events[events.length - 1].timestamp : 0);
    if (!force && sig === lastRenderSig) return;
    lastRenderSig = sig;
    reviewItems = events.slice();
    var grid = document.getElementById("r-grid");
    var tbody = document.getElementById("r-list-tbody");
    grid.innerHTML = "";
    tbody.innerHTML = "";
    events.forEach(function (ev, idx) {
      var ann = getAnn(ev);
      var start = typeof ev.start === "number" ? Math.max(0, ev.start) : Math.max(0, Number(ev.timestamp || 0) - 4.0);
      var end = typeof ev.end === "number" ? Math.max(start + 1.0, ev.end) : (Number(ev.timestamp || 0) + 2.0);
      var src = ev.clip ? pathToFileUrl(ev.clip) : (pathToFileUrl(st.video) + "#t=" + start.toFixed(2) + "," + end.toFixed(2));
      var e = ev.evidence && typeof ev.evidence === "object" ? ev.evidence : {};
      var probStr = typeof ev.probability === "number" ? ev.probability.toFixed(2) : "–";
      var belowStr = e.belowZoneFrames != null ? String(e.belowZoneFrames) : "–";
      var dropStr = typeof e.dropDistance === "number" ? e.dropDistance.toFixed(3) : "–";
      var offsetStr = typeof e.entryOffset === "number" ? e.entryOffset.toFixed(3) : "–";

      var card = document.createElement("article");
      card.className = "r-card" + (ann.reviewVerdict === "correct" || ann.reviewVerdict === "wrong" ? " " + ann.reviewVerdict : "") + (idx === selectedIdx ? " selected" : "");
      card.dataset.idx = String(idx);
      card.innerHTML =
        '<div class="video-box">' +
          '<video controls preload="metadata" playsinline src="' + esc(src) + '"></video>' +
          '<div class="video-err">' +
            '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="4" width="20" height="16" rx="2"/><path d="M10 9l5 3-5 3V9z"/></svg>' +
            '<div class="video-err-title">浏览器暂不支持预览该编码</div>' +
            '<div class="video-err-sub">' + esc(baseName(ev.clip || st.video || "")) + ' · ' + fmtTs(ev.timestamp) + '</div>' +
            '<button type="button" class="btn btn-sm" data-copy-path="1">复制文件路径</button>' +
          '</div>' +
        '</div>' +
        '<div class="r-body">' +
          '<div class="r-head">' +
            '<div class="r-id"><strong>#' + String(ev.index).padStart(3, "0") + '</strong><span class="r-time">' + fmtTs(ev.timestamp) + '</span></div>' +
            '<span class="r-verdict-slot">' + verdictPill(ann.reviewVerdict) + '</span>' +
          '</div>' +
          '<div class="r-meta-line">' +
            '<span class="pill ' + (ev.status === "confirmed" ? "pill-ok" : "pill-warn") + '">' + (ev.status === "confirmed" ? "检出进球" : "存疑") + '</span>' +
            '<span>' + (ev.clip ? "独立切片" : "原片定位") + '</span>' +
            (ev.outcome ? '<span class="mono">' + esc(ev.outcome) + '</span>' : '') +
          '</div>' +
          '<div class="ev-grid">' +
            '<div class="ev-item"><span>置信度</span><b>' + probStr + '</b></div>' +
            '<div class="ev-item"><span>篮下帧</span><b>' + belowStr + '</b></div>' +
            '<div class="ev-item"><span>下落</span><b>' + dropStr + '</b></div>' +
            '<div class="ev-item"><span>偏移</span><b>' + offsetStr + '</b></div>' +
          '</div>' +
          '<div class="r-actions">' +
            '<button type="button" class="btn btn-sm btn-pos' + (ann.reviewVerdict === "correct" ? " active" : "") + '" data-verdict="correct">正确</button>' +
            '<button type="button" class="btn btn-sm btn-neg' + (ann.reviewVerdict === "wrong" ? " active" : "") + '" data-verdict="wrong">错误</button>' +
            '<button type="button" class="btn btn-sm btn-neutral' + (ann.reviewVerdict === "unset" ? " active" : "") + '" data-verdict="unset">未定</button>' +
            '<button type="button" class="btn btn-sm btn-ghost" data-seek="1" style="margin-left:auto;">跳到进球</button>' +
          '</div>' +
          '<div class="r-fields">' +
            '<input class="tag-input" maxlength="40" placeholder="添加标签后回车" />' +
            '<input class="group-input" list="r-group-options" maxlength="80" placeholder="分组名称" />' +
          '</div>' +
          '<div class="tag-list"></div>' +
        '</div>';
      card.querySelector("video").addEventListener("error", function () { card.querySelector(".video-box").classList.add("is-error"); });
      card.querySelector("[data-copy-path]").addEventListener("click", function (ce) {
        ce.stopPropagation();
        var p = ev.clip || st.video || "";
        if (navigator.clipboard && navigator.clipboard.writeText) {
          navigator.clipboard.writeText(p).then(function () { toast("已复制路径"); }).catch(function () { toast(p); });
        } else toast(p);
      });
      card.addEventListener("click", function () { selectCard(idx, false); });
      card.querySelectorAll("[data-verdict]").forEach(function (b) { b.addEventListener("click", function () { setVerdict(idx, b.dataset.verdict); }); });
      card.querySelector("[data-seek]").addEventListener("click", function () { seekToGoal(idx); });
      var ti = card.querySelector(".tag-input");
      ti.addEventListener("keydown", function (ke) {
        if (ke.key !== "Enter") return;
        ke.preventDefault();
        var val = ti.value.trim();
        if (!val) return;
        var a = getAnn(ev);
        if (a.tags.indexOf(val) < 0) a.tags.push(val);
        ti.value = "";
        saveAnnotations(latestState);
        renderTags(card, ev);
        applyFilters();
      });
      card.querySelector(".tag-list").addEventListener("click", function (ce) {
        var btn = ce.target.closest("[data-rm-tag]");
        if (!btn) return;
        getAnn(ev).tags.splice(Number(btn.dataset.rmTag), 1);
        saveAnnotations(latestState);
        renderTags(card, ev);
        applyFilters();
      });
      var gi = card.querySelector(".group-input");
      gi.value = ann.groupId || "";
      gi.addEventListener("change", function () {
        getAnn(ev).groupId = gi.value.trim();
        saveAnnotations(latestState);
        refreshGroupOptions();
        applyFilters();
      });
      renderTags(card, ev);
      grid.appendChild(card);

      var tr = document.createElement("tr");
      tr.dataset.idx = String(idx);
      tr.innerHTML =
        '<td class="mono">#' + String(ev.index).padStart(3, "0") + '</td>' +
        '<td class="mono">' + fmtTs(ev.timestamp) + '</td>' +
        '<td><span class="r-verdict-slot">' + verdictPill(ann.reviewVerdict) + '</span></td>' +
        '<td class="tr mono">' + probStr + ' / ' + dropStr + '</td>' +
        '<td>' + esc([ann.groupId].concat(ann.tags || []).filter(Boolean).join(" · ") || "–") + '</td>' +
        '<td><div class="r-actions">' +
          '<button type="button" class="btn btn-sm btn-pos' + (ann.reviewVerdict === "correct" ? " active" : "") + '" data-verdict="correct">正确</button>' +
          '<button type="button" class="btn btn-sm btn-neg' + (ann.reviewVerdict === "wrong" ? " active" : "") + '" data-verdict="wrong">错误</button>' +
          '<button type="button" class="btn btn-sm btn-ghost" data-seek="1">定位</button>' +
        '</div></td>';
      tr.querySelectorAll("[data-verdict]").forEach(function (b) { b.addEventListener("click", function () { setVerdict(idx, b.dataset.verdict); }); });
      tr.querySelector("[data-seek]").addEventListener("click", function () { seekToGoal(idx); });
      tbody.appendChild(tr);
    });
    refreshGroupOptions();
    updateCounts();
    applyFilters();
    document.getElementById("ai-cmd-box").textContent =
      "请读取我导出的 ai_review_manifest.json（原片：" + (st.video || "<video>") + "），逐条复核进球真伪（排查砸筐弹飞/擦板未进/三不沾），并回填 reviewVerdict (correct|wrong)。";
  }
  function downloadJson(obj, filename) {
    var blob = new Blob([JSON.stringify(obj, null, 2)], { type: "application/json" });
    var a = document.createElement("a");
    a.href = URL.createObjectURL(blob);
    a.download = filename;
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(function () { URL.revokeObjectURL(a.href); }, 2000);
  }
  function buildAiReviewPayload(st) {
    var counts = { total: reviewItems.length, confirmed: 0, ambiguous: 0, correct: 0, wrong: 0, unset: 0 };
    var items = reviewItems.map(function (ev) {
      var ann = getAnn(ev);
      if (ev.status === "confirmed") counts.confirmed++; else counts.ambiguous++;
      var v = ann.reviewVerdict || "unset";
      if (v === "correct" || v === "wrong") counts[v]++; else counts.unset++;
      var start = typeof ev.start === "number" ? Math.max(0, ev.start) : Math.max(0, Number(ev.timestamp || 0) - 4.0);
      var end = typeof ev.end === "number" ? Math.max(start + 1.0, ev.end) : (Number(ev.timestamp || 0) + 2.0);
      return {
        index: ev.index,
        clipId: "clip_" + String(ev.index).padStart(3, "0") + "_" + Math.round(Number(ev.timestamp || 0)) + "s",
        timestamp: ev.timestamp,
        start: Number(start.toFixed(3)),
        end: Number(end.toFixed(3)),
        leadTime: Number(Math.max(0, Number(ev.timestamp || 0) - start).toFixed(3)),
        trailTime: Number(Math.max(0, end - Number(ev.timestamp || 0)).toFixed(3)),
        status: ev.status,
        verdict: ev.verdict || null,
        probability: ev.probability != null ? ev.probability : null,
        outcome: ev.outcome || null,
        clip: ev.clip || null,
        evidence: ev.evidence || null,
        reviewVerdict: v,
        groupId: ann.groupId || "",
        tags: ann.tags || []
      };
    });
    return {
      schemaVersion: 1,
      sourceVideo: st.video || "",
      jobDir: st.jobDir || "",
      resultJson: st.resultPath || "",
      mode: st.mode || "fixed",
      aiMode: st.aiMode || "local",
      exportedAt: new Date().toISOString(),
      summary: counts,
      promptHint: "请结合 sourceVideo 或 clip 与每条事件的时间戳/evidence，逐条复核进球是否为真进球（排查砸筐弹飞、擦板未进、三不沾误检），并回填 reviewVerdict (correct|wrong)。",
      items: items
    };
  }
  function renderProgress(st) {
    if (!st) return;
    latestState = st;
    var events = st.events || [];
    reviewItems = events.slice();
    document.getElementById("topbar-file").textContent = baseName(st.video);
    document.getElementById("video-path").textContent = st.video || "";
    var pill = document.getElementById("status-pill");
    pill.className = "pill " + (st.status === "completed" ? "pill-ok" : (st.status === "failed" ? "pill-bad" : (st.status === "cancelled" ? "pill-warn" : "pill-running")));
    document.getElementById("status-text").textContent = statusLabels[st.status] || st.status || "运行中";
    var aiModeLabel = st.aiMode === "scan" ? "宽召回扫球 → 云端裁决" : (st.aiMode === "review" ? "决策模型复核" : "纯本地");
    document.getElementById("scope-mode").textContent = st.mode || "fixed";
    document.getElementById("side-mode").textContent = aiModeLabel;
    document.getElementById("side-camera").textContent = st.mode === "dynamic" ? "动态机位" : "固定机位";
    document.getElementById("head-mode-pill").textContent = (st.mode === "dynamic" ? "动态机位" : "固定机位") + " · " + aiModeLabel;
    document.getElementById("side-elapsed").textContent = fmtElapsed(st.elapsedSeconds || 0);
    document.getElementById("stage-label").textContent = st.stageLabel || st.stage || "";
    var pct = Math.max(0, Math.min(100, Number(st.percent) || 0));
    document.getElementById("progress-pct").textContent = pct + "%";
    document.getElementById("progress-fill").style.width = pct + "%";
    document.getElementById("activity-text").textContent = st.activity || "";
    document.getElementById("stat-made").textContent = String(st.madeCount || 0);
    document.getElementById("stat-ambig").textContent = String(st.ambiguousCount || 0);
    document.getElementById("stat-frames").textContent = Number(st.framesInferred || 0).toLocaleString();
    document.getElementById("stat-elapsed").textContent = fmtElapsed(st.elapsedSeconds || 0);
    document.getElementById("nav-review-count").textContent = String(events.length);
    document.getElementById("mtab-review-count").textContent = String(events.length);

    var errBox = document.getElementById("error-box");
    if (st.error) { errBox.textContent = "错误：" + st.error; errBox.classList.remove("hidden"); }
    else { errBox.classList.add("hidden"); }

    var aiSec = document.getElementById("ai-section");
    if (st.aiCounters) {
      aiSec.classList.remove("hidden");
      var ac = st.aiCounters;
      document.getElementById("ai-strip").innerHTML = [
        ["候选", ac.total || 0, ""], ["确认", ac.confirmed || 0, "ok"], ["存疑", ac.review || 0, "warn"],
        ["拒绝", ac.rejected || 0, "bad"], ["回退本地", ac.fallback || 0, ""], ["错误", ac.errors || 0, (ac.errors || 0) > 0 ? "bad" : ""]
      ].map(function (p) {
        return '<span class="ai-inline-item ' + p[2] + '"><span>' + p[0] + '</span><b>' + p[1] + '</b></span>';
      }).join("");
    } else {
      aiSec.classList.add("hidden");
    }

    document.getElementById("events-meta").textContent = events.length + " 条";
    var emptyEl = document.getElementById("events-empty");
    var wrapEl = document.getElementById("events-table-wrap");
    var tbody = document.getElementById("events-tbody");
    if (!events.length) { emptyEl.classList.remove("hidden"); wrapEl.classList.add("hidden"); }
    else {
      emptyEl.classList.add("hidden");
      wrapEl.classList.remove("hidden");
      tbody.innerHTML = "";
      events.forEach(function (ev, idx) {
        var e = ev.evidence && typeof ev.evidence === "object" ? ev.evidence : {};
        var tr = document.createElement("tr");
        tr.className = "clickable";
        tr.innerHTML =
          '<td class="mono">#' + String(ev.index).padStart(3, "0") + '</td>' +
          '<td class="mono">' + fmtTs(ev.timestamp) + '</td>' +
          '<td><span class="pill ' + (ev.status === "confirmed" ? "pill-ok" : "pill-warn") + '">' + (ev.status === "confirmed" ? "检出进球" : "存疑") + '</span></td>' +
          '<td class="tr mono">' + (typeof ev.probability === "number" ? ev.probability.toFixed(2) : '<span class="muted-dash">–</span>') + '</td>' +
          '<td class="tr mono">' + (e.belowZoneFrames != null ? e.belowZoneFrames : '<span class="muted-dash">–</span>') + '</td>' +
          '<td class="tr mono">' + (typeof e.dropDistance === "number" ? e.dropDistance.toFixed(3) : '<span class="muted-dash">–</span>') + '</td>' +
          '<td class="tr mono">' + (typeof e.entryOffset === "number" ? e.entryOffset.toFixed(3) : '<span class="muted-dash">–</span>') + '</td>';
        tr.addEventListener("click", function () { seekToGoal(idx); });
        tbody.appendChild(tr);
      });
    }
    updateCounts();
    if (activeView === "review") renderReview(st, false);

    if (st.status !== "running") {
      document.getElementById("refresh-note").textContent = "分析已结束，已停止轮询。结果保存在 result.json。";
      if (pollTimer) { clearInterval(pollTimer); pollTimer = null; }
      if (st.status === "completed" && !autoSwitched && events.length > 0) {
        autoSwitched = true;
        setView("review");
      }
    }
  }
  function poll() {
    var s = document.createElement("script");
    s.src = "__STATE_JS_NAME__?t=" + Date.now();
    s.onload = function () { if (s.parentNode) s.parentNode.removeChild(s); renderProgress(window.__CLIPHOOP_PROGRESS_STATE__); };
    s.onerror = function () { if (s.parentNode) s.parentNode.removeChild(s); };
    document.head.appendChild(s);
  }

  loadAnnotations(latestState);
  document.getElementById("nav-progress").addEventListener("click", function () { setView("progress"); });
  document.getElementById("nav-review").addEventListener("click", function () { setView("review"); });
  document.getElementById("mtab-progress").addEventListener("click", function () { setView("progress"); });
  document.getElementById("mtab-review").addEventListener("click", function () { setView("review"); });
  document.getElementById("btn-goto-review").addEventListener("click", function () { setView("review"); });
  document.getElementById("view-mode-grid").addEventListener("click", function () { setLayoutMode("grid"); });
  document.getElementById("view-mode-list").addEventListener("click", function () { setLayoutMode("list"); });
  document.querySelectorAll(".utabs .utab[data-filter]").forEach(function (tab) {
    tab.addEventListener("click", function () {
      statusFilter = tab.dataset.filter;
      document.querySelectorAll(".utabs .utab[data-filter]").forEach(function (t) { t.classList.toggle("active", t === tab); });
      applyFilters();
    });
  });
  document.getElementById("r-search").addEventListener("input", applyFilters);
  document.getElementById("r-group").addEventListener("change", applyFilters);
  function exportAi() {
    downloadJson(buildAiReviewPayload(latestState), "ai_review_manifest.json");
    toast("已导出 ai_review_manifest.json");
  }
  document.getElementById("btn-export-ai").addEventListener("click", exportAi);
  document.getElementById("top-export-ai").addEventListener("click", exportAi);
  document.getElementById("btn-export-review").addEventListener("click", function () {
    downloadJson(buildAiReviewPayload(latestState), "review_results.json");
    toast("已导出 review_results.json");
  });
  document.getElementById("btn-copy-ai").addEventListener("click", function () {
    var txt = document.getElementById("ai-cmd-box").textContent || "";
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(txt).then(function () { toast("已复制复核指令"); }).catch(function () { toast("请手动复制下方指令"); });
    } else toast("请手动复制下方指令");
  });
  document.getElementById("btn-reset").addEventListener("click", function () {
    if (!window.confirm("确定重置本页所有判定、标签和分组修改吗？")) return;
    annotations = {};
    try { localStorage.removeItem(storageKey(latestState)); } catch (_) {}
    renderReview(latestState, true);
    toast("已重置标注");
  });
  document.getElementById("r-import").addEventListener("change", async function (ev) {
    var file = ev.target.files && ev.target.files[0];
    if (!file) return;
    try {
      var parsed = JSON.parse(await file.text());
      var arr = Array.isArray(parsed) ? parsed : (parsed.items || parsed.events || parsed.clips || []);
      arr.forEach(function (item) {
        if (!item) return;
        var match = reviewItems.find(function (r) { return (item.index != null && r.index === item.index) || (typeof item.timestamp === "number" && Math.abs(r.timestamp - item.timestamp) < 0.15); });
        if (!match) return;
        var a = getAnn(match);
        if (item.reviewVerdict === "correct" || item.reviewVerdict === "wrong" || item.reviewVerdict === "unset") a.reviewVerdict = item.reviewVerdict;
        if (Array.isArray(item.tags)) a.tags = item.tags.filter(function (t) { return typeof t === "string" && t.trim(); });
        if (typeof item.groupId === "string") a.groupId = item.groupId;
      });
      saveAnnotations(latestState);
      renderReview(latestState, true);
      toast("已导入标注");
    } catch (err) { window.alert("导入失败：" + err.message); }
  });
  document.addEventListener("keydown", function (e) {
    if (activeView !== "review") return;
    var tag = (e.target && e.target.tagName) ? e.target.tagName.toLowerCase() : "";
    if (tag === "input" || tag === "textarea" || tag === "select") return;
    var vis = filteredIndices();
    if (!vis.length) return;
    if (e.key === "ArrowRight" || e.key === "j" || e.key === "J") { e.preventDefault(); selectCard(vis[(vis.indexOf(selectedIdx) + 1) % vis.length], true); }
    else if (e.key === "ArrowLeft" || e.key === "k" || e.key === "K") { e.preventDefault(); selectCard(vis[(vis.indexOf(selectedIdx) - 1 + vis.length) % vis.length], true); }
    else if (e.key === " ") {
      e.preventDefault();
      var v = document.querySelector('#r-grid .r-card[data-idx="' + selectedIdx + '"] video');
      if (v) { if (v.paused) v.play().catch(function () {}); else v.pause(); }
    }
    else if (e.key === "1" || e.key === "y" || e.key === "Y") { e.preventDefault(); setVerdict(selectedIdx, "correct"); }
    else if (e.key === "2" || e.key === "n" || e.key === "N") { e.preventDefault(); setVerdict(selectedIdx, "wrong"); }
    else if (e.key === "0") { e.preventDefault(); setVerdict(selectedIdx, "unset"); }
    else if (e.key === "r" || e.key === "R") { e.preventDefault(); seekToGoal(selectedIdx); }
  });

  renderProgress(latestState);
  if (latestState && latestState.status === "running") pollTimer = setInterval(poll, 1000);
})();
</script>
</body>
</html>
"#####;
    Ok(template
        .replace("__LOGO_DATA_URI__", &logo_uri)
        .replace("__TITLE__", &escaped_title)
        .replace("__INITIAL_JSON__", &initial_json)
        .replace("__STATE_JS_NAME__", STATE_JS_NAME))
}

fn html_escape(input: &str) -> String {
    input
        .replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
        .replace('\'', "&#39;")
}

/// Manages `state.json`, `progress-state.js`, `progress.html`, and `analyze.log` inside a job dir.
pub struct JobProgressReporter {
    pub job_dir: PathBuf,
    pub state_path: PathBuf,
    pub state_js_path: PathBuf,
    pub html_path: PathBuf,
    pub log_path: PathBuf,
    pub result_path: PathBuf,
    started_instant: Instant,
    last_flush: Instant,
    min_flush_interval: Duration,
    state: JobState,
}

impl JobProgressReporter {
    pub fn init_with_ai_mode(
        job_dir: &Path,
        video: &Path,
        mode: &str,
        ai_decision: bool,
        ai_mode: &str,
        pid: Option<u32>,
    ) -> Result<Self, String> {
        let abs_dir = if job_dir.is_absolute() {
            job_dir.to_path_buf()
        } else {
            std::env::current_dir()
                .map_err(|e| format!("failed to resolve cwd: {e}"))?
                .join(job_dir)
        };
        fs::create_dir_all(&abs_dir)
            .map_err(|e| format!("cannot create job dir {}: {e}", abs_dir.display()))?;

        let state_path = abs_dir.join(STATE_FILE_NAME);
        let state_js_path = abs_dir.join(STATE_JS_NAME);
        let html_path = abs_dir.join(PROGRESS_HTML_NAME);
        let log_path = abs_dir.join(LOG_FILE_NAME);
        let result_path = abs_dir.join(RESULT_FILE_NAME);

        let now = unix_now();
        let state = JobState {
            schema_version: 1,
            job_dir: abs_dir.display().to_string(),
            pid,
            status: "running".to_string(),
            stage: "starting".to_string(),
            stage_label: stage_label_cn("starting").to_string(),
            progress: 0.0,
            percent: 0,
            activity: "正在初始化分析任务".to_string(),
            video: video.display().to_string(),
            mode: mode.to_string(),
            ai_decision,
            ai_mode: ai_mode.to_string(),
            frames_read: 0,
            frames_inferred: 0,
            made_count: 0,
            ambiguous_count: 0,
            events_count: 0,
            elapsed_seconds: 0.0,
            started_at_unix: now,
            updated_at_unix: now,
            state_path: state_path.display().to_string(),
            log_path: log_path.display().to_string(),
            progress_html: html_path.display().to_string(),
            result_path: result_path.display().to_string(),
            ai_counters: None,
            events: Vec::new(),
            error: None,
        };

        let mut reporter = Self {
            job_dir: abs_dir,
            state_path,
            state_js_path,
            html_path,
            log_path,
            result_path,
            started_instant: Instant::now(),
            last_flush: Instant::now() - Duration::from_secs(10),
            min_flush_interval: Duration::from_millis(500),
            state,
        };
        reporter.write_html()?;
        reporter.flush(true)?;
        reporter.append_log("starting", "job initialized");
        Ok(reporter)
    }

    pub fn state(&self) -> &JobState {
        &self.state
    }

    pub fn set_pid(&mut self, pid: u32) -> Result<(), String> {
        self.state.pid = Some(pid);
        self.flush(true)
    }

    pub fn set_stage(&mut self, stage: &str, progress: f64, activity: impl Into<String>) {
        let act = activity.into();
        self.state.stage = stage.to_string();
        self.state.stage_label = stage_label_cn(stage).to_string();
        self.state.progress = progress.clamp(0.0, 1.0);
        self.state.percent = (self.state.progress * 100.0).round() as u32;
        self.state.activity = act.clone();
        self.append_log(stage, &act);
        let _ = self.flush(true);
    }

    pub fn update_pipeline_progress(
        &mut self,
        frames_read: usize,
        frames_inferred: usize,
        timestamp: f64,
        raw_progress: f64,
    ) {
        let scaled = if self.state.ai_decision {
            raw_progress.clamp(0.0, 1.0) * 0.65
        } else {
            raw_progress.clamp(0.0, 1.0) * 0.96
        };
        self.state.stage = "detecting".to_string();
        self.state.stage_label = stage_label_cn("detecting").to_string();
        self.state.frames_read = frames_read;
        self.state.frames_inferred = frames_inferred;
        self.state.progress = scaled;
        self.state.percent = (scaled * 100.0).round() as u32;
        self.state.activity = format!(
            "端侧检测进度 {}%（{:.1}s，已推理 {} 帧）",
            (raw_progress.clamp(0.0, 1.0) * 100.0).round() as u32,
            timestamp,
            frames_inferred
        );
        let _ = self.flush(false);
    }

    /// Updates live progress for the wide-recall ball scan (8 fps sampling between start and end).
    pub fn update_scan_progress(
        &mut self,
        frames: usize,
        hits: usize,
        timestamp: f64,
        range_start: f64,
        range_end: f64,
    ) {
        let span = (range_end - range_start).max(1e-6);
        let raw = ((timestamp - range_start) / span).clamp(0.0, 1.0);
        let scaled = 0.05 + raw * 0.60;
        self.state.stage = "scanning".to_string();
        self.state.stage_label = stage_label_cn("scanning").to_string();
        self.state.frames_read = frames;
        self.state.frames_inferred = frames;
        self.state.progress = scaled;
        self.state.percent = (scaled * 100.0).round() as u32;
        self.state.activity = format!(
            "宽召回扫球进度 {}%（{:.1}s，已扫 {} 帧，触发 {} 次）",
            (raw * 100.0).round() as u32,
            timestamp,
            frames,
            hits
        );
        let _ = self.flush(false);
    }

    pub fn record_event(&mut self, item: ProgressEventItem) {
        if item.status == "confirmed" {
            self.state.made_count += 1;
        } else {
            self.state.ambiguous_count += 1;
        }
        self.state.events_count += 1;
        if self.state.events.len() < MAX_EVENTS_IN_STATE {
            self.state.events.push(item);
        }
        let _ = self.flush(false);
    }

    pub fn replace_final_events(
        &mut self,
        events: Vec<ProgressEventItem>,
        made_count: usize,
        ambiguous_count: usize,
        ai_counters: Option<ProgressAiCounters>,
    ) {
        self.state.made_count = made_count;
        self.state.ambiguous_count = ambiguous_count;
        self.state.events_count = events.len();
        self.state.events = events.into_iter().take(MAX_EVENTS_IN_STATE).collect();
        self.state.ai_counters = ai_counters;
        let _ = self.flush(true);
    }

    pub fn mark_completed(&mut self) -> Result<(), String> {
        self.state.status = "completed".to_string();
        self.state.stage = "completed".to_string();
        self.state.stage_label = stage_label_cn("completed").to_string();
        self.state.progress = 1.0;
        self.state.percent = 100;
        self.state.activity = format!(
            "分析完成：确认 {} 个进球，存疑 {} 个",
            self.state.made_count, self.state.ambiguous_count
        );
        self.append_log("completed", &self.state.activity.clone());
        self.flush(true)?;
        self.write_html()
    }

    pub fn mark_failed(&mut self, err: &str) -> Result<(), String> {
        self.state.status = "failed".to_string();
        self.state.stage = "failed".to_string();
        self.state.stage_label = stage_label_cn("failed").to_string();
        self.state.activity = "分析失败".to_string();
        self.state.error = Some(err.to_string());
        self.append_log("failed", err);
        self.flush(true)?;
        self.write_html()
    }

    pub fn append_log(&self, stage: &str, message: &str) {
        let line = format!("[{}][{}] {}\n", unix_now(), stage, message);
        if let Ok(mut f) = OpenOptions::new()
            .create(true)
            .append(true)
            .open(&self.log_path)
        {
            let _ = f.write_all(line.as_bytes());
        }
        eprintln!("[cliphoop:{stage}] {message}");
    }

    fn write_html(&self) -> Result<(), String> {
        let html = render_progress_html(&self.state)?;
        write_atomic(&self.html_path, html.as_bytes())
    }

    fn flush(&mut self, force: bool) -> Result<(), String> {
        let now_inst = Instant::now();
        if !force && now_inst.duration_since(self.last_flush) < self.min_flush_interval {
            return Ok(());
        }
        self.last_flush = now_inst;
        self.state.elapsed_seconds =
            (self.started_instant.elapsed().as_secs_f64() * 10.0).round() / 10.0;
        self.state.updated_at_unix = unix_now();

        let json_bytes = serde_json::to_vec_pretty(&self.state)
            .map_err(|e| format!("failed to serialize state.json: {e}"))?;
        write_atomic(&self.state_path, &json_bytes)?;

        let js_payload = format!(
            "window.__CLIPHOOP_PROGRESS_STATE__ = {};\n",
            String::from_utf8_lossy(&json_bytes)
        );
        write_atomic(&self.state_js_path, js_payload.as_bytes())?;
        Ok(())
    }
}

/// Checks whether a background worker PID is still alive (cross-platform, zero extra crates).
pub fn is_pid_alive(pid: u32) -> bool {
    if pid == 0 {
        return false;
    }
    #[cfg(unix)]
    {
        Command::new("kill")
            .args(["-0", &pid.to_string()])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .map(|s| s.success())
            .unwrap_or(true)
    }
    #[cfg(windows)]
    {
        let filter = format!("PID eq {pid}");
        Command::new("tasklist")
            .args(["/FI", &filter, "/NH"])
            .stdin(Stdio::null())
            .stderr(Stdio::null())
            .output()
            .map(|out| String::from_utf8_lossy(&out.stdout).contains(&pid.to_string()))
            .unwrap_or(true)
    }
    #[cfg(not(any(unix, windows)))]
    {
        let _ = pid;
        false
    }
}

/// Terminates a background worker PID cleanly.
pub fn terminate_pid(pid: u32) -> Result<(), String> {
    if pid == 0 {
        return Ok(());
    }
    #[cfg(unix)]
    {
        let status = Command::new("kill")
            .args(["-TERM", &pid.to_string()])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .status()
            .map_err(|e| format!("failed to run kill for pid {pid}: {e}"))?;
        if !status.success() && is_pid_alive(pid) {
            return Err(format!("failed to terminate worker pid {pid}"));
        }
        Ok(())
    }
    #[cfg(windows)]
    {
        let out = Command::new("taskkill")
            .args(["/PID", &pid.to_string(), "/T", "/F"])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .output()
            .map_err(|e| format!("failed to run taskkill for pid {pid}: {e}"))?;
        if !out.status.success() && is_pid_alive(pid) {
            let stderr = String::from_utf8_lossy(&out.stderr);
            return Err(format!("taskkill failed for pid {pid}: {}", stderr.trim()));
        }
        Ok(())
    }
    #[cfg(not(any(unix, windows)))]
    {
        Err(format!("unsupported platform for killing pid {pid}"))
    }
}

/// Reads `<job-dir>/state.json` and reconciles orphaned dead worker PIDs.
pub fn read_job_state(job_dir: &Path) -> Result<JobState, String> {
    let state_path = if job_dir.is_file() {
        job_dir.to_path_buf()
    } else {
        job_dir.join(STATE_FILE_NAME)
    };
    if !state_path.is_file() {
        return Err(format!(
            "job state not found at {} (pass the --out-dir directory of a running or finished analyze job)",
            state_path.display()
        ));
    }
    let raw = fs::read_to_string(&state_path)
        .map_err(|e| format!("failed to read {}: {e}", state_path.display()))?;
    let mut state: JobState = serde_json::from_str(&raw)
        .map_err(|e| format!("failed to parse {}: {e}", state_path.display()))?;

    if state.status == "running" {
        if let Some(pid) = state.pid {
            if !is_pid_alive(pid) {
                // Re-read once in case the worker exited cleanly right between read and pid check.
                if let Ok(fresh_raw) = fs::read_to_string(&state_path) {
                    if let Ok(fresh) = serde_json::from_str::<JobState>(&fresh_raw) {
                        if fresh.is_terminal() {
                            return Ok(fresh);
                        }
                    }
                }
                state.status = "failed".to_string();
                state.stage = "failed".to_string();
                state.stage_label = stage_label_cn("failed").to_string();
                state.activity = "后台任务异常退出".to_string();
                state.error = Some(format!(
                    "background worker process (pid={pid}) exited unexpectedly; inspect {}",
                    state.log_path
                ));
                state.updated_at_unix = unix_now();
                if let Ok(bytes) = serde_json::to_vec_pretty(&state) {
                    let _ = write_atomic(&state_path, &bytes);
                    let js_path = state_path.with_file_name(STATE_JS_NAME);
                    let js = format!(
                        "window.__CLIPHOOP_PROGRESS_STATE__ = {};\n",
                        String::from_utf8_lossy(&bytes)
                    );
                    let _ = write_atomic(&js_path, js.as_bytes());
                }
            }
        }
    }
    Ok(state)
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WaitJobReport {
    pub schema_version: u32,
    pub job_dir: String,
    pub status: String,
    pub timed_out: bool,
    pub state: JobState,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub result: Option<Value>,
}

/// Polls `<job-dir>/state.json` until terminal status or optional timeout.
pub fn wait_for_job(
    job_dir: &Path,
    timeout_secs: Option<f64>,
    poll_ms: u64,
) -> Result<WaitJobReport, String> {
    let deadline = timeout_secs.map(|s| Instant::now() + Duration::from_secs_f64(s.max(0.0)));
    let poll_dur = Duration::from_millis(poll_ms.clamp(25, 10_000));
    let mut last_key: Option<(String, String, u32, String)> = None;

    loop {
        let state = read_job_state(job_dir)?;
        let key = (
            state.status.clone(),
            state.stage.clone(),
            state.percent,
            state.activity.clone(),
        );
        if last_key.as_ref() != Some(&key) {
            eprintln!(
                "[wait] status={} stage={} ({}%) {}",
                state.status, state.stage, state.percent, state.activity
            );
            last_key = Some(key);
        }

        if state.is_terminal() {
            let result = if state.status == "completed" {
                let rp = Path::new(&state.result_path);
                if rp.is_file() {
                    fs::read_to_string(rp)
                        .ok()
                        .and_then(|s| serde_json::from_str::<Value>(&s).ok())
                } else {
                    None
                }
            } else {
                None
            };
            return Ok(WaitJobReport {
                schema_version: 1,
                job_dir: state.job_dir.clone(),
                status: state.status.clone(),
                timed_out: false,
                state,
                result,
            });
        }

        if let Some(dl) = deadline {
            if Instant::now() >= dl {
                return Ok(WaitJobReport {
                    schema_version: 1,
                    job_dir: state.job_dir.clone(),
                    status: state.status.clone(),
                    timed_out: true,
                    state,
                    result: None,
                });
            }
        }

        std::thread::sleep(poll_dur);
    }
}

/// Cancels a running background job and records `"cancelled"` in `state.json`.
pub fn cancel_job(job_dir: &Path) -> Result<JobState, String> {
    let mut state = read_job_state(job_dir)?;
    if state.is_terminal() {
        return Ok(state);
    }
    if let Some(pid) = state.pid {
        terminate_pid(pid)?;
    }
    state.status = "cancelled".to_string();
    state.stage = "cancelled".to_string();
    state.stage_label = stage_label_cn("cancelled").to_string();
    state.activity = "任务已手动取消".to_string();
    state.updated_at_unix = unix_now();

    let state_path = PathBuf::from(&state.state_path);
    let bytes = serde_json::to_vec_pretty(&state)
        .map_err(|e| format!("failed to serialize cancelled state: {e}"))?;
    write_atomic(&state_path, &bytes)?;
    let js_path = state_path.with_file_name(STATE_JS_NAME);
    let js = format!(
        "window.__CLIPHOOP_PROGRESS_STATE__ = {};\n",
        String::from_utf8_lossy(&bytes)
    );
    let _ = write_atomic(&js_path, js.as_bytes());
    let html_path = PathBuf::from(&state.progress_html);
    if let Ok(html) = render_progress_html(&state) {
        let _ = write_atomic(&html_path, html.as_bytes());
    }
    Ok(state)
}

/// Launches a detached background copy of `cliphoop analyze` forwarding all flags except `--background`.
pub fn spawn_background_analyze(
    out_dir: &Path,
    video: &Path,
    mode: &str,
    ai_decision: bool,
    ai_mode: &str,
    raw_args: &[String],
) -> Result<JobState, String> {
    let mut reporter =
        JobProgressReporter::init_with_ai_mode(out_dir, video, mode, ai_decision, ai_mode, None)?;
    let exe = std::env::current_exe()
        .map_err(|e| format!("failed to locate current cliphoop executable: {e}"))?;

    // Forward original subcommand args (skip argv[0]), stripping --background and ensuring --out-dir is explicit.
    let mut forwarded: Vec<String> = Vec::new();
    let mut skip_next = false;
    let mut has_out_dir = false;
    for arg in raw_args.iter().skip(1) {
        if skip_next {
            skip_next = false;
            continue;
        }
        if arg == "--background" {
            continue;
        }
        if arg == "--out-dir" || arg.starts_with("--out-dir=") {
            has_out_dir = true;
        }
        forwarded.push(arg.clone());
    }
    if !has_out_dir {
        forwarded.push("--out-dir".to_string());
        forwarded.push(reporter.job_dir.display().to_string());
    }
    forwarded.push("--background-worker".to_string());

    let log_file = OpenOptions::new()
        .create(true)
        .append(true)
        .open(&reporter.log_path)
        .map_err(|e| format!("failed to open log file {}: {e}", reporter.log_path.display()))?;

    let mut cmd = Command::new(&exe);
    cmd.args(&forwarded)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::from(log_file));

    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NEW_PROCESS_GROUP: u32 = 0x0000_0200;
        const DETACHED_PROCESS: u32 = 0x0000_0008;
        cmd.creation_flags(CREATE_NEW_PROCESS_GROUP | DETACHED_PROCESS);
    }

    let child = cmd.spawn().map_err(|e| {
        let msg = format!("failed to spawn background analyze worker: {e}");
        let _ = reporter.mark_failed(&msg);
        msg
    })?;
    let pid = child.id();
    reporter.set_pid(pid)?;
    reporter.set_stage("starting", 0.0, format!("后台分析已启动（PID={pid}）"));
    Ok(reporter.state().clone())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_job_dir(tag: &str) -> PathBuf {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        std::env::temp_dir().join(format!(
            "cliphoop_jobs_test_{tag}_{}_{}",
            std::process::id(),
            nanos
        ))
    }

    #[test]
    fn reporter_writes_state_js_log_and_self_contained_progress_html() {
        let dir = temp_job_dir("reporter");
        let mut rep = JobProgressReporter::init_with_ai_mode(
            &dir,
            Path::new("game.mp4"),
            "fixed",
            true,
            "review",
            Some(std::process::id()),
        )
        .expect("init reporter");

        assert!(rep.state_path.is_file());
        assert!(rep.state_js_path.is_file());
        assert!(rep.html_path.is_file());
        assert!(rep.log_path.is_file());

        rep.set_stage("calibrating", 0.05, "正在自动校准篮筐");
        rep.update_pipeline_progress(120, 40, 4.0, 0.5);
        rep.record_event(ProgressEventItem {
            index: 1,
            timestamp: 12.5,
            start: Some(8.5),
            end: Some(14.5),
            status: "confirmed".to_string(),
            verdict: Some("made".to_string()),
            probability: Some(0.96),
            outcome: Some("made_swish_or_clean".to_string()),
            clip: None,
            evidence: Some(serde_json::json!({"belowZoneFrames": 2, "dropDistance": 0.08})),
        });
        rep.replace_final_events(
            vec![ProgressEventItem {
                index: 1,
                timestamp: 12.5,
                start: Some(8.5),
                end: Some(14.5),
                status: "confirmed".to_string(),
                verdict: Some("made".to_string()),
                probability: Some(0.96),
                outcome: Some("made_swish_or_clean".to_string()),
                clip: None,
                evidence: Some(serde_json::json!({"belowZoneFrames": 2, "dropDistance": 0.08})),
            }],
            1,
            0,
            Some(ProgressAiCounters {
                total: 2,
                confirmed: 1,
                review: 0,
                rejected: 1,
                fallback: 0,
                errors: 0,
            }),
        );
        rep.mark_completed().expect("complete");

        let state = read_job_state(&dir).expect("read state");
        assert_eq!(state.status, "completed");
        assert_eq!(state.percent, 100);
        assert_eq!(state.made_count, 1);
        assert_eq!(state.events.len(), 1);

        let html = fs::read_to_string(&rep.html_path).expect("read html");
        assert!(html.contains("__CLIPHOOP_PROGRESS_STATE__"));
        assert!(html.contains("progress-state.js"));
        assert!(html.contains("game.mp4"));
        assert!(html.contains("tab-review"));
        assert!(html.contains("ai_review_manifest.json"));
        assert!(html.contains("btn-export-ai"));
        assert!(html.contains("dropDistance"));

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn scan_reporter_tracks_scan_stage_and_labels() {
        assert_eq!(stage_label_cn("scanning"), "宽召回扫球");
        assert_eq!(stage_label_cn("cutting"), "切取复核片段");
        assert_eq!(stage_label_cn("evaluating"), "云端裁决");
        let dir = temp_job_dir("scan");
        let mut rep = JobProgressReporter::init_with_ai_mode(
            &dir,
            Path::new("scan.mp4"),
            "fixed",
            true,
            "scan",
            Some(std::process::id()),
        )
        .expect("init scan reporter");
        assert_eq!(rep.state().ai_mode, "scan");
        rep.update_scan_progress(40, 3, 10.0, 0.0, 100.0);
        rep.flush(true).expect("flush scan state");
        let st = read_job_state(&dir).expect("read state");
        assert_eq!(st.stage, "scanning");
        assert_eq!(st.frames_inferred, 40);
        assert_eq!(st.percent, 11);
        assert!(st.activity.contains("宽召回扫球进度"));
        let html = fs::read_to_string(&rep.html_path).expect("read html");
        assert!(html.contains("宽召回扫球 → 云端裁决"));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn wait_returns_result_on_completion_and_times_out_when_running() {
        let dir = temp_job_dir("wait");
        let mut rep = JobProgressReporter::init_with_ai_mode(
            &dir,
            Path::new("match.mp4"),
            "dynamic",
            false,
            "local",
            Some(std::process::id()), // current test process is alive
        )
        .expect("init");

        // Timeout while still running
        let timed = wait_for_job(&dir, Some(0.08), 25).expect("wait timeout");
        assert!(timed.timed_out);
        assert_eq!(timed.status, "running");
        assert!(timed.result.is_none());

        // Write result.json and complete in background thread while wait polls
        let result_path = rep.result_path.clone();
        fs::write(&result_path, r#"{"schemaVersion":1,"summary":{"madeCount":2}}"#).unwrap();
        let handle = std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(60));
            rep.mark_completed().unwrap();
        });

        let done = wait_for_job(&dir, Some(3.0), 25).expect("wait completed");
        handle.join().unwrap();
        assert!(!done.timed_out);
        assert_eq!(done.status, "completed");
        assert_eq!(
            done.result
                .as_ref()
                .and_then(|v| v.get("summary"))
                .and_then(|v| v.get("madeCount"))
                .and_then(Value::as_u64),
            Some(2)
        );

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn status_marks_orphaned_dead_worker_as_failed() {
        let dir = temp_job_dir("orphan");
        // Spawn a tiny process that exits immediately so we have a guaranteed dead PID.
        #[cfg(unix)]
        let dead_pid = {
            let mut child = Command::new("true").spawn().expect("spawn true");
            let id = child.id();
            let _ = child.wait();
            id
        };
        #[cfg(windows)]
        let dead_pid = {
            let mut child = Command::new("cmd")
                .args(["/C", "exit 0"])
                .spawn()
                .expect("spawn cmd");
            let id = child.id();
            let _ = child.wait();
            id
        };

        let _rep = JobProgressReporter::init_with_ai_mode(
            &dir,
            Path::new("crash.mp4"),
            "fixed",
            false,
            "local",
            Some(dead_pid),
        )
        .expect("init");

        let state = read_job_state(&dir).expect("read orphaned state");
        assert_eq!(state.status, "failed");
        assert!(state.error.as_deref().unwrap_or("").contains("exited unexpectedly"));

        let _ = fs::remove_dir_all(&dir);
    }
}
