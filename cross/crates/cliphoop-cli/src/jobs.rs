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
    pub status: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub verdict: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub probability: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub outcome: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub clip: Option<String>,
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

/// Renders a lightweight, self-contained HTML progress page that polls `progress-state.js`
/// without `file://` CORS issues and stops polling automatically once completed/failed/cancelled.
pub fn render_progress_html(initial_state: &JobState) -> Result<String, String> {
    let initial_json = serde_json::to_string(initial_state)
        .map_err(|e| format!("failed to serialize initial progress state: {e}"))?
        .replace("</", "<\\/");
    let title_video = Path::new(&initial_state.video)
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("ClipHoop Analysis");
    let escaped_title = html_escape(title_video);

    Ok(format!(
        r#"<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1" />
<title>ClipHoop 实时进度 · {escaped_title}</title>
<style>
:root {{
  --bg: #faf7f2;
  --card: #ffffff;
  --border: #e7dfd4;
  --text: #1c1917;
  --muted: #6b6259;
  --accent: #ea580c;
  --accent-soft: #fff1e6;
  --ok: #15803d;
  --ok-soft: #ecfdf3;
  --warn: #b45309;
  --warn-soft: #fef3c7;
  --bad: #b91c1c;
  --bad-soft: #fee2e2;
}}
* {{ box-sizing: border-box; }}
body {{
  margin: 0;
  font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang SC", "Microsoft YaHei", sans-serif;
  background: var(--bg);
  color: var(--text);
  line-height: 1.5;
}}
.wrap {{ max-width: 960px; margin: 28px auto; padding: 0 20px 48px; }}
.card {{
  background: var(--card);
  border: 1px solid var(--border);
  border-radius: 16px;
  padding: 20px 24px;
  margin-bottom: 16px;
  box-shadow: 0 2px 10px rgba(28, 25, 23, 0.04);
}}
header {{ display: flex; justify-content: space-between; align-items: flex-start; gap: 16px; flex-wrap: wrap; }}
h1 {{ margin: 0; font-size: 20px; font-weight: 700; }}
.sub {{ color: var(--muted); font-size: 13px; margin-top: 4px; word-break: break-all; }}
.badge {{
  display: inline-flex; align-items: center; gap: 6px;
  padding: 5px 12px; border-radius: 999px; font-size: 13px; font-weight: 600;
  background: var(--accent-soft); color: var(--accent);
}}
.badge.completed {{ background: var(--ok-soft); color: var(--ok); }}
.badge.failed {{ background: var(--bad-soft); color: var(--bad); }}
.badge.cancelled {{ background: var(--warn-soft); color: var(--warn); }}
.progress-head {{ display: flex; justify-content: space-between; align-items: baseline; margin: 16px 0 8px; }}
.stage {{ font-weight: 600; font-size: 15px; }}
.pct {{ font-size: 22px; font-weight: 700; color: var(--accent); font-variant-numeric: tabular-nums; }}
.bar {{ height: 10px; border-radius: 999px; background: #efe9e0; overflow: hidden; }}
.bar-fill {{ height: 100%; width: 0%; background: linear-gradient(90deg, #f97316, #ea580c); transition: width 0.25s ease; }}
.activity {{ margin-top: 10px; font-size: 13px; color: var(--muted); }}
.stats {{ display: grid; grid-template-columns: repeat(auto-fit, minmax(140px, 1fr)); gap: 12px; margin-top: 16px; }}
.stat {{ background: #fdfbf8; border: 1px solid var(--border); border-radius: 12px; padding: 12px 14px; }}
.stat-label {{ font-size: 12px; color: var(--muted); }}
.stat-val {{ font-size: 18px; font-weight: 700; margin-top: 2px; font-variant-numeric: tabular-nums; }}
.error-box {{
  display: none; margin-top: 14px; padding: 12px 14px; border-radius: 10px;
  background: var(--bad-soft); color: var(--bad); font-size: 13px; white-space: pre-wrap;
}}
h2 {{ margin: 0 0 12px; font-size: 16px; }}
.chips {{ display: flex; flex-wrap: wrap; gap: 8px; margin-bottom: 12px; }}
.chip {{
  padding: 4px 10px; border-radius: 999px; font-size: 12px; font-weight: 600;
  background: #f5f0e8; color: var(--text);
}}
.chip.ok {{ background: var(--ok-soft); color: var(--ok); }}
.chip.warn {{ background: var(--warn-soft); color: var(--warn); }}
.chip.bad {{ background: var(--bad-soft); color: var(--bad); }}
table {{ width: 100%; border-collapse: collapse; font-size: 13px; }}
th, td {{ text-align: left; padding: 9px 10px; border-bottom: 1px solid #f0eae1; }}
th {{ color: var(--muted); font-weight: 600; font-size: 12px; }}
.empty {{ color: var(--muted); font-size: 13px; padding: 12px 0; }}
.footer {{ color: var(--muted); font-size: 12px; text-align: center; margin-top: 12px; }}
</style>
</head>
<body>
<div class="wrap">
  <section class="card">
    <header>
      <div>
        <h1>ClipHoop 篮球精彩瞬间分析</h1>
        <div class="sub" id="video-path"></div>
      </div>
      <span class="badge" id="status-badge">运行中</span>
    </header>
    <div class="progress-head">
      <span class="stage" id="stage-label">启动中</span>
      <span class="pct" id="progress-pct">0%</span>
    </div>
    <div class="bar"><div class="bar-fill" id="progress-fill"></div></div>
    <div class="activity" id="activity-text">准备开始分析…</div>
    <div class="error-box" id="error-box"></div>
    <div class="stats">
      <div class="stat"><div class="stat-label">确认进球</div><div class="stat-val" id="stat-made">0</div></div>
      <div class="stat"><div class="stat-label">存疑候选</div><div class="stat-val" id="stat-ambig">0</div></div>
      <div class="stat"><div class="stat-label">已推理帧</div><div class="stat-val" id="stat-frames">0</div></div>
      <div class="stat"><div class="stat-label">已用时</div><div class="stat-val" id="stat-elapsed">0 秒</div></div>
      <div class="stat"><div class="stat-label">模式</div><div class="stat-val" id="stat-mode">-</div></div>
    </div>
  </section>

  <section class="card" id="ai-card" style="display:none;">
    <h2>AI 云端复核进度</h2>
    <div class="chips" id="ai-chips"></div>
  </section>

  <section class="card">
    <h2>已检出片段（实时）</h2>
    <div id="events-empty" class="empty">正在分析视频，检出进球后会实时显示在此处。</div>
    <table id="events-table" style="display:none;">
      <thead>
        <tr>
          <th>#</th>
          <th>时间戳</th>
          <th>状态</th>
          <th>置信度 / 判定</th>
        </tr>
      </thead>
      <tbody id="events-tbody"></tbody>
    </table>
  </section>

  <div class="footer" id="refresh-note">页面每 1 秒自动刷新状态，分析结束后自动停止刷新。</div>
</div>

<script>
window.__CLIPHOOP_PROGRESS_STATE__ = {initial_json};
(function () {{
  var pollTimer = null;
  var statusLabels = {{
    running: "运行中",
    completed: "已完成",
    failed: "失败",
    cancelled: "已取消"
  }};
  function fmtTs(sec) {{
    var v = Math.max(0, Number(sec) || 0);
    var m = Math.floor(v / 60);
    var s = (v % 60).toFixed(1);
    return m + ":" + (Number(s) < 10 ? "0" : "") + s;
  }}
  function fmtElapsed(sec) {{
    var v = Math.max(0, Math.round(Number(sec) || 0));
    var m = Math.floor(v / 60);
    var s = v % 60;
    if (m >= 60) {{
      var h = Math.floor(m / 60);
      return h + " 小时 " + (m % 60) + " 分 " + s + " 秒";
    }}
    return m > 0 ? (m + " 分 " + s + " 秒") : (s + " 秒");
  }}
  function render(st) {{
    if (!st) return;
    document.getElementById("video-path").textContent = st.video || "";
    var badge = document.getElementById("status-badge");
    badge.className = "badge " + (st.status || "running");
    badge.textContent = statusLabels[st.status] || st.status || "运行中";
    document.getElementById("stage-label").textContent = st.stageLabel || st.stage || "";
    var pct = Math.max(0, Math.min(100, Number(st.percent) || 0));
    document.getElementById("progress-pct").textContent = pct + "%";
    document.getElementById("progress-fill").style.width = pct + "%";
    document.getElementById("activity-text").textContent = st.activity || "";
    document.getElementById("stat-made").textContent = String(st.madeCount || 0);
    document.getElementById("stat-ambig").textContent = String(st.ambiguousCount || 0);
    document.getElementById("stat-frames").textContent = String(st.framesInferred || 0);
    document.getElementById("stat-elapsed").textContent = fmtElapsed(st.elapsedSeconds || 0);
    var aiModeLabel = st.aiMode === "scan" ? "宽召回扫球 → 云端裁决" : (st.aiMode === "review" ? "决策模型复核" : "纯本地");
    document.getElementById("stat-mode").textContent = aiModeLabel + " · " + (st.mode || "fixed");

    var errBox = document.getElementById("error-box");
    if (st.error) {{
      errBox.style.display = "block";
      errBox.textContent = "错误：" + st.error;
    }} else {{
      errBox.style.display = "none";
    }}

    var aiCard = document.getElementById("ai-card");
    if (st.aiCounters) {{
      aiCard.style.display = "block";
      var c = st.aiCounters;
      var chips = document.getElementById("ai-chips");
      chips.innerHTML = "";
      [
        ["", "候选 " + (c.total || 0)],
        ["ok", "确认 " + (c.confirmed || 0)],
        ["warn", "存疑 " + (c.review || 0)],
        ["", "拒绝 " + (c.rejected || 0)],
        ["warn", "回退本地 " + (c.fallback || 0)],
        ["bad", "错误 " + (c.errors || 0)]
      ].forEach(function (pair) {{
        var el = document.createElement("span");
        el.className = "chip " + pair[0];
        el.textContent = pair[1];
        chips.appendChild(el);
      }});
    }} else {{
      aiCard.style.display = "none";
    }}

    var events = st.events || [];
    var emptyEl = document.getElementById("events-empty");
    var tableEl = document.getElementById("events-table");
    var tbody = document.getElementById("events-tbody");
    if (!events.length) {{
      emptyEl.style.display = "block";
      tableEl.style.display = "none";
    }} else {{
      emptyEl.style.display = "none";
      tableEl.style.display = "table";
      tbody.innerHTML = "";
      events.forEach(function (ev) {{
        var tr = document.createElement("tr");
        var stChip = ev.status === "confirmed" ? "ok" : "warn";
        var stLabel = ev.status === "confirmed" ? "确认进球" : "存疑";
        var detail = [];
        if (typeof ev.probability === "number") detail.push("p=" + ev.probability.toFixed(2));
        if (ev.outcome) detail.push(ev.outcome);
        else if (ev.verdict) detail.push(ev.verdict);
        tr.innerHTML =
          "<td>#" + String(ev.index).padStart(3, "0") + "</td>" +
          "<td>" + fmtTs(ev.timestamp) + " (" + Number(ev.timestamp).toFixed(2) + "s)</td>" +
          "<td><span class='chip " + stChip + "'>" + stLabel + "</span></td>" +
          "<td>" + (detail.join(" · ") || "-") + "</td>";
        tbody.appendChild(tr);
      }});
    }}

    var note = document.getElementById("refresh-note");
    if (st.status !== "running") {{
      note.textContent = "分析已结束，页面已停止自动刷新。结果保存在 result.json。";
      if (pollTimer) {{
        clearInterval(pollTimer);
        pollTimer = null;
      }}
    }}
  }}

  function poll() {{
    var s = document.createElement("script");
    s.src = "{STATE_JS_NAME}?t=" + Date.now();
    s.onload = function () {{
      if (s.parentNode) s.parentNode.removeChild(s);
      render(window.__CLIPHOOP_PROGRESS_STATE__);
    }};
    s.onerror = function () {{
      if (s.parentNode) s.parentNode.removeChild(s);
    }};
    document.head.appendChild(s);
  }}

  render(window.__CLIPHOOP_PROGRESS_STATE__);
  if (window.__CLIPHOOP_PROGRESS_STATE__ && window.__CLIPHOOP_PROGRESS_STATE__.status === "running") {{
    pollTimer = setInterval(poll, 1000);
  }}
}})();
</script>
</body>
</html>
"#
    ))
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
            status: "confirmed".to_string(),
            verdict: Some("made".to_string()),
            probability: Some(0.96),
            outcome: Some("made_swish_or_clean".to_string()),
            clip: None,
        });
        rep.replace_final_events(
            vec![ProgressEventItem {
                index: 1,
                timestamp: 12.5,
                status: "confirmed".to_string(),
                verdict: Some("made".to_string()),
                probability: Some(0.96),
                outcome: Some("made_swish_or_clean".to_string()),
                clip: None,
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
