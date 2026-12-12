#!/usr/bin/env python3
"""生成进球误检人工审核页。

读取 HighlightClips 的 .clip_metadata.json，把带判定证据（GoalEvidence）的片段
渲染成一个本地 HTML 页面：逐条看视频，勾选「真进球 / 误检 / 不确定」，导出 JSON。

只读元数据与片段，不改动 App 的任何文件。

用法：
    python3 scripts/goal-audit-page.py
    python3 scripts/goal-audit-page.py --clips-dir ~/Movies/HighlightClips --open
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from datetime import datetime
from pathlib import Path

DEFAULT_CLIPS_DIR = Path.home() / "Documents" / "HighlightClips"

OUTCOME_SCORE = {
    "confirmed": 78,
    "trackBroken": 55,
    "ballLost": 45,
    "insufficientDrop": 40,
    "insufficientFrames": 35,
}

OUTCOME_LABEL = {
    "confirmed": "双阶段确认",
    "ballLost": "丢失球轨迹",
    "insufficientFrames": "篮下帧数不足",
    "insufficientDrop": "下落距离不足",
    "trackBroken": "轨迹中断",
}


def goal_score(evidence: dict) -> int:
    """基于 GoalEvidence 的透明启发式评分（0–100，越高越可信）。"""
    outcome = evidence.get("stage2Outcome") or ""
    score = OUTCOME_SCORE.get(outcome, 30)

    if evidence.get("stage1Passed"):
        score += 6
    else:
        score -= 18

    frames = evidence.get("belowZoneFrames")
    if isinstance(frames, (int, float)) and frames > 0:
        score += min(12, int(frames) * 2)

    drop = evidence.get("dropDistance")
    if isinstance(drop, (int, float)):
        if drop >= 0.08:
            score += 8
        elif drop >= 0.05:
            score += 4
        elif drop < 0.02:
            score -= 8

    drift = evidence.get("horizontalDrift")
    if isinstance(drift, (int, float)):
        if drift > 0.15:
            score -= 10
        elif drift > 0.10:
            score -= 5

    offset = evidence.get("entryOffset")
    if isinstance(offset, (int, float)):
        if offset > 0.30:
            score -= 10
        elif offset > 0.20:
            score -= 5

    return max(0, min(100, score))


def score_bin(score: int) -> tuple[str, str]:
    if score < 40:
        return ("high", "高风险")
    if score < 60:
        return ("mid", "中风险")
    if score < 80:
        return ("low", "偏低")
    return ("ok", "高可信")


def fmt(value, digits: int = 3) -> str:
    if isinstance(value, (int, float)):
        return f"{value:.{digits}f}"
    return "—"


def thumb_name(key: str) -> str:
    """与页面里的 JS thumbName() 保持一致。"""
    return re.sub(r"[^a-zA-Z0-9]", "_", key) + ".jpg"


def make_thumb(video: Path, thumb: Path, duration: float | None) -> bool:
    if thumb.exists() and thumb.stat().st_size > 0:
        return True
    if not video.exists():
        return False
    at = min(4.0, max(1.0, (duration or 7.0) * 0.6))
    thumb.parent.mkdir(parents=True, exist_ok=True)
    cmd = [
        "ffmpeg", "-v", "error", "-y",
        "-ss", f"{at:.2f}", "-i", str(video),
        "-frames:v", "1", "-vf", "scale=480:-2",
        "-q:v", "5", str(thumb),
    ]
    try:
        subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except (OSError, subprocess.CalledProcessError):
        return False
    return thumb.exists() and thumb.stat().st_size > 0


def collect_rows(clips_dir: Path) -> list[dict]:
    meta_path = clips_dir / ".clip_metadata.json"
    if not meta_path.exists():
        sys.exit(f"找不到元数据：{meta_path}")
    with meta_path.open(encoding="utf-8") as fh:
        metadata = json.load(fh)

    rows: list[dict] = []
    missing_video = 0
    for key, meta in metadata.items():
        evidence = meta.get("evidence")
        if not isinstance(evidence, dict):
            continue
        video = clips_dir / key
        if not video.exists():
            missing_video += 1
            continue
        session = meta.get("sessionNameOverride") or key.split("/")[0]
        score = goal_score(evidence)
        bucket, bucket_label = score_bin(score)
        rows.append({
            "key": key,
            "session": session,
            "clipNumber": meta.get("clipNumber"),
            "duration": meta.get("duration"),
            "status": meta.get("selectionStatus", "keep"),
            "verdict": meta.get("verdict", "made"),
            "outcome": evidence.get("stage2Outcome") or "",
            "outcomeLabel": OUTCOME_LABEL.get(evidence.get("stage2Outcome"), "未知"),
            "stage1": bool(evidence.get("stage1Passed")),
            "frames": evidence.get("belowZoneFrames"),
            "drop": evidence.get("dropDistance"),
            "drift": evidence.get("horizontalDrift"),
            "offset": evidence.get("entryOffset"),
            "score": score,
            "bucket": bucket,
            "bucketLabel": bucket_label,
            "video": key,
        })

    rows.sort(key=lambda r: (r["score"], r["session"], r["clipNumber"] or 0))
    if missing_video:
        print(f"跳过 {missing_video} 条找不到视频的片段", file=sys.stderr)
    return rows


def build_html(rows: list[dict], clips_dir: Path) -> str:
    data_json = json.dumps(rows, ensure_ascii=False).replace("</", "<\\/")
    generated = datetime.now().strftime("%Y-%m-%d %H:%M")
    return f"""<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>进球误检审核 · {len(rows)} 条</title>
<style>
  :root {{
    --bg:#0f1012; --panel:#17181c; --panel2:#1e2025; --line:rgba(255,255,255,.09);
    --text:#f2f3f5; --muted:#9aa0aa; --accent:#ff7a3d; --green:#30d158;
    --red:#ff453a; --yellow:#ffd60a;
  }}
  * {{ box-sizing:border-box; }}
  body {{ margin:0; background:var(--bg); color:var(--text);
    font:14px/1.5 -apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif; }}
  header {{ position:sticky; top:0; z-index:10; padding:18px 28px 12px;
    background:rgba(15,16,18,.92); backdrop-filter:blur(12px); border-bottom:1px solid var(--line); }}
  h1 {{ margin:0 0 4px; font-size:20px; }}
  .sub {{ color:var(--muted); font-size:12.5px; }}
  .stats {{ display:flex; gap:18px; flex-wrap:wrap; margin-top:12px; font-size:13px; }}
  .stats b {{ font-variant-numeric:tabular-nums; }}
  .stats .ok b {{ color:var(--green); }} .stats .bad b {{ color:var(--red); }}
  .stats .maybe b {{ color:var(--yellow); }}
  .toolbar {{ display:flex; gap:8px; flex-wrap:wrap; align-items:center; margin-top:12px; }}
  .tab {{ padding:5px 12px; border-radius:999px; border:1px solid var(--line);
    background:var(--panel); color:var(--muted); cursor:pointer; font-size:12.5px; }}
  .tab.active {{ background:var(--accent); border-color:var(--accent); color:#1a0d05; font-weight:600; }}
  input[type=search] {{ margin-left:auto; width:220px; padding:6px 10px; border-radius:8px;
    border:1px solid var(--line); background:var(--panel); color:var(--text); font-size:12.5px; }}
  .export {{ padding:6px 14px; border-radius:8px; border:0; background:var(--accent);
    color:#1a0d05; font-weight:600; cursor:pointer; }}
  .export:disabled {{ opacity:.4; cursor:not-allowed; }}
  main {{ padding:12px 28px 60px; display:flex; flex-direction:column; gap:8px; }}
  .row {{ display:grid; grid-template-columns:150px 1fr auto; gap:14px; align-items:center;
    background:var(--panel); border:1px solid var(--line); border-radius:12px; padding:10px; }}
  .row.judged-true {{ border-left:3px solid var(--green); }}
  .row.judged-false {{ border-left:3px solid var(--red); }}
  .row.judged-unsure {{ border-left:3px solid var(--yellow); }}
  .thumb {{ position:relative; width:150px; height:84px; border-radius:8px; overflow:hidden;
    background:#000; cursor:pointer; }}
  .thumb img {{ width:100%; height:100%; object-fit:cover; display:block; }}
  .thumb .play {{ position:absolute; inset:0; display:flex; align-items:center; justify-content:center;
    color:#fff; font-size:22px; text-shadow:0 2px 8px #000; }}
  .meta-line {{ display:flex; gap:8px; align-items:center; flex-wrap:wrap; margin-bottom:5px; }}
  .clip {{ font-weight:600; font-size:14px; }}
  .session {{ color:var(--muted); font-size:12px; }}
  .score {{ padding:2px 8px; border-radius:999px; font-size:11.5px; font-weight:700;
    font-variant-numeric:tabular-nums; }}
  .score.high {{ background:rgba(255,69,58,.18); color:#ff8a80; }}
  .score.mid {{ background:rgba(255,214,10,.15); color:#ffe066; }}
  .score.low {{ background:rgba(255,122,61,.16); color:#ffb08a; }}
  .score.ok {{ background:rgba(48,209,88,.16); color:#7ee2a0; }}
  .chips {{ display:flex; gap:6px; flex-wrap:wrap; }}
  .chip {{ font-size:11px; color:var(--muted); background:var(--panel2);
    border:1px solid var(--line); padding:2px 7px; border-radius:6px; }}
  .chip b {{ color:#d8dbe0; font-weight:600; font-variant-numeric:tabular-nums; }}
  .actions {{ display:flex; gap:6px; }}
  .actions button {{ min-width:86px; padding:8px 10px; border-radius:8px; cursor:pointer;
    border:1px solid var(--line); background:var(--panel2); color:var(--text); font-size:12.5px; }}
  .actions button.sel-true {{ background:var(--green); color:#06220d; border-color:var(--green); font-weight:700; }}
  .actions button.sel-false {{ background:var(--red); color:#2a0603; border-color:var(--red); font-weight:700; }}
  .actions button.sel-unsure {{ background:var(--yellow); color:#2a2200; border-color:var(--yellow); font-weight:700; }}
  .empty {{ color:var(--muted); text-align:center; padding:60px 0; }}
  dialog {{ border:1px solid var(--line); border-radius:14px; background:#000; padding:0;
    max-width:min(1100px,92vw); width:fit-content; }}
  dialog::backdrop {{ background:rgba(0,0,0,.75); }}
  dialog video {{ display:block; max-width:90vw; max-height:80vh; background:#000; }}
  .dialog-bar {{ display:flex; justify-content:space-between; align-items:center;
    padding:8px 12px; color:var(--muted); font-size:12.5px; }}
  .dialog-bar button {{ background:var(--panel2); color:var(--text); border:1px solid var(--line);
    border-radius:7px; padding:5px 12px; cursor:pointer; }}
  footer {{ position:fixed; right:24px; bottom:18px; color:var(--muted); font-size:11.5px; }}
</style>
</head>
<body>
<header>
  <h1>进球误检审核</h1>
  <div class="sub">共 <b>{len(rows)}</b> 条带判定证据的片段。建议从低分开始：看视频后勾选「真进球 / 误检 / 不确定」。数据只存在本机浏览器，导出 JSON 后交给 Claude 统计误检率。</div>
  <div class="stats">
    <span>已判 <b id="judged">0</b> / {len(rows)}</span>
    <span class="ok">真进球 <b id="cTrue">0</b></span>
    <span class="bad">误检 <b id="cFalse">0</b></span>
    <span class="maybe">不确定 <b id="cUnsure">0</b></span>
    <span>当前误检率 <b id="fpRate">—</b></span>
  </div>
  <div class="toolbar">
    <button class="tab active" data-filter="all">全部</button>
    <button class="tab" data-filter="todo">待判定</button>
    <button class="tab" data-filter="true">真进球</button>
    <button class="tab" data-filter="false">误检</button>
    <button class="tab" data-filter="unsure">不确定</button>
    <button class="tab" data-filter="high">高风险分箱</button>
    <input type="search" id="search" placeholder="搜索场次 / 编号">
    <button class="export" id="export" disabled>导出判定 JSON</button>
  </div>
</header>
<main id="list"></main>
<dialog id="player">
  <div class="dialog-bar">
    <span id="playerTitle"></span>
    <button id="closePlayer">关闭 Esc</button>
  </div>
  <video id="video" controls playsinline></video>
</dialog>
<footer>生成于 {generated} · 本地文件 {clips_dir}</footer>
<script>
const ROWS = {data_json};
const STORE_KEY = "goal-audit-labels-v1";
let labels = {{}};
try {{ labels = JSON.parse(localStorage.getItem(STORE_KEY) || "{{}}") || {{}}; }} catch (e) {{ labels = {{}}; }}
let filter = "all";
let query = "";
let activeKey = null;

const list = document.getElementById("list");
const player = document.getElementById("player");
const video = document.getElementById("video");

function esc(s) {{
  return String(s == null ? "" : s).replace(/[&<>"']/g, c => ({{"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}}[c]));
}}

function statusOf(row) {{ return labels[row.key] || ""; }}

function visible(row) {{
  const st = statusOf(row);
  if (filter === "todo" && st) return false;
  if (filter === "true" && st !== "true") return false;
  if (filter === "false" && st !== "false") return false;
  if (filter === "unsure" && st !== "unsure") return false;
  if (filter === "high" && row.bucket !== "high") return false;
  if (query) {{
    const hay = (row.session + " " + (row.clipNumber ?? "")).toLowerCase();
    if (!hay.includes(query)) return false;
  }}
  return true;
}}

function render() {{
  const rows = ROWS.filter(visible);
  if (!rows.length) {{
    list.innerHTML = '<div class="empty">没有符合条件的片段</div>';
  }} else {{
    list.innerHTML = rows.map(row => {{
      const st = statusOf(row);
      const cls = st ? " judged-" + st : "";
      return `
      <section class="row${{cls}}" data-key="${{esc(row.key)}}">
        <div class="thumb" data-open="${{esc(row.key)}}">
          <img loading="lazy" src=".goal-audit/thumbs/${{esc(thumbName(row.key))}}" alt="">
          <div class="play">▶</div>
        </div>
        <div>
          <div class="meta-line">
            <span class="clip">#${{esc(row.clipNumber ?? "?")}}</span>
            <span class="session">${{esc(row.session)}} · ${{esc(row.duration ? row.duration + "s" : "")}}</span>
            <span class="score ${{row.bucket}}">${{row.score}} 分 · ${{row.bucketLabel}}</span>
            <span class="chip">${{esc(row.outcomeLabel)}}</span>
            <span class="chip">审核状态 <b>${{esc(statusLabel(row.status))}}</b></span>
          </div>
          <div class="chips">
            <span class="chip">阶段1 <b>${{row.stage1 ? "通过" : "跳过"}}</b></span>
            <span class="chip">篮下帧 <b>${{esc(row.frames ?? "—")}}</b></span>
            <span class="chip">下落 <b>${{fmtNum(row.drop)}}</b></span>
            <span class="chip">水平漂移 <b>${{fmtNum(row.drift)}}</b></span>
            <span class="chip">入框偏移 <b>${{fmtNum(row.offset)}}</b></span>
          </div>
        </div>
        <div class="actions">
          <button data-judge="true" class="${{st === "true" ? "sel-true" : ""}}">✓ 真进球</button>
          <button data-judge="false" class="${{st === "false" ? "sel-false" : ""}}">✗ 误检</button>
          <button data-judge="unsure" class="${{st === "unsure" ? "sel-unsure" : ""}}">? 不确定</button>
        </div>
      </section>`;
    }}).join("");
  }}
  updateStats();
}}

function thumbName(key) {{
  // 与生成脚本保持一致：md5(key).jpg
  return key.replace(/[^a-zA-Z0-9]/g, "_") + ".jpg";
}}

function fmtNum(v) {{
  return (typeof v === "number") ? v.toFixed(3) : "—";
}}

function statusLabel(s) {{
  return ({{keep:"保留", pending:"待确认", excluded:"已排除"}})[s] || s;
}}

function updateStats() {{
  let t = 0, f = 0, u = 0;
  for (const row of ROWS) {{
    const st = labels[row.key];
    if (st === "true") t++;
    else if (st === "false") f++;
    else if (st === "unsure") u++;
  }}
  document.getElementById("judged").textContent = t + f + u;
  document.getElementById("cTrue").textContent = t;
  document.getElementById("cFalse").textContent = f;
  document.getElementById("cUnsure").textContent = u;
  document.getElementById("fpRate").textContent =
    (t + f) ? (f / (t + f) * 100).toFixed(1) + "%" : "—";
  document.getElementById("export").disabled = (t + f + u) === 0;
}}

function setLabel(key, value) {{
  if (labels[key] === value) delete labels[key];
  else labels[key] = value;
  localStorage.setItem(STORE_KEY, JSON.stringify(labels));
  render();
}}

list.addEventListener("click", ev => {{
  const btn = ev.target.closest("button[data-judge]");
  if (btn) {{
    const key = btn.closest(".row").dataset.key;
    setLabel(key, btn.dataset.judge);
    return;
  }}
  const thumb = ev.target.closest("[data-open]");
  if (thumb) openPlayer(thumb.dataset.open);
}});

function openPlayer(key) {{
  const row = ROWS.find(r => r.key === key);
  if (!row) return;
  activeKey = key;
  document.getElementById("playerTitle").textContent =
    row.session + " · #" + (row.clipNumber ?? "?") + " · " + row.score + " 分";
  video.src = encodeURI(row.video);
  player.showModal();
  video.play().catch(() => {{}});
}}

document.getElementById("closePlayer").onclick = () => {{
  video.pause(); video.removeAttribute("src"); video.load(); player.close();
}};
player.addEventListener("click", ev => {{ if (ev.target === player) document.getElementById("closePlayer").click(); }});
document.addEventListener("keydown", ev => {{
  if (ev.key === "Escape" && player.open) document.getElementById("closePlayer").click();
}});

document.querySelectorAll(".tab").forEach(tab => {{
  tab.onclick = () => {{
    document.querySelectorAll(".tab").forEach(t => t.classList.remove("active"));
    tab.classList.add("active");
    filter = tab.dataset.filter;
    render();
  }};
}});

document.getElementById("search").addEventListener("input", ev => {{
  query = ev.target.value.trim().toLowerCase();
  render();
}});

document.getElementById("export").onclick = () => {{
  const payload = {{
    version: 1,
    exportedAt: new Date().toISOString(),
    clipsDir: {json.dumps(str(clips_dir))},
    labels: ROWS.filter(r => labels[r.key]).map(r => ({{
      key: r.key, session: r.session, clipNumber: r.clipNumber,
      score: r.score, bucket: r.bucket,
      outcome: r.outcome, label: labels[r.key],
    }})),
  }};
  const blob = new Blob([JSON.stringify(payload, null, 2)], {{type: "application/json"}});
  const a = document.createElement("a");
  a.href = URL.createObjectURL(blob);
  a.download = "goal-audit-labels.json";
  a.click();
  URL.revokeObjectURL(a.href);
}};

render();
</script>
</body>
</html>
"""


def main() -> None:
    parser = argparse.ArgumentParser(description="生成进球误检人工审核页")
    parser.add_argument("--clips-dir", default=str(DEFAULT_CLIPS_DIR), help="HighlightClips 目录")
    parser.add_argument("--out", default=None, help="HTML 输出路径")
    parser.add_argument("--open", action="store_true", help="生成后打开浏览器")
    parser.add_argument("--self-test", action="store_true", help="运行评分公式自检后退出")
    args = parser.parse_args()

    if args.self_test:
        cases = [
            ({"stage2Outcome": "confirmed", "stage1Passed": True,
              "belowZoneFrames": 4, "dropDistance": 0.1,
              "horizontalDrift": 0.02, "entryOffset": 0.05}, "ok"),
            ({"stage2Outcome": "ballLost", "stage1Passed": True,
              "belowZoneFrames": 1, "dropDistance": 0.03,
              "horizontalDrift": 0.2, "entryOffset": 0.4}, "high"),
            ({"stage2Outcome": "confirmed", "stage1Passed": False,
              "belowZoneFrames": None, "dropDistance": None,
              "horizontalDrift": None, "entryOffset": None}, "low"),
        ]
        for evidence, expected in cases:
            score = goal_score(evidence)
            bucket, _ = score_bin(score)
            assert bucket == expected, (evidence, score, bucket, expected)
        print("自检通过")
        return

    clips_dir = Path(args.clips_dir).expanduser().resolve()
    rows = collect_rows(clips_dir)
    if not rows:
        sys.exit("没有带 evidence 的片段可审核")

    thumb_dir = clips_dir / ".goal-audit" / "thumbs"
    missing = 0
    for row in rows:
        video_path = clips_dir / row["video"]
        thumb_file = thumb_name(row["video"])
        if not make_thumb(video_path, thumb_dir / thumb_file, row["duration"]):
            missing += 1
    if missing:
        print(f"{missing} 条缩略图生成失败，页面会显示空白缩略图", file=sys.stderr)

    out = Path(args.out).expanduser() if args.out else clips_dir / "goal-audit.html"
    out.write_text(build_html(rows, clips_dir), encoding="utf-8")
    print(f"已生成 {out}（{len(rows)} 条，缩略图 {len(rows) - missing} 张）")
    if args.open:
        subprocess.run(["open", str(out)], check=False)


if __name__ == "__main__":
    main()
