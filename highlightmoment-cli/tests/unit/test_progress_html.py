from pathlib import Path

from highlightmoment_cli.output.progress_html import ProgressDashboard


def _dashboard(tmp_path: Path, *, mode: str = "local", clock=None) -> ProgressDashboard:
    kwargs = {}
    if clock is not None:
        kwargs["clock"] = clock
    return ProgressDashboard(
        tmp_path / "progress.html",
        video=tmp_path / "game.mp4",
        out_dir=tmp_path,
        mode=mode,
        min_write_interval=0.0,
        **kwargs,
    )


def test_dashboard_start_renders_running_page(tmp_path: Path):
    dashboard = _dashboard(tmp_path, mode="decision")
    dashboard.start()
    text = dashboard.path.read_text(encoding="utf-8")
    assert "game.mp4" in text
    assert "AI 检测模式" in text
    assert "检测中" in text
    assert 'http-equiv="refresh"' in text


def test_dashboard_tracks_local_event_paths_and_finishes(tmp_path: Path):
    dashboard = _dashboard(tmp_path)
    dashboard.start()
    dashboard.handle_record(
        "info",
        "analyzer",
        "event #1 confirmed",
        {"stage": "detecting", "timestamp": 26.026},
    )
    dashboard.handle_record(
        "info",
        "analyzer",
        "clip exported",
        {"stage": "exporting", "index": 1, "path": str(tmp_path / "clip_001.mp4")},
    )
    dashboard.handle_record(
        "info",
        "analyzer",
        "thumbnail exported",
        {
            "stage": "exporting",
            "index": 1,
            "path": str(tmp_path / "thumbs" / "001.jpg"),
        },
    )
    text = dashboard.render()
    assert "00:26.0" in text
    assert 'class="clip-item"' in text
    assert "clip_001.mp4" in text
    assert "thumbs/001.jpg" in text

    dashboard.finish(
        {
            "summary": {"goals": 1, "elapsedSec": 12.5},
            "events": [
                {
                    "index": 1,
                    "timestamp": 26.026,
                    "status": "confirmed",
                    "confidence": 0.9,
                    "clip": str(tmp_path / "clip_001.mp4"),
                    "thumb": str(tmp_path / "thumbs" / "001.jpg"),
                    "evidence": {"probability": 0.9, "outcome": "made_swish_or_clean"},
                }
            ],
        }
    )
    final_text = dashboard.path.read_text(encoding="utf-8")
    assert "检测完成" in final_text
    assert "检测中" not in final_text
    assert 'http-equiv="refresh"' not in final_text
    assert "clip_001.mp4" in final_text


def test_dashboard_tracks_decision_candidates(tmp_path: Path):
    dashboard = _dashboard(tmp_path, mode="decision")
    dashboard.start()
    dashboard.handle_record(
        "info",
        "decision",
        "candidate scan finished",
        {"stage": "cutting", "kept": 4, "candidates": 4},
    )
    dashboard.handle_record(
        "info",
        "decision",
        "evaluating candidates",
        {"stage": "evaluating", "count": 4},
    )
    dashboard.handle_record(
        "info",
        "decision",
        "candidate evaluated",
        {
            "stage": "evaluating",
            "index": 1,
            "timestamp": 26.026,
            "probability": 0.92,
            "outcome": "made_swish_or_clean",
            "status": "confirmed",
        },
    )
    dashboard.handle_record(
        "info",
        "decision",
        "candidate evaluated",
        {
            "stage": "evaluating",
            "index": 2,
            "timestamp": 34.434,
            "probability": 0.02,
            "outcome": "no_shot_or_unclear",
            "status": "rejected",
        },
    )
    text = dashboard.render()
    assert "已评估 2/4" in text
    assert "确认 1" in text
    assert "拒绝 1" in text
    assert "made_swish_or_clean" in text
    assert "00:26.0" in text
    assert ">26.026<" not in text


def test_dashboard_throttles_writes(tmp_path: Path):
    now = [0.0]
    dashboard = ProgressDashboard(
        tmp_path / "progress.html",
        video=tmp_path / "game.mp4",
        out_dir=tmp_path,
        mode="local",
        min_write_interval=2.0,
        clock=lambda: now[0],
    )
    dashboard.start()
    first = dashboard.path.read_text(encoding="utf-8")
    now[0] = 0.5
    dashboard.handle_record(
        "info",
        "analyzer",
        "event #1 confirmed",
        {"stage": "detecting", "timestamp": 5.0},
    )
    assert dashboard.path.read_text(encoding="utf-8") == first
    now[0] = 2.5
    dashboard.handle_record(
        "info",
        "analyzer",
        "event #1 confirmed",
        {"stage": "detecting", "timestamp": 5.0},
    )
    updated = dashboard.path.read_text(encoding="utf-8")
    assert updated != first
    assert "00:05.0" in updated


def test_dashboard_error_and_cancel_pages(tmp_path: Path):
    dashboard = _dashboard(tmp_path)
    dashboard.start()
    dashboard.finish_error("boom")
    text = dashboard.path.read_text(encoding="utf-8")
    assert "检测失败" in text
    assert "boom" in text
    assert 'http-equiv="refresh"' not in text

    other = _dashboard(tmp_path / "other")
    other.start()
    other.finish_cancelled()
    cancelled = other.path.read_text(encoding="utf-8")
    assert "已取消" in cancelled
    assert 'http-equiv="refresh"' not in cancelled


def test_dashboard_event_renders_player_and_clip_list(tmp_path: Path):
    dashboard = _dashboard(tmp_path)
    dashboard.start()
    dashboard.handle_record(
        "info",
        "analyzer",
        "event #1 confirmed",
        {"stage": "detecting", "timestamp": 12.5},
    )
    dashboard.handle_record(
        "info",
        "analyzer",
        "clip exported",
        {"stage": "exporting", "index": 1, "path": str(tmp_path / "clip_001.mp4")},
    )
    dashboard.handle_record(
        "info",
        "analyzer",
        "thumbnail exported",
        {"stage": "exporting", "index": 1, "path": str(tmp_path / "thumbs" / "001.jpg")},
    )
    text = dashboard.render()
    assert 'id="main-player"' in text
    assert 'id="clip-list"' in text
    assert 'data-clip="clip_001.mp4"' in text
    assert 'data-thumb="thumbs/001.jpg"' in text
    assert 'data-title="#001 · 00:12.5"' in text
    assert 'id="mark-correct"' in text
    assert 'id="mark-false"' in text
    assert "ArrowLeft" in text
    assert "ArrowRight" in text


def test_dashboard_event_supports_review_confirmation(tmp_path: Path):
    dashboard = _dashboard(tmp_path, mode="decision")
    dashboard.start()
    dashboard.handle_record(
        "info",
        "decision",
        "candidate evaluated",
        {
            "stage": "evaluating",
            "index": 1,
            "timestamp": 12.5,
            "probability": 0.93,
            "outcome": "made_swish_or_clean",
            "status": "confirmed",
        },
    )
    dashboard.handle_record(
        "info",
        "decision",
        "clip exported",
        {"index": 1, "path": str(tmp_path / "clip_001.mp4")},
    )
    text = dashboard.render()
    assert "review-toolbar" in text
    assert 'data-label="correct"' in text
    assert 'data-label="false"' in text
    assert 'data-review-key="1:12.5"' in text
    assert "localStorage" in text
    assert "review-export" in text


def test_dashboard_writes_state_script_for_live_updates(tmp_path: Path):
    dashboard = _dashboard(tmp_path, mode="decision")
    dashboard.start()
    dashboard.handle_record(
        "info",
        "decision",
        "candidate evaluated",
        {
            "stage": "evaluating",
            "index": 1,
            "timestamp": 12.5,
            "probability": 0.93,
            "outcome": "made_swish_or_clean",
            "status": "confirmed",
        },
    )
    dashboard.handle_record(
        "info",
        "decision",
        "clip exported",
        {"stage": "exporting", "index": 1, "path": str(tmp_path / "clip_001.mp4")},
    )
    state_text = dashboard.state_path.read_text(encoding="utf-8")
    assert state_text.startswith("window.__HM_PROGRESS_STATE__ = ")
    assert "clip_001.mp4" in state_text
    assert '"evaluated": 1' in state_text
    assert '"clip": "clip_001.mp4"' in state_text

    page = dashboard.path.read_text(encoding="utf-8")
    assert "pollState" in page
    assert "progress-state.js" in page
    assert '<noscript><meta http-equiv="refresh" content="2"></noscript>' in page


def test_dashboard_trailing_flush_writes_latest_throttled_state(tmp_path: Path):
    import time

    dashboard = ProgressDashboard(
        tmp_path / "progress.html",
        video=tmp_path / "game.mp4",
        out_dir=tmp_path,
        mode="local",
        min_write_interval=0.05,
    )
    dashboard.start()
    dashboard.handle_record(
        "info",
        "analyzer",
        "event #1 confirmed",
        {"stage": "detecting", "timestamp": 5.0},
    )
    dashboard.handle_record(
        "info",
        "analyzer",
        "event #2 confirmed",
        {"stage": "detecting", "timestamp": 9.0},
    )
    time.sleep(0.2)
    state_text = dashboard.state_path.read_text(encoding="utf-8")
    assert "00:09.0" in state_text
    assert "00:09.0" in dashboard.path.read_text(encoding="utf-8")


def test_dashboard_tracks_export_progress_messages(tmp_path: Path):
    dashboard = _dashboard(tmp_path, mode="decision")
    dashboard.start()
    dashboard.handle_record(
        "info",
        "decision",
        "exporting confirmed clips 2/4",
        {"stage": "exporting", "done": 2, "total": 4, "percent": 50},
    )
    state = dashboard.client_state()
    assert state["stage"] == "exporting"
    assert "2/4" in state["activity"]
    assert 0.95 <= state["progress"] < 0.99

    dashboard.handle_record(
        "info",
        "decision",
        "exporting thumbnails 1/2",
        {"stage": "exporting", "done": 1, "total": 2, "percent": 50},
    )
    state = dashboard.client_state()
    assert "缩略图" in state["activity"]
    assert state["progress"] >= 0.98
