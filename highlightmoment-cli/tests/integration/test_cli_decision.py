import json
from pathlib import Path

from highlightmoment_cli import cli


def _fake_result(kwargs):
    return {
        "schemaVersion": 1,
        "video": {"path": str(kwargs["video_path"])},
        "config": {"decisionModel": kwargs["decision_config"].model},
        "model": {"name": "test", "sha256": "x"},
        "summary": {
            "goals": 0,
            "confirmed": 0,
            "ambiguous": 0,
            "elapsedSec": 0.1,
            "provider": "cpu",
            "log": str(kwargs["logger"].log_path),
        },
        "events": [],
        "warnings": [],
        "decision": {"model": kwargs["decision_config"].model},
    }


def _patch_model(monkeypatch, tmp_path):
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


def test_decision_mode_allows_auto_rim_without_rim_box(tmp_path, monkeypatch):
    monkeypatch.setenv("GEMINI_API_KEY", "test-key")
    called = {}

    def fake_decision(**kwargs):
        called.update(kwargs)
        return _fake_result(kwargs)

    monkeypatch.setattr(cli, "analyze_video_with_decision", fake_decision)
    _patch_model(monkeypatch, tmp_path)
    video = tmp_path / "v.mp4"
    video.write_bytes(b"x")
    out = tmp_path / "out"
    code = cli.main([
        "analyze", str(video), "--out", str(out),
        "--decision-model", "gemini-decision-2", "--json",
    ])
    assert code == 0
    assert called["config"].initial_calibrated_box is None
    assert called["decision_config"].model == "gemini-decision-2"
    assert (out / "result.json").exists()


def test_decision_mode_requires_api_key(tmp_path, monkeypatch, capsys):
    monkeypatch.delenv("GEMINI_API_KEY", raising=False)
    video = tmp_path / "v.mp4"
    video.write_bytes(b"x")
    code = cli.main([
        "analyze", str(video), "--out", str(tmp_path / "out"),
        "--decision-model", "gemini-decision-2",
        "--rim-box", "0.4,0.2,0.1,0.05", "--json",
    ])
    payload = json.loads(capsys.readouterr().out)
    assert code == 2
    assert payload["error"]["code"] == "INVALID_ARGUMENT"
    assert "GEMINI_API_KEY" in payload["error"]["hint"]


def test_decision_mode_rejects_inverted_thresholds(tmp_path, monkeypatch, capsys):
    monkeypatch.setenv("GEMINI_API_KEY", "test-key")
    video = tmp_path / "v.mp4"
    video.write_bytes(b"x")
    code = cli.main([
        "analyze", str(video), "--out", str(tmp_path / "out"),
        "--decision-model", "gemini-decision-2",
        "--rim-box", "0.4,0.2,0.1,0.05",
        "--decision-confirm-threshold", "0.4",
        "--decision-review-threshold", "0.6", "--json",
    ])
    payload = json.loads(capsys.readouterr().out)
    assert code == 2
    assert payload["error"]["code"] == "INVALID_ARGUMENT"


def test_decision_mode_calls_decision_service_and_writes_result(tmp_path, monkeypatch):
    monkeypatch.setenv("GEMINI_API_KEY", "test-key")
    called = {}

    def fake_decision(**kwargs):
        called.update(kwargs)
        return _fake_result(kwargs)

    monkeypatch.setattr(cli, "analyze_video_with_decision", fake_decision)
    _patch_model(monkeypatch, tmp_path)
    video = tmp_path / "v.mp4"
    video.write_bytes(b"x")
    out = tmp_path / "out"
    code = cli.main([
        "analyze", str(video), "--out", str(out),
        "--decision-model", "gemini-decision-2",
        "--rim-box", "0.4,0.2,0.1,0.05",
        "--decision-sample-fps", "6",
        "--decision-pre", "2.5",
        "--decision-post", "3.5",
        "--decision-confirm-threshold", "0.8",
        "--decision-review-threshold", "0.5",
        "--decision-concurrency", "2",
        "--decision-max-candidates", "50",
        "--decision-clip-height", "1080",
        "--json",
    ])
    assert code == 0
    cfg = called["decision_config"]
    assert cfg.model == "gemini-decision-2"
    assert cfg.resolution == "high"
    assert cfg.sample_fps == 6.0
    assert cfg.pre_seconds == 2.5
    assert cfg.post_seconds == 3.5
    assert cfg.confirm_threshold == 0.8
    assert cfg.review_threshold == 0.5
    assert cfg.concurrency == 2
    assert cfg.max_candidates == 50
    assert cfg.clip_height == 1080
    assert called["config"].initial_calibrated_box.x == 0.4
    data = json.loads((out / "result.json").read_text(encoding="utf-8"))
    assert data["decision"]["model"] == "gemini-decision-2"


def test_decision_mode_uses_api_key_file(tmp_path, monkeypatch):
    monkeypatch.delenv("GEMINI_API_KEY", raising=False)
    key_file = tmp_path / "gemini.key"
    key_file.write_text("file-secret\n", encoding="utf-8")
    called = {}

    def fake_decision(**kwargs):
        called.update(kwargs)
        return _fake_result(kwargs)

    monkeypatch.setattr(cli, "analyze_video_with_decision", fake_decision)
    _patch_model(monkeypatch, tmp_path)
    video = tmp_path / "v.mp4"
    video.write_bytes(b"x")
    code = cli.main([
        "analyze", str(video), "--out", str(tmp_path / "out"),
        "--decision-model", "gemini-decision-2",
        "--rim-box", "0.4,0.2,0.1,0.05",
        "--decision-api-key-file", str(key_file), "--json",
    ])
    assert code == 0
    assert called["decision_config"].api_key_file == str(key_file)
