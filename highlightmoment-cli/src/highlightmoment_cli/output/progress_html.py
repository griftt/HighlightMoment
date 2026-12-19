from __future__ import annotations

import html
import json
import re
import threading
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Callable, Optional

MAX_EVENTS_DISPLAY = 200
DEFAULT_WRITE_INTERVAL = 0.5
STATE_SCRIPT_NAME = "progress-state.js"

_STAGE_LABELS = {
    "starting": "启动中",
    "opening": "读取视频",
    "calibrating": "校准篮筐",
    "scanning": "扫描候选",
    "cutting": "切候选片段",
    "evaluating": "AI 检测",
    "detecting": "检测中",
    "verifying": "复核中",
    "exporting": "导出片段",
    "finalizing": "收尾",
    "completed": "检测完成",
    "failed": "检测失败",
    "cancelled": "已取消",
}

_EVENT_RE = re.compile(r"^event #(\d+) (\w+)$")
_SCAN_PERCENT_RE = re.compile(r"^scanning candidates (\d+)%$")
_CUT_PERCENT_RE = re.compile(r"^cutting candidates (\d+)%$")
_EXPORT_CONFIRMED_RE = re.compile(r"^exporting confirmed clips (\d+)/(\d+)$")
_EXPORT_THUMBS_RE = re.compile(r"^exporting thumbnails (\d+)/(\d+)$")


def _iso_now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def _fmt_timestamp(seconds: float) -> str:
    value = max(0.0, float(seconds))
    if value >= 3600.0:
        hours = int(value // 3600)
        minutes = int((value % 3600) // 60)
        secs = value % 60
        return f"{hours}:{minutes:02d}:{secs:04.1f}"
    minutes = int(value // 60)
    secs = value % 60
    return f"{minutes:02d}:{secs:04.1f}"


def _fmt_elapsed(seconds: float) -> str:
    value = max(0, int(round(float(seconds))))
    minutes, secs = divmod(value, 60)
    if minutes >= 60:
        hours, minutes = divmod(minutes, 60)
        return f"{hours} 小时 {minutes} 分 {secs} 秒"
    if minutes:
        return f"{minutes} 分 {secs} 秒"
    return f"{secs} 秒"


def _relative_href(path_value: Optional[str], out_dir: Path) -> Optional[str]:
    if not path_value:
        return None
    path = Path(path_value)
    try:
        return path.resolve().relative_to(out_dir.resolve()).as_posix()
    except Exception:  # noqa: BLE001
        try:
            return path.resolve().as_uri()
        except Exception:  # noqa: BLE001
            return None


def _event_view(event: dict, out_dir: Path) -> dict:
    timestamp = event.get("timestamp")
    time_text = (
        _fmt_timestamp(float(timestamp))
        if isinstance(timestamp, (int, float))
        else "--:--"
    )
    index = event.get("index")
    index_text = f"#{int(index):03d}" if isinstance(index, int) else "#---"
    status = event.get("status", "confirmed")
    status_label = "确认进球" if status == "confirmed" else "存疑"
    status_class = "ok" if status == "confirmed" else "warn"
    probability = event.get("probability")
    meta_parts = []
    if isinstance(probability, (int, float)):
        meta_parts.append(f"p={float(probability):.2f}")
    if event.get("outcome"):
        meta_parts.append(str(event["outcome"]))
    if event.get("pending"):
        meta_parts.append("等待导出片段")
    meta = " · ".join(meta_parts) if meta_parts else "检测片段"
    title_text = f"{index_text} · {time_text}"
    thumb_href = _relative_href(event.get("thumb"), out_dir)
    clip_href = _relative_href(event.get("clip"), out_dir)
    return {
        "key": f"{index}:{timestamp}",
        "index": index if isinstance(index, int) else None,
        "timestamp": float(timestamp) if isinstance(timestamp, (int, float)) else None,
        "probability": probability if isinstance(probability, (int, float)) else None,
        "outcome": str(event.get("outcome") or ""),
        "title": title_text,
        "meta": meta,
        "status": status,
        "statusLabel": status_label,
        "statusClass": status_class,
        "clip": clip_href,
        "thumb": thumb_href,
        "pending": bool(event.get("pending")),
    }


def _event_from_result(item: dict) -> dict:
    evidence = item.get("evidence") or {}
    return {
        "index": item.get("index"),
        "timestamp": item.get("timestamp"),
        "status": item.get("status", "confirmed"),
        "probability": evidence.get("probability", item.get("confidence")),
        "outcome": evidence.get("outcome"),
        "clip": item.get("clip"),
        "thumb": item.get("thumb"),
        "pending": False,
    }


_PAGE_SCRIPT_TEMPLATE = r"""
(function () {
  var storageKey = __STORAGE_KEY__;
  var exportName = __EXPORT_NAME__;
  var stateUrl = __STATE_URL__;
  var currentStatus = __INITIAL_STATUS__;
  var state = {};
  try {
    state = JSON.parse(localStorage.getItem(storageKey) || '{}') || {};
  } catch (e) { state = {}; }
  var items = [];
  var player = document.getElementById('main-player');
  var playerEmpty = document.getElementById('player-empty');
  var titleEl = document.getElementById('player-title');
  var metaEl = document.getElementById('player-meta');
  var markCorrect = document.getElementById('mark-correct');
  var markFalse = document.getElementById('mark-false');
  var selectedKey = null;
  var activeFilter = 'all';
  var pollTimer = null;
  var pollFails = 0;
  function save() {
    try { localStorage.setItem(storageKey, JSON.stringify(state)); } catch (e) {}
  }
  function verdictOf(item) {
    return state[item.getAttribute('data-review-key')] || 'pending';
  }
  function refreshItems() {
    items = Array.prototype.slice.call(document.querySelectorAll('.clip-item'));
  }
  function visibleItems() {
    return items.filter(function (item) { return item.style.display !== 'none'; });
  }
  function itemByKey(key) {
    for (var i = 0; i < items.length; i++) {
      if (items[i].getAttribute('data-review-key') === key) return items[i];
    }
    return null;
  }
  function playSelected() {
    var promise = player.play();
    if (promise && promise.catch) promise.catch(function () {});
  }
  function updateMarkButtons() {
    var item = itemByKey(selectedKey);
    var verdict = item ? verdictOf(item) : 'pending';
    markCorrect.classList.toggle('active', verdict === 'correct');
    markFalse.classList.toggle('active', verdict === 'false');
  }
  function showItem(item, preserve) {
    if (!item) return;
    preserve = !!preserve;
    selectedKey = item.getAttribute('data-review-key');
    items.forEach(function (it) { it.classList.toggle('active', it === item); });
    var clip = item.getAttribute('data-clip') || '';
    var thumb = item.getAttribute('data-thumb') || '';
    titleEl.textContent = item.getAttribute('data-title') || '';
    metaEl.textContent = item.getAttribute('data-meta') || '';
    if (clip) {
      playerEmpty.style.display = 'none';
      player.classList.add('ready');
      if (thumb) player.setAttribute('poster', thumb);
      else player.removeAttribute('poster');
      if (player.getAttribute('data-clip-src') !== clip) {
        player.setAttribute('data-clip-src', clip);
        player.src = clip;
        player.load();
        if (!preserve) {
          try { player.currentTime = 0; } catch (e) {}
          playSelected();
        }
      } else if (!preserve) {
        try { player.currentTime = 0; } catch (e) {}
        playSelected();
      }
    } else if (!preserve) {
      player.pause();
      player.classList.remove('ready');
      player.removeAttribute('src');
      player.removeAttribute('data-clip-src');
      playerEmpty.style.display = '';
      playerEmpty.textContent = '片段导出中…';
    }
    updateMarkButtons();
  }
  function refresh(preserve) {
    preserve = !!preserve;
    refreshItems();
    var correct = 0;
    var wrong = 0;
    items.forEach(function (item) {
      var verdict = verdictOf(item);
      if (verdict === 'correct') correct++;
      if (verdict === 'false') wrong++;
      item.classList.toggle('review-correct', verdict === 'correct');
      item.classList.toggle('review-false', verdict === 'false');
      var chip = item.querySelector('.verdict-chip');
      if (chip) {
        chip.textContent =
          verdict === 'correct' ? '真进球' : verdict === 'false' ? '误检' : '待确认';
        chip.className =
          'verdict-chip ' +
          (verdict === 'correct' ? 'ok' : verdict === 'false' ? 'bad' : 'muted');
      }
      item.style.display =
        activeFilter === 'all' || activeFilter === verdict ? '' : 'none';
    });
    document.getElementById('review-correct').textContent = String(correct);
    document.getElementById('review-false').textContent = String(wrong);
    document.getElementById('review-pending').textContent = String(
      items.length - correct - wrong
    );
    var visible = visibleItems();
    var current = itemByKey(selectedKey);
    if (!current || current.style.display === 'none') {
      if (visible.length) {
        showItem(visible[0], preserve);
      } else {
        selectedKey = null;
        player.pause();
        player.classList.remove('ready');
        player.removeAttribute('src');
        player.removeAttribute('data-clip-src');
        playerEmpty.style.display = '';
        playerEmpty.textContent = '没有符合筛选条件的片段';
        titleEl.textContent = '--';
        metaEl.textContent = '';
        updateMarkButtons();
      }
    } else {
      showItem(current, preserve);
    }
  }
  function step(delta) {
    var visible = visibleItems();
    if (!visible.length) return;
    var idx = visible.findIndex(function (it) {
      return it.getAttribute('data-review-key') === selectedKey;
    });
    if (idx < 0) idx = 0;
    var next = idx + delta;
    if (next < 0) next = 0;
    if (next >= visible.length) next = visible.length - 1;
    showItem(visible[next]);
  }
  function setVerdict(label) {
    var item = itemByKey(selectedKey);
    if (!item) return;
    var key = item.getAttribute('data-review-key');
    if (state[key] === label) delete state[key];
    else state[key] = label;
    save();
    var visible = visibleItems();
    var nextTarget = null;
    for (var i = 0; i < visible.length; i++) {
      if (visible[i] === item) {
        if (i + 1 < visible.length) nextTarget = visible[i + 1];
        else if (i > 0) nextTarget = visible[i - 1];
        break;
      }
    }
    refresh(true);
    if (nextTarget && nextTarget.style.display !== 'none') showItem(nextTarget);
  }
  function bindItem(item) {
    if (!item || item.__hmBound) return;
    item.__hmBound = true;
    item.addEventListener('click', function () { showItem(item); });
  }
  function updateClipItem(item, ev, fresh) {
    item.setAttribute('data-review-key', ev.key);
    item.setAttribute('data-index', ev.index === null || ev.index === undefined ? '' : String(ev.index));
    item.setAttribute('data-timestamp', ev.timestamp === null || ev.timestamp === undefined ? '' : Number(ev.timestamp).toFixed(3));
    item.setAttribute('data-probability', ev.probability === null || ev.probability === undefined ? '' : Number(ev.probability).toFixed(6));
    item.setAttribute('data-outcome', ev.outcome || '');
    item.setAttribute('data-clip', ev.clip || '');
    item.setAttribute('data-thumb', ev.thumb || '');
    item.setAttribute('data-title', ev.title || '');
    item.setAttribute('data-meta', ev.meta || '');
    if (fresh || !item.firstChild) {
      item.innerHTML = '';
      var thumb = document.createElement('div');
      thumb.className = 'clip-thumb';
      var body = document.createElement('div');
      body.className = 'clip-body';
      var titleRow = document.createElement('div');
      titleRow.className = 'clip-title';
      var titleSpan = document.createElement('span');
      var chip = document.createElement('span');
      chip.className = 'verdict-chip muted';
      chip.textContent = '待确认';
      titleRow.appendChild(titleSpan);
      titleRow.appendChild(chip);
      var meta = document.createElement('div');
      meta.className = 'clip-meta';
      body.appendChild(titleRow);
      body.appendChild(meta);
      item.appendChild(thumb);
      item.appendChild(body);
    }
    var thumbEl = item.querySelector('.clip-thumb');
    if (ev.thumb) {
      var img = thumbEl.querySelector('img');
      if (!img) {
        thumbEl.innerHTML = '';
        img = document.createElement('img');
        img.alt = '片段缩略图';
        img.loading = 'lazy';
        thumbEl.appendChild(img);
      }
      if (img.getAttribute('src') !== ev.thumb) img.setAttribute('src', ev.thumb);
    } else {
      thumbEl.textContent = ev.pending ? '缩略图生成中' : '无缩略图';
    }
    item.querySelector('.clip-title span').textContent = ev.title || '';
    item.querySelector('.clip-meta').textContent = ev.meta || '';
  }
  function createClipItem(ev) {
    var item = document.createElement('article');
    item.className = 'clip-item';
    updateClipItem(item, ev, true);
    bindItem(item);
    return item;
  }
  function syncEvents(events) {
    var wrapper = document.getElementById('events-wrapper');
    var listEl = document.getElementById('clip-list');
    if (!events || !events.length) {
      if (listEl && listEl.parentNode) listEl.parentNode.removeChild(listEl);
      if (!document.getElementById('events-empty')) {
        var em = document.createElement('div');
        em.className = 'empty';
        em.id = 'events-empty';
        em.textContent = '正在检测，尚未发现片段。检测到确认片段后会显示在这里。';
        wrapper.appendChild(em);
      }
      items = [];
      return;
    }
    var empty = document.getElementById('events-empty');
    if (empty && empty.parentNode) empty.parentNode.removeChild(empty);
    if (!listEl) {
      listEl = document.createElement('div');
      listEl.className = 'clip-list';
      listEl.id = 'clip-list';
      wrapper.appendChild(listEl);
    }
    var scrollTop = listEl.scrollTop;
    var existing = {};
    Array.prototype.forEach.call(listEl.querySelectorAll('.clip-item'), function (el) {
      existing[el.getAttribute('data-review-key')] = el;
    });
    var seen = {};
    var currentOrder = Array.prototype.map.call(
      listEl.querySelectorAll('.clip-item'),
      function (el) { return el.getAttribute('data-review-key'); }
    );
    var desiredOrder = events.map(function (ev) { return ev.key; });
    var sameOrder = currentOrder.length === desiredOrder.length &&
      currentOrder.every(function (key, idx) { return key === desiredOrder[idx]; });
    var ordered = [];
    events.forEach(function (ev) {
      var el = existing[ev.key];
      if (!el) el = createClipItem(ev);
      else updateClipItem(el, ev, false);
      seen[ev.key] = true;
      ordered.push(el);
      bindItem(el);
    });
    Array.prototype.forEach.call(listEl.querySelectorAll('.clip-item'), function (el) {
      if (!seen[el.getAttribute('data-review-key')]) el.parentNode.removeChild(el);
    });
    if (!sameOrder) {
      ordered.forEach(function (el) { listEl.appendChild(el); });
    }
    listEl.scrollTop = scrollTop;
    refreshItems();
  }
  function formatElapsed(seconds) {
    var value = Math.max(0, Math.round(seconds));
    var m = Math.floor(value / 60);
    var s = value % 60;
    if (m >= 60) {
      var h = Math.floor(m / 60);
      m = m % 60;
      return h + ' 小时 ' + m + ' 分 ' + s + ' 秒';
    }
    if (m) return m + ' 分 ' + s + ' 秒';
    return s + ' 秒';
  }
  function renderStats(st) {
    var container = document.getElementById('stats');
    if (!container) return;
    var elapsed = st.elapsedSec || 0;
    if (st.status === 'running' && st.serverNow) {
      elapsed += Math.max(0, Date.now() / 1000 - st.serverNow);
    }
    container.innerHTML = '';
    (st.stats || []).forEach(function (pair) {
      var value = pair[1];
      if (pair[0] === '已用时') value = formatElapsed(elapsed);
      var box = document.createElement('div');
      box.className = 'stat';
      var label = document.createElement('div');
      label.className = 'stat-label';
      label.textContent = pair[0];
      var val = document.createElement('div');
      val.className = 'stat-value';
      val.textContent = value;
      box.appendChild(label);
      box.appendChild(val);
      container.appendChild(box);
    });
  }
  function renderCandidates(st) {
    var panel = document.getElementById('candidate-panel');
    if (!panel) return;
    var cs = st.candidateSummary;
    if (!cs) { panel.innerHTML = ''; return; }
    panel.innerHTML = '';
    var section = document.createElement('section');
    section.className = 'panel';
    var heading = document.createElement('h2');
    heading.textContent = 'AI 检测进度';
    section.appendChild(heading);
    var chips = document.createElement('div');
    chips.className = 'chips';
    var entries = [
      ['', '已评估 ' + (cs.evaluated || 0) + '/' + (cs.total || 0)],
      ['ok', '确认 ' + (cs.confirmed || 0)],
      ['warn', '存疑 ' + (cs.review || 0)],
      ['muted', '拒绝 ' + (cs.rejected || 0)],
      ['bad', '错误 ' + (cs.errors || 0)]
    ];
    entries.forEach(function (entry) {
      var span = document.createElement('span');
      span.className = 'chip' + (entry[0] ? ' ' + entry[0] : '');
      span.textContent = entry[1];
      chips.appendChild(span);
    });
    section.appendChild(chips);
    panel.appendChild(section);
  }
  function renderError(message) {
    var box = document.getElementById('error-box');
    if (!message) {
      if (box) box.style.display = 'none';
      return;
    }
    if (!box) {
      box = document.createElement('div');
      box.className = 'error-box';
      box.id = 'error-box';
      var header = document.querySelector('.wrap header');
      if (header && header.parentNode) header.parentNode.insertBefore(box, header.nextSibling);
      else document.body.insertBefore(box, document.body.firstChild);
    }
    box.style.display = '';
    box.textContent = message;
  }
  function applyState(st) {
    if (!st) return;
    currentStatus = st.status;
    var badge = document.getElementById('status-badge');
    if (badge) {
      badge.className = 'badge ' + st.status;
      badge.textContent = st.statusLabel || st.status;
    }
    var stageEl = document.getElementById('stage-label');
    if (stageEl) stageEl.textContent = st.stageLabel || st.stage || '';
    var percentEl = document.getElementById('progress-percent');
    if (percentEl) percentEl.textContent = (st.percent || 0) + '%';
    var fillEl = document.getElementById('progress-fill');
    if (fillEl) fillEl.style.width = (st.percent || 0) + '%';
    var activityEl = document.getElementById('activity-text');
    if (activityEl) activityEl.textContent = st.activity || '';
    var updatedEl = document.getElementById('updated-at');
    if (updatedEl) updatedEl.textContent = '最近更新：' + (st.updatedAt || '');
    renderStats(st);
    renderCandidates(st);
    syncEvents(st.events || []);
    renderError(st.error);
    var note = document.getElementById('refresh-note');
    if (note) {
      note.textContent = st.status === 'running'
        ? '页面每 0.5 秒拉取最新状态并原位更新；检测完成后停止更新。'
        : '检测已结束，页面不再自动更新。';
    }
    refresh(true);
    if (st.status !== 'running' && pollTimer) {
      clearInterval(pollTimer);
      pollTimer = null;
    }
  }
  function pollState() {
    if (currentStatus !== 'running') return;
    var script = document.createElement('script');
    script.src = stateUrl + '?t=' + Date.now();
    script.onload = function () {
      if (script.parentNode) script.parentNode.removeChild(script);
      pollFails = 0;
      var st = window.__HM_PROGRESS_STATE__;
      if (st) applyState(st);
    };
    script.onerror = function () {
      if (script.parentNode) script.parentNode.removeChild(script);
      pollFails += 1;
      if (pollFails >= 3) window.location.reload();
    };
    document.head.appendChild(script);
  }
  refreshItems();
  items.forEach(bindItem);
  document.getElementById('prev-btn').addEventListener('click', function () { step(-1); });
  document.getElementById('next-btn').addEventListener('click', function () { step(1); });
  markCorrect.addEventListener('click', function () { setVerdict('correct'); });
  markFalse.addEventListener('click', function () { setVerdict('false'); });
  document.querySelectorAll('.review-filter[data-filter]').forEach(function (btn) {
    btn.addEventListener('click', function () {
      activeFilter = btn.getAttribute('data-filter');
      document.querySelectorAll('.review-filter[data-filter]').forEach(function (other) {
        other.classList.remove('active');
      });
      btn.classList.add('active');
      refresh(false);
    });
  });
  document.getElementById('review-export').addEventListener('click', function () {
    var rows = items.map(function (item) {
      return {
        index: parseInt(item.getAttribute('data-index'), 10),
        timestamp: parseFloat(item.getAttribute('data-timestamp')),
        probability: parseFloat(item.getAttribute('data-probability')),
        outcome: item.getAttribute('data-outcome') || null,
        verdict: verdictOf(item),
        clip: item.getAttribute('data-clip') || null,
        thumb: item.getAttribute('data-thumb') || null
      };
    });
    var payload = {
      video: __VIDEO_NAME__,
      exportedAt: new Date().toISOString(),
      total: rows.length,
      correct: rows.filter(function (row) { return row.verdict === 'correct'; }).length,
      false: rows.filter(function (row) { return row.verdict === 'false'; }).length,
      pending: rows.filter(function (row) { return row.verdict === 'pending'; }).length,
      clips: rows
    };
    var blob = new Blob([JSON.stringify(payload, null, 2)], {
      type: 'application/json'
    });
    var link = document.createElement('a');
    link.href = URL.createObjectURL(blob);
    link.download = exportName;
    document.body.appendChild(link);
    link.click();
    document.body.removeChild(link);
    setTimeout(function () { URL.revokeObjectURL(link.href); }, 1000);
  });
  document.addEventListener('keydown', function (ev) {
    var tag = (ev.target && ev.target.tagName) || '';
    if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT') return;
    if (ev.key === 'ArrowLeft') { ev.preventDefault(); step(-1); }
    else if (ev.key === 'ArrowRight') { ev.preventDefault(); step(1); }
    else if (ev.key === '1') { ev.preventDefault(); setVerdict('correct'); }
    else if (ev.key === '2') { ev.preventDefault(); setVerdict('false'); }
  });
  refresh(false);
  if (currentStatus === 'running') {
    pollTimer = setInterval(pollState, 500);
    pollState();
  }
})();
"""


class ProgressDashboard:
    """Write a small self-contained progress page without touching inference."""

    def __init__(
        self,
        path: Path,
        *,
        video: Path,
        out_dir: Path,
        mode: str,
        model: Optional[str] = None,
        log_path: Optional[Path] = None,
        min_write_interval: float = DEFAULT_WRITE_INTERVAL,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        self.path = Path(path)
        self.out_dir = Path(out_dir)
        self.video = Path(video)
        self.log_path = Path(log_path) if log_path is not None else None
        self._clock = clock
        self._min_write_interval = max(0.0, float(min_write_interval))
        self._last_write = -1e9
        self._started = self._clock()
        self._lock = threading.RLock()
        self._flush_timer: Optional[threading.Timer] = None
        self.state_path = self.path.with_name(STATE_SCRIPT_NAME)
        self._state: dict = {
            "video": str(self.video),
            "mode": mode,
            "model": model,
            "status": "running",
            "stage": "starting",
            "activity": "准备开始检测",
            "progress": 0.0,
            "startedAt": _iso_now(),
            "updatedAt": _iso_now(),
            "events": [],
            "candidateSummary": None,
            "error": None,
            "summary": None,
        }

    def start(self) -> None:
        self._write(force=True)

    def handle_record(
        self,
        level: str,
        module: str,
        message: str,
        fields: dict,
    ) -> None:
        if level == "debug":
            return
        with self._lock:
            state = self._state
            state["updatedAt"] = _iso_now()
            stage = fields.get("stage")
            if isinstance(stage, str) and stage:
                state["stage"] = stage
            self._update_from_message(message, fields)
            self._write(force=False)

    def _update_from_message(self, message: str, fields: dict) -> None:
        state = self._state
        if message == "analyze started":
            state["activity"] = "分析已启动"
            return
        if message == "opening video":
            state["stage"] = "opening"
            state["activity"] = "正在读取视频"
            return
        if message == "video ready":
            duration = fields.get("duration")
            state["activity"] = (
                f"视频读取完成（{_fmt_timestamp(float(duration))}）"
                if isinstance(duration, (int, float))
                else "视频读取完成"
            )
            return
        if message == "analysis started":
            state["stage"] = "detecting"
            state["activity"] = "开始检测进球"
            return
        if message == "auto detecting rim":
            state["stage"] = "calibrating"
            state["activity"] = "正在自动定位篮筐"
            return
        if message == "rim auto-detected":
            state["stage"] = "calibrating"
            state["activity"] = "已定位篮筐"
            return
        if message == "progress":
            percent = fields.get("percent")
            if isinstance(percent, (int, float)):
                state["progress"] = max(0.0, min(1.0, float(percent) / 100.0))
                state["activity"] = f"正在检测视频（{float(percent):.0f}%）"
            if isinstance(fields.get("stage"), str):
                state["stage"] = fields["stage"]
            return
        if message == "candidate scan started":
            state["stage"] = "scanning"
            state["activity"] = "正在扫描候选片段"
            return
        scan_match = _SCAN_PERCENT_RE.match(message)
        if scan_match:
            percent = int(scan_match.group(1))
            state["stage"] = "scanning"
            state["progress"] = max(0.0, min(0.35, 0.35 * percent / 100.0))
            state["activity"] = f"正在扫描候选片段（{percent}%）"
            return
        if message == "candidate scan finished":
            count = fields.get("kept", fields.get("candidates"))
            state["stage"] = "cutting"
            state["progress"] = 0.35
            state["activity"] = (
                f"候选扫描完成，共 {count} 个候选"
                if count is not None
                else "候选扫描完成"
            )
            self._set_candidate_total(count)
            return
        if message == "cutting candidate clips":
            count = fields.get("count")
            state["stage"] = "cutting"
            state["activity"] = (
                f"正在切候选片段（{count} 个）"
                if count is not None
                else "正在切候选片段"
            )
            return
        cut_match = _CUT_PERCENT_RE.match(message)
        if cut_match:
            percent = int(cut_match.group(1))
            state["stage"] = "cutting"
            state["progress"] = max(0.35, min(0.5, 0.35 + 0.15 * percent / 100.0))
            done = fields.get("done")
            total = fields.get("total")
            if isinstance(done, (int, float)) and isinstance(total, (int, float)):
                state["cutProgress"] = {"done": int(done), "total": int(total)}
                state["activity"] = (
                    f"正在切候选片段 {int(done)}/{int(total)}（{percent}%）"
                )
            else:
                state["activity"] = f"正在切候选片段（{percent}%）"
            return
        if message == "candidate clips ready":
            count = fields.get("count")
            state["stage"] = "evaluating"
            state["progress"] = 0.5
            state["activity"] = (
                f"候选片段已就绪，准备 AI 检测（{count} 个）"
                if count is not None
                else "候选片段已就绪，准备 AI 检测"
            )
            return
        if message == "evaluating candidates":
            count = fields.get("count")
            state["stage"] = "evaluating"
            state["activity"] = (
                f"正在 AI 检测候选（{count} 个）"
                if count is not None
                else "正在 AI 检测候选"
            )
            self._set_candidate_total(count)
            return
        if message == "candidate evaluated":
            self._handle_candidate_evaluated(fields)
            return
        if message == "cutting confirmed clips":
            state["stage"] = "exporting"
            state["progress"] = max(0.95, float(state.get("progress", 0.0)))
            state["activity"] = "正在导出确认片段"
            return
        export_confirmed_match = _EXPORT_CONFIRMED_RE.match(message)
        if export_confirmed_match:
            done = int(export_confirmed_match.group(1))
            total = max(1, int(export_confirmed_match.group(2)))
            fraction = min(1.0, done / total)
            state["stage"] = "exporting"
            state["progress"] = max(0.95, 0.95 + 0.03 * fraction)
            state["activity"] = f"正在导出确认片段 {done}/{total}（{int(round(fraction * 100))}%）"
            return
        export_thumbs_match = _EXPORT_THUMBS_RE.match(message)
        if export_thumbs_match:
            done = int(export_thumbs_match.group(1))
            total = max(1, int(export_thumbs_match.group(2)))
            fraction = min(1.0, done / total)
            state["stage"] = "exporting"
            state["progress"] = max(0.98, 0.98 + 0.015 * fraction)
            state["activity"] = f"正在生成缩略图 {done}/{total}（{int(round(fraction * 100))}%）"
            return
        if message == "candidate evaluation finished":
            state["stage"] = "exporting"
            state["progress"] = 0.95
            confirmed = fields.get("confirmed", 0)
            review = fields.get("review", 0)
            rejected = fields.get("rejected", 0)
            errors = fields.get("errors", 0)
            state["activity"] = (
                f"AI 检测完成：确认 {confirmed}，存疑 {review}，"
                f"拒绝 {rejected}，错误 {errors}"
            )
            summary = state.get("candidateSummary") or self._empty_candidate_summary()
            summary.update(
                {
                    "confirmed": int(confirmed),
                    "review": int(review),
                    "rejected": int(rejected),
                    "errors": int(errors),
                }
            )
            state["candidateSummary"] = summary
            return
        if message == "decision pipeline finished":
            state["stage"] = "completed"
            state["progress"] = 1.0
            state["activity"] = "AI 检测完成，正在保存结果"
            return
        event_match = _EVENT_RE.match(message)
        if event_match:
            index = int(event_match.group(1))
            status = event_match.group(2)
            self._upsert_event(
                {
                    "index": index,
                    "timestamp": fields.get("timestamp"),
                    "status": status,
                    "probability": fields.get("probability"),
                    "outcome": fields.get("outcome"),
                    "pending": status == "confirmed",
                }
            )
            return
        if message == "clip exported":
            self._update_event_path(fields.get("index"), "clip", fields.get("path"))
            return
        if message == "thumbnail exported":
            self._update_event_path(fields.get("index"), "thumb", fields.get("path"))
            return
        if message == "video scan finished":
            state["stage"] = "exporting"
            state["activity"] = "视频扫描完成，正在导出片段"
            return
        if message == "exports finished":
            state["activity"] = "片段导出完成"
            return
        if message == "result saved":
            state["stage"] = "completed"
            state["progress"] = 1.0
            state["activity"] = "检测完成，结果已保存"

    def _empty_candidate_summary(self) -> dict:
        return {
            "total": 0,
            "evaluated": 0,
            "confirmed": 0,
            "review": 0,
            "rejected": 0,
            "errors": 0,
        }

    def _set_candidate_total(self, count) -> None:
        if not isinstance(count, (int, float)):
            return
        summary = self._state.get("candidateSummary")
        if summary is None:
            summary = self._empty_candidate_summary()
            self._state["candidateSummary"] = summary
        summary["total"] = int(count)

    def _handle_candidate_evaluated(self, fields: dict) -> None:
        summary = self._state.get("candidateSummary")
        if summary is None:
            summary = self._empty_candidate_summary()
            self._state["candidateSummary"] = summary
        summary["evaluated"] = int(summary.get("evaluated", 0)) + 1
        status = fields.get("status")
        if status in {"confirmed", "review", "rejected", "error"}:
            key = "errors" if status == "error" else status
            summary[key] = int(summary.get(key, 0)) + 1
        total = max(1, int(summary.get("total") or 0))
        completed = min(total, int(summary.get("evaluated", 0)))
        self._state["progress"] = 0.5 + 0.45 * (completed / total)
        probability = fields.get("probability")
        probability_text = (
            f"，p={float(probability):.2f}"
            if isinstance(probability, (int, float))
            else ""
        )
        self._state["activity"] = (
            f"正在 AI 检测候选：已评估 {completed}/{total}，"
            f"确认 {summary.get('confirmed', 0)}，"
            f"存疑 {summary.get('review', 0)}，"
            f"拒绝 {summary.get('rejected', 0)}{probability_text}"
        )
        if status == "confirmed":
            self._upsert_event(
                {
                    "index": fields.get("index"),
                    "timestamp": fields.get("timestamp"),
                    "status": "confirmed",
                    "probability": probability,
                    "outcome": fields.get("outcome"),
                    "pending": True,
                }
            )

    def _upsert_event(self, event: dict) -> None:
        events = self._state.setdefault("events", [])
        timestamp = event.get("timestamp")
        index = event.get("index")
        for existing in events:
            same_index = index is not None and existing.get("index") == index
            same_time = (
                isinstance(timestamp, (int, float))
                and isinstance(existing.get("timestamp"), (int, float))
                and abs(float(existing["timestamp"]) - float(timestamp)) < 0.01
            )
            if same_index or same_time:
                for key, value in event.items():
                    if value is not None:
                        existing[key] = value
                return
        events.append(event)
        if len(events) > MAX_EVENTS_DISPLAY:
            del events[:-MAX_EVENTS_DISPLAY]

    def _update_event_path(self, index, key: str, value) -> None:
        if index is None or not value:
            return
        for event in self._state.get("events", []):
            if event.get("index") == index:
                event[key] = value
                event["pending"] = False
                return

    def finish(self, result: dict) -> None:
        with self._lock:
            self._finish_locked(result)

    def _finish_locked(self, result: dict) -> None:
        state = self._state
        events = [
            _event_from_result(item)
            for item in (result.get("events") or [])
            if isinstance(item, dict)
        ]
        state["events"] = events[:MAX_EVENTS_DISPLAY]
        state["summary"] = result.get("summary")
        decision = result.get("decision")
        if isinstance(decision, dict):
            candidates = decision.get("candidates") or []
            summary = self._empty_candidate_summary()
            summary["total"] = len(candidates)
            summary["evaluated"] = len(candidates)
            for item in candidates:
                status = item.get("status")
                if status in {"confirmed", "review", "rejected", "error"}:
                    key = "errors" if status == "error" else status
                    summary[key] += 1
            state["candidateSummary"] = summary
        state["status"] = "completed"
        state["stage"] = "completed"
        state["progress"] = 1.0
        state["activity"] = "检测完成"
        state["updatedAt"] = _iso_now()
        self._write(force=True)

    def finish_error(self, message: str) -> None:
        with self._lock:
            state = self._state
            state["status"] = "failed"
            state["stage"] = "failed"
            state["error"] = message
            state["activity"] = f"检测失败：{message}"
            state["updatedAt"] = _iso_now()
            self._write(force=True)

    def finish_cancelled(self) -> None:
        with self._lock:
            state = self._state
            state["status"] = "cancelled"
            state["stage"] = "cancelled"
            state["activity"] = "检测已取消"
            state["updatedAt"] = _iso_now()
            self._write(force=True)

    def _write(self, *, force: bool) -> None:
        now = self._clock()
        if (
            not force
            and self._min_write_interval > 0
            and now - self._last_write < self._min_write_interval
        ):
            self._schedule_flush_locked(self._min_write_interval - (now - self._last_write))
            return
        self._cancel_flush_locked()
        self._flush_locked(now)

    def _flush_locked(self, now: float) -> None:
        try:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            state_payload = json.dumps(
                self.client_state(), ensure_ascii=False
            )
            state_tmp = self.state_path.with_name(
                f"{self.state_path.name}.{threading.get_ident()}.tmp"
            )
            state_tmp.write_text(
                f"window.__HM_PROGRESS_STATE__ = {state_payload};\n",
                encoding="utf-8",
            )
            state_tmp.replace(self.state_path)
            tmp = self.path.with_name(f"{self.path.name}.{threading.get_ident()}.tmp")
            tmp.write_text(self.render(), encoding="utf-8")
            tmp.replace(self.path)
            self._last_write = now
        except Exception:  # noqa: BLE001
            # The dashboard is best-effort; it must never fail the analysis.
            pass

    def _schedule_flush_locked(self, delay: float) -> None:
        if self._flush_timer is not None:
            return
        timer = threading.Timer(max(0.02, float(delay)), self._on_flush_timer)
        timer.daemon = True
        self._flush_timer = timer
        timer.start()

    def _on_flush_timer(self) -> None:
        with self._lock:
            self._flush_timer = None
            self._flush_locked(self._clock())

    def _cancel_flush_locked(self) -> None:
        timer = self._flush_timer
        if timer is not None:
            self._flush_timer = None
            timer.cancel()

    def _stat_items(
        self,
        events: list,
        stage: str,
        summary: dict,
        candidate_summary: dict,
        elapsed: float,
    ) -> list[tuple[str, str]]:
        state = self._state
        stat_items = [
            ("已确认片段", str(len([e for e in events if e.get("status") == "confirmed"]))),
            ("当前阶段", _STAGE_LABELS.get(stage, stage)),
            ("已用时", _fmt_elapsed(elapsed)),
        ]
        cut_progress = state.get("cutProgress") or {}
        if stage == "cutting" and cut_progress:
            stat_items.append(
                (
                    "切片段进度",
                    f"{cut_progress.get('done', 0)}/{cut_progress.get('total', 0)}",
                )
            )
        elif summary:
            if "candidates" in summary:
                stat_items.append(("候选数", str(summary.get("candidates", 0))))
            if "elapsedSec" in summary:
                stat_items.append(("总耗时", f"{float(summary['elapsedSec']):.1f} 秒"))
        elif candidate_summary:
            stat_items.append(
                (
                    "候选进度",
                    f"{candidate_summary.get('evaluated', 0)}/{candidate_summary.get('total', 0)}",
                )
            )
        return stat_items

    def client_state(self) -> dict:
        state = self._state
        stage = state["stage"]
        status = state["status"]
        progress = max(0.0, min(1.0, float(state.get("progress", 0.0))))
        elapsed = max(0.0, self._clock() - self._started)
        events = sorted(
            state.get("events", []),
            key=lambda item: (
                float(item["timestamp"])
                if isinstance(item.get("timestamp"), (int, float))
                else 0.0
            ),
        )
        summary = state.get("summary") or {}
        candidate_summary = state.get("candidateSummary") or {}
        mode = state.get("mode")
        stat_items = self._stat_items(
            events, stage, summary, candidate_summary, elapsed
        )
        return {
            "status": status,
            "statusLabel": {
                "running": "检测中",
                "completed": "已完成",
                "failed": "失败",
                "cancelled": "已取消",
            }.get(status, status),
            "stage": stage,
            "stageLabel": _STAGE_LABELS.get(stage, stage),
            "activity": state.get("activity", ""),
            "progress": progress,
            "percent": int(round(progress * 100)),
            "elapsedSec": round(elapsed, 2),
            "serverNow": time.time(),
            "updatedAt": state.get("updatedAt", ""),
            "error": state.get("error"),
            "stats": [[label, value] for label, value in stat_items],
            "candidateSummary": (
                dict(candidate_summary)
                if mode == "decision" and candidate_summary
                else None
            ),
            "events": [_event_view(event, self.out_dir) for event in events],
            "maxEvents": MAX_EVENTS_DISPLAY,
            "logName": self.log_path.name if self.log_path is not None else None,
        }

    def render(self) -> str:
        state = self._state
        status = state["status"]
        stage = state["stage"]
        progress = max(0.0, min(1.0, float(state.get("progress", 0.0))))
        percent = int(round(progress * 100))
        elapsed = max(0.0, self._clock() - self._started)
        refresh = (
            '<noscript><meta http-equiv="refresh" content="2"></noscript>'
            if status == "running"
            else ""
        )
        mode = state.get("mode")
        mode_label = "AI 检测模式" if mode == "decision" else "本地检测模式"
        status_label = {
            "running": "检测中",
            "completed": "已完成",
            "failed": "失败",
            "cancelled": "已取消",
        }.get(status, status)
        events = sorted(
            state.get("events", []),
            key=lambda item: (
                float(item["timestamp"])
                if isinstance(item.get("timestamp"), (int, float))
                else 0.0
            ),
        )
        summary = state.get("summary") or {}
        candidate_summary = state.get("candidateSummary") or {}
        video_name = self.video.name

        stat_items = self._stat_items(
            events, stage, summary, candidate_summary, elapsed
        )

        stats_html = "".join(
            f'<div class="stat"><div class="stat-label">{html.escape(label)}</div>'
            f'<div class="stat-value">{html.escape(value)}</div></div>'
            for label, value in stat_items
        )

        candidate_html = ""
        if mode == "decision" and candidate_summary:
            candidate_html = (
                '<section class="panel"><h2>AI 检测进度</h2>'
                f'<div class="chips">'
                f'<span class="chip">已评估 {candidate_summary.get("evaluated", 0)}'
                f'/{candidate_summary.get("total", 0)}</span>'
                f'<span class="chip ok">确认 {candidate_summary.get("confirmed", 0)}</span>'
                f'<span class="chip warn">存疑 {candidate_summary.get("review", 0)}</span>'
                f'<span class="chip muted">拒绝 {candidate_summary.get("rejected", 0)}</span>'
                f'<span class="chip bad">错误 {candidate_summary.get("errors", 0)}</span>'
                f'</div></section>'
            )

        if events:
            cards = "".join(self._render_event(event) for event in events)
            events_html = f'<div class="clip-list" id="clip-list">{cards}</div>'
        else:
            events_html = (
                '<div class="empty">正在检测，尚未发现片段。'
                "检测到确认片段后会显示在这里。</div>"
            )
        more_html = ""
        if len(events) >= MAX_EVENTS_DISPLAY:
            more_html = (
                f'<p class="note">仅显示前 {MAX_EVENTS_DISPLAY} 个片段，'
                "完整结果请查看 result.json。</p>"
            )

        error_html = ""
        if state.get("error"):
            error_html = (
                f'<div class="error-box" id="error-box">{html.escape(str(state["error"]))}</div>'
            )
        footer = (
            "页面每 0.5 秒拉取最新状态并原位更新；检测完成后停止更新。"
            if status == "running"
            else "检测已结束，页面不再自动更新。"
        )
        log_html = ""
        if self.log_path is not None:
            log_html = (
                f'<span>日志：{html.escape(self.log_path.name)}</span>'
            )

        script_js = (
            _PAGE_SCRIPT_TEMPLATE
            .replace(
                "__STORAGE_KEY__",
                json.dumps("hm-review:" + str(self.video.name)),
            )
            .replace(
                "__EXPORT_NAME__",
                json.dumps(f"labels-{self.video.stem}.json"),
            )
            .replace("__VIDEO_NAME__", json.dumps(str(self.video.name)))
            .replace("__STATE_URL__", json.dumps(STATE_SCRIPT_NAME))
            .replace("__INITIAL_STATUS__", json.dumps(status))
        )
        return f"""<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
{refresh}
<title>HighlightMoment 检测进度</title>
<style>
:root {{
  color-scheme: light dark;
  --bg: #f6f7f9;
  --panel: #ffffff;
  --text: #111827;
  --muted: #6b7280;
  --border: #e5e7eb;
  --track: #e5e7eb;
  --fill: #2563eb;
  --ok: #059669;
  --warn: #d97706;
  --bad: #dc2626;
  --shadow: 0 1px 2px rgba(0,0,0,.05);
}}
@media (prefers-color-scheme: dark) {{
  :root {{
    --bg: #0b1220;
    --panel: #111827;
    --text: #f3f4f6;
    --muted: #9ca3af;
    --border: #1f2937;
    --track: #1f2937;
    --fill: #60a5fa;
    --shadow: none;
  }}
}}
* {{ box-sizing: border-box; }}
body {{
  margin: 0;
  background: var(--bg);
  color: var(--text);
  font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang SC",
    "Microsoft YaHei", sans-serif;
  line-height: 1.5;
}}
.wrap {{ max-width: 1100px; margin: 0 auto; padding: 24px 16px 40px; }}
header {{ display: flex; flex-wrap: wrap; gap: 12px; align-items: flex-start;
  justify-content: space-between; margin-bottom: 16px; }}
h1 {{ font-size: 20px; margin: 0 0 4px; }}
.sub {{ color: var(--muted); font-size: 13px; word-break: break-all; }}
.badges {{ display: flex; gap: 8px; flex-wrap: wrap; }}
.badge {{ font-size: 12px; padding: 3px 9px; border-radius: 999px;
  border: 1px solid var(--border); background: var(--panel); }}
.badge.mode {{ color: var(--fill); }}
.badge.running {{ color: var(--warn); }}
.badge.completed {{ color: var(--ok); }}
.badge.failed {{ color: var(--bad); }}
.panel {{ background: var(--panel); border: 1px solid var(--border);
  border-radius: 12px; padding: 16px; box-shadow: var(--shadow);
  margin-bottom: 14px; }}
.progress-head {{ display: flex; justify-content: space-between; gap: 12px;
  font-size: 14px; margin-bottom: 8px; }}
.track {{ height: 12px; border-radius: 999px; background: var(--track);
  overflow: hidden; }}
.fill {{ height: 100%; width: {percent}%; background: var(--fill);
  border-radius: 999px; transition: width .25s ease; }}
.activity {{ margin-top: 10px; font-size: 14px; }}
.updated {{ margin-top: 4px; color: var(--muted); font-size: 12px; }}
.stats {{ display: grid; grid-template-columns: repeat(auto-fit, minmax(140px, 1fr));
  gap: 10px; margin-top: 14px; }}
.stat {{ border: 1px solid var(--border); border-radius: 10px; padding: 10px 12px; }}
.stat-label {{ color: var(--muted); font-size: 12px; }}
.stat-value {{ font-size: 18px; font-weight: 600; margin-top: 2px; }}
h2 {{ font-size: 15px; margin: 0 0 12px; }}
.chips {{ display: flex; gap: 8px; flex-wrap: wrap; }}
.chip {{ font-size: 12px; padding: 3px 9px; border-radius: 999px;
  border: 1px solid var(--border); }}
.chip.ok {{ color: var(--ok); }}
.chip.warn {{ color: var(--warn); }}
.chip.bad {{ color: var(--bad); }}
.chip.muted {{ color: var(--muted); }}
.events {{ display: grid; grid-template-columns: repeat(auto-fill, minmax(250px, 1fr));
  gap: 12px; }}
.event {{ background: var(--panel); border: 1px solid var(--border);
  border-radius: 12px; overflow: hidden; box-shadow: var(--shadow); }}
.thumb {{ aspect-ratio: 16 / 9; background: var(--track); display: flex;
  align-items: center; justify-content: center; color: var(--muted);
  font-size: 12px; overflow: hidden; }}
.thumb img {{ width: 100%; height: 100%; object-fit: cover; display: block; }}
.thumb video {{ width: 100%; height: 100%; object-fit: cover; display: block;
  background: #000; cursor: pointer; }}
.review-head {{ display: flex; gap: 10px; flex-wrap: wrap; align-items: center;
  justify-content: space-between; margin-bottom: 12px; }}
.review-head h2 {{ margin: 0; }}
.review-layout {{ display: grid; grid-template-columns: minmax(0, 1fr) 380px;
  gap: 16px; align-items: start; }}
@media (max-width: 1000px) {{ .review-layout {{ grid-template-columns: 1fr; }} }}
.player-pane {{ position: sticky; top: 12px; background: var(--panel);
  border: 1px solid var(--border); border-radius: 12px; padding: 14px;
  box-shadow: var(--shadow); }}
.player-stage {{ position: relative; aspect-ratio: 16 / 9; background: #000;
  border-radius: 10px; overflow: hidden; display: flex; align-items: center;
  justify-content: center; }}
#main-player {{ width: 100%; height: 100%; object-fit: contain; background: #000;
  display: none; }}
#main-player.ready {{ display: block; }}
.player-empty {{ color: #9ca3af; font-size: 13px; padding: 16px; }}
.player-info {{ margin-top: 12px; }}
.player-title {{ font-weight: 600; font-size: 16px; }}
.player-meta {{ color: var(--muted); font-size: 12px; margin-top: 4px;
  word-break: break-word; }}
.player-actions {{ display: flex; gap: 8px; margin-top: 12px; flex-wrap: wrap; }}
.player-actions .review-btn {{ flex: 1 1 100px; padding: 8px 10px; font-size: 13px; }}
.nav-btn {{ flex: 0 0 auto; font-size: 12px; padding: 8px 10px; border-radius: 8px;
  border: 1px solid var(--border); background: transparent; color: var(--text);
  cursor: pointer; }}
.player-hint {{ color: var(--muted); font-size: 12px; margin-top: 8px; }}
.clip-pane {{ min-width: 0; }}
.clip-list {{ max-height: calc(100vh - 140px); overflow-y: auto; display: flex;
  flex-direction: column; gap: 8px; padding-right: 4px; }}
.clip-item {{ display: flex; gap: 10px; background: var(--panel);
  border: 1px solid var(--border); border-radius: 10px; padding: 8px;
  cursor: pointer; box-shadow: var(--shadow); }}
.clip-item:hover {{ border-color: var(--fill); }}
.clip-item.active {{ border-color: var(--fill); box-shadow: 0 0 0 1px var(--fill); }}
.clip-item.review-correct {{ border-color: var(--ok); }}
.clip-item.review-false {{ border-color: var(--bad); opacity: .85; }}
.clip-thumb {{ width: 128px; flex: 0 0 128px; aspect-ratio: 16 / 9; background: var(--track);
  border-radius: 6px; overflow: hidden; display: flex; align-items: center;
  justify-content: center; color: var(--muted); font-size: 11px; }}
.clip-thumb img {{ width: 100%; height: 100%; object-fit: cover; display: block; }}
.clip-body {{ min-width: 0; flex: 1; }}
.clip-title {{ display: flex; justify-content: space-between; gap: 6px; align-items: center;
  font-weight: 600; font-size: 13px; }}
.clip-meta {{ color: var(--muted); font-size: 12px; margin-top: 4px;
  word-break: break-word; }}
.verdict-chip {{ font-size: 11px; padding: 2px 7px; border-radius: 999px;
  border: 1px solid var(--border); white-space: nowrap; }}
.verdict-chip.ok {{ color: var(--ok); border-color: var(--ok); }}
.verdict-chip.bad {{ color: var(--bad); border-color: var(--bad); }}
.verdict-chip.muted {{ color: var(--muted); }}
.review-toolbar {{ display: flex; gap: 10px; flex-wrap: wrap; align-items: center;
  margin: 0 0 12px; }}
.review-counts {{ display: flex; gap: 8px; flex-wrap: wrap; margin-right: auto; }}
.review-filter {{ font-size: 12px; padding: 4px 10px; border-radius: 999px;
  border: 1px solid var(--border); background: var(--panel); color: var(--text);
  cursor: pointer; }}
.review-filter.active {{ border-color: var(--fill); color: var(--fill); }}
.review-actions {{ display: flex; gap: 8px; margin-top: 8px; }}
.review-btn {{ flex: 1; font-size: 12px; padding: 5px 8px; border-radius: 8px;
  border: 1px solid var(--border); background: transparent; color: var(--text);
  cursor: pointer; }}
.review-btn.correct.active {{ background: rgba(5, 150, 105, .15);
  border-color: var(--ok); color: var(--ok); }}
.review-btn.false.active {{ background: rgba(220, 38, 38, .12);
  border-color: var(--bad); color: var(--bad); }}
.event.review-correct {{ border-color: var(--ok); }}
.event.review-false {{ border-color: var(--bad); opacity: .85; }}
.event-body {{ padding: 10px 12px 12px; }}
.event-title {{ display: flex; justify-content: space-between; align-items: center;
  gap: 8px; font-weight: 600; font-size: 14px; }}
.event-meta {{ color: var(--muted); font-size: 12px; margin-top: 4px;
  word-break: break-word; }}
.links {{ display: flex; gap: 10px; flex-wrap: wrap; margin-top: 8px;
  font-size: 13px; }}
a {{ color: var(--fill); text-decoration: none; }}
a:hover {{ text-decoration: underline; }}
.empty {{ background: var(--panel); border: 1px dashed var(--border);
  border-radius: 12px; padding: 28px 16px; text-align: center;
  color: var(--muted); }}
.note {{ color: var(--muted); font-size: 12px; }}
.error-box {{ background: rgba(220, 38, 38, .12);
  border: 1px solid var(--bad); color: var(--bad); border-radius: 10px;
  padding: 12px 14px; margin-bottom: 14px; white-space: pre-wrap; }}
footer {{ color: var(--muted); font-size: 12px; margin-top: 16px;
  display: flex; gap: 12px; flex-wrap: wrap; }}
</style>
</head>
<body>
<div class="wrap">
  <header>
    <div>
      <h1>HighlightMoment 检测进度</h1>
      <div class="sub">{html.escape(video_name)}</div>
    </div>
    <div class="badges">
      <span class="badge mode">{mode_label}</span>
      <span class="badge {html.escape(status)}" id="status-badge">{html.escape(status_label)}</span>
    </div>
  </header>
  {error_html}
  <section class="panel">
    <div class="progress-head">
      <span id="stage-label">{html.escape(_STAGE_LABELS.get(stage, stage))}</span>
      <span id="progress-percent">{percent}%</span>
    </div>
    <div class="track"><div class="fill" id="progress-fill"></div></div>
    <div class="activity" id="activity-text">{html.escape(state.get("activity", ""))}</div>
    <div class="updated" id="updated-at">最近更新：{html.escape(state.get("updatedAt", ""))}</div>
    <div class="stats" id="stats">{stats_html}</div>
  </section>
  <div id="candidate-panel">{candidate_html}</div>
  <section class="review-shell">
    <div class="review-head">
      <h2>检测到的片段</h2>
      <div class="review-toolbar">
        <div class="review-counts">
          <span class="chip">待确认 <span id="review-pending">0</span></span>
          <span class="chip ok">真进球 <span id="review-correct">0</span></span>
          <span class="chip bad">误检 <span id="review-false">0</span></span>
        </div>
        <button class="review-filter active" data-filter="all" type="button">全部</button>
        <button class="review-filter" data-filter="pending" type="button">待确认</button>
        <button class="review-filter" data-filter="correct" type="button">真进球</button>
        <button class="review-filter" data-filter="false" type="button">误检</button>
        <button class="review-filter" id="review-export" type="button">导出确认结果</button>
      </div>
    </div>
    <div class="review-layout">
      <div class="player-pane">
        <div class="player-stage">
          <video id="main-player" controls playsinline preload="metadata"></video>
          <div class="player-empty" id="player-empty">点击右侧片段开始预览</div>
        </div>
        <div class="player-info">
          <div class="player-title" id="player-title">--</div>
          <div class="player-meta" id="player-meta">点击右侧列表切换片段</div>
          <div class="player-actions">
            <button id="prev-btn" class="nav-btn" type="button">← 上一个</button>
            <button id="mark-correct" class="review-btn correct" data-label="correct" type="button">✓ 真进球</button>
            <button id="mark-false" class="review-btn false" data-label="false" type="button">✗ 误检</button>
            <button id="next-btn" class="nav-btn" type="button">下一个 →</button>
          </div>
          <div class="player-hint">快捷键：← / → 切换片段，1 真进球，2 误检；确认后自动跳到下一条</div>
        </div>
      </div>
      <div class="clip-pane" id="events-wrapper">
        {events_html}
      </div>
    </div>
    {more_html}
  </section>
  <footer>
    {log_html}
    <span id="refresh-note">{footer}</span>
  </footer>
</div>
<script>
{script_js}
</script>
</body>
</html>
"""

    def _render_event(self, event: dict) -> str:
        view = _event_view(event, self.out_dir)
        if view["thumb"]:
            thumb_html = (
                f'<img src="{html.escape(view["thumb"])}" alt="片段缩略图" loading="lazy">'
            )
        else:
            thumb_html = "缩略图生成中" if view["pending"] else "无缩略图"
        probability = view["probability"]
        probability_attr = (
            f"{float(probability):.6f}"
            if isinstance(probability, (int, float))
            else ""
        )
        index_attr = str(int(view["index"])) if isinstance(view["index"], int) else ""
        timestamp_attr = (
            f"{float(view['timestamp']):.3f}"
            if isinstance(view["timestamp"], (int, float))
            else ""
        )
        return (
            '<article class="clip-item"'
            f' data-review-key="{html.escape(view["key"])}"'
            f' data-index="{html.escape(index_attr)}"'
            f' data-timestamp="{html.escape(timestamp_attr)}"'
            f' data-probability="{html.escape(probability_attr)}"'
            f' data-outcome="{html.escape(view["outcome"])}"'
            f' data-clip="{html.escape(view["clip"] or "")}"'
            f' data-thumb="{html.escape(view["thumb"] or "")}"'
            f' data-title="{html.escape(view["title"])}"'
            f' data-meta="{html.escape(view["meta"])}">'
            f'<div class="clip-thumb">{thumb_html}</div>'
            '<div class="clip-body">'
            f'<div class="clip-title"><span>{html.escape(view["title"])}</span>'
            '<span class="verdict-chip muted">待确认</span></div>'
            f'<div class="clip-meta">{html.escape(view["meta"])}</div>'
            "</div></article>"
        )
