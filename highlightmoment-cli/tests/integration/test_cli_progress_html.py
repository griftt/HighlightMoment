import json
from pathlib import Path

from highlightmoment_cli import cli


def test_analyze_writes_progress_html_and_reports_path(tmp_path: Path, monkeypatch):
    out = tmp_path / "out"
    called = {}

    def fake_analyze_video(**kwargs):
        called.update(kwargs)
        logger = kwargs["logger"]
        logger.info("analyzer", "progress", stage="detecting", percent=50)
        logger.info(
            "analyzer",
            "event #1 confirmed",
            stage="detecting",
            timestamp=26.026,
        )
        logger.info(
            "analyzer",
            "clip exported",
            stage="exporting",
            index=1,
            path=str(out / "clip_001.mp4"),
        )
        return {
            "schemaVersion": 1,
            "video": {"path": str(kwargs["video_path"])},
            "config": {},
            "model": {"name": "test", "sha256": "x"},
            "summary": {
                "goals": 1,
                "confirmed": 1,
                "ambiguous": 0,
                "elapsedSec": 1.2,
                "provider": "cpu",
                "log": str(logger.log_path),
            },
            "events": [
                {
                    "index": 1,
                    "timestamp": 26.026,
                    "status": "confirmed",
                    "confidence": 0.9,
                    "clip": str(out / "clip_001.mp4"),
                    "thumb": None,
                    "evidence": {
                        "probability": 0.9,
                        "outcome": "made_swish_or_clean",
                    },
                }
            ],
            "warnings": [],
        }

    monkeypatch.setattr(
        cli,
        "ensure_model",
        lambda *a, **k: (
            tmp_path / "m.onnx",
            type("E", (), {"name": "test", "sha256": "x"})(),
        ),
    )
    monkeypatch.setattr(
        cli,
        "YoloOnnxInference",
        lambda *a, **k: type("I", (), {"provider": "cpu"})(),
    )
    monkeypatch.setattr(cli, "analyze_video", fake_analyze_video)
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")

    code = cli.main(["analyze", str(video), "--out", str(out), "--json"])
    assert code == 0
    data = json.loads((out / "result.json").read_text(encoding="utf-8"))
    assert data["summary"]["progressHtml"] == str(out / "progress.html")
    page = (out / "progress.html").read_text(encoding="utf-8")
    assert "检测完成" in page
    assert "clip_001.mp4" in page
    assert "26.0" in page
    assert 'http-equiv="refresh"' not in page
    assert called["emit_clips"] is True


def test_analyze_error_marks_progress_html_failed(tmp_path: Path, monkeypatch):
    out = tmp_path / "out"

    def boom(**kwargs):
        raise RuntimeError("boom")

    monkeypatch.setattr(
        cli,
        "ensure_model",
        lambda *a, **k: (
            tmp_path / "m.onnx",
            type("E", (), {"name": "test", "sha256": "x"})(),
        ),
    )
    monkeypatch.setattr(
        cli,
        "YoloOnnxInference",
        lambda *a, **k: type("I", (), {"provider": "cpu"})(),
    )
    monkeypatch.setattr(cli, "analyze_video", boom)
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")

    code = cli.main(["analyze", str(video), "--out", str(out), "--json"])
    assert code == 4
    page = (out / "progress.html").read_text(encoding="utf-8")
    assert "检测失败" in page
    assert "boom" in page
