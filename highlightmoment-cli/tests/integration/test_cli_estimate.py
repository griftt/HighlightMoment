import json
from pathlib import Path

from highlightmoment_cli import cli


def _fake_meta(duration: float, width: int = 1920, height: int = 1080):
    return type("M", (), {"duration": duration, "width": width, "height": height})()


def test_estimate_cli_decision_mode_json(tmp_path: Path, monkeypatch, capsys):
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")
    monkeypatch.setattr(cli, "probe_video", lambda p: _fake_meta(7200.0))
    code = cli.main([
        "estimate", str(video),
        "--decision-model", "gemini-decision-2",
        "--json",
    ])
    assert code == 0
    payload = json.loads(capsys.readouterr().out)
    assert payload["mode"] == "decision"
    assert payload["model"] == "gemini-decision-2"
    assert payload["duration"] == 7200.0
    assert payload["width"] == 1920
    assert payload["height"] == 1080
    assert payload["estimate"]["text"].startswith("约 ")
    assert payload["breakdown"]["candidates"]["expected"] == 740
    assert payload["breakdown"]["reviewClipSeconds"] > 0
    assert payload["breakdown"]["finalClipSeconds"] > 0


def test_estimate_cli_local_mode_and_time_range(tmp_path: Path, monkeypatch, capsys):
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")
    monkeypatch.setattr(cli, "probe_video", lambda p: _fake_meta(7200.0))
    code = cli.main([
        "estimate", str(video),
        "--start", "600", "--end", "4200",
        "--json",
    ])
    assert code == 0
    payload = json.loads(capsys.readouterr().out)
    assert payload["mode"] == "local"
    assert payload["analyzedDuration"] == 3600.0
    assert payload["estimate"]["text"].startswith("约 ")


def test_estimate_cli_rejects_invalid_time_range(tmp_path: Path, monkeypatch, capsys):
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")
    monkeypatch.setattr(cli, "probe_video", lambda p: _fake_meta(100.0))
    code = cli.main(["estimate", str(video), "--start", "50", "--end", "40", "--json"])
    assert code == 2
    payload = json.loads(capsys.readouterr().out)
    assert payload["error"]["code"] == "INVALID_TIME_RANGE"
