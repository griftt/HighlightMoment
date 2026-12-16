import json
from pathlib import Path

import pytest

from highlightmoment_cli import cli, analyzer


def test_analyze_command_writes_result_json_and_log(tmp_path: Path, monkeypatch):
    called = {}

    def fake_analyze_video(**kwargs):
        called.update(kwargs)
        return {
            "schemaVersion": 1,
            "video": {"path": str(kwargs["video_path"])},
            "config": {},
            "model": {"name": "test", "sha256": "x"},
            "summary": {"goals": 0, "confirmed": 0, "ambiguous": 0, "elapsedSec": 0.1,
                        "provider": "cpu", "log": str(kwargs["logger"].log_path)},
            "events": [],
            "warnings": [],
        }

    monkeypatch.setattr(cli, "ensure_model", lambda *a, **k: (tmp_path / "m.onnx", type("E", (), {"name": "test", "sha256": "x"})()))
    monkeypatch.setattr(cli, "YoloOnnxInference", lambda *a, **k: type("I", (), {"provider": "cpu"})())
    monkeypatch.setattr(cli, "analyze_video", fake_analyze_video)

    video = tmp_path / "录像 1.mp4"
    video.write_bytes(b"x")
    out = tmp_path / "out"
    code = cli.main(["analyze", str(video), "--out", str(out), "--json"])
    assert code == 0
    assert (out / "result.json").exists()
    data = json.loads((out / "result.json").read_text(encoding="utf-8"))
    assert data["schemaVersion"] == 1
    assert called["emit_clips"] is True
    assert called["emit_thumbs"] is True


def test_models_list_command(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(cli, "load_manifest", lambda root: [])
    code = cli.main(["models", "list", "--json"])
    assert code == 0
