import json
from pathlib import Path

import pytest

from highlightmoment_cli import cli, analyzer
from highlightmoment_cli.errors import ErrorCode, HMError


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
    assert called["config"].sensitivity == "highRecall"


def test_analyze_resolves_paths_to_absolute(tmp_path: Path, monkeypatch):
    monkeypatch.chdir(tmp_path)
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
    (tmp_path / "v.mp4").write_bytes(b"x")
    code = cli.main(["analyze", "v.mp4", "--out", "out", "--log-file", "custom.log", "--json"])
    assert code == 0
    assert Path(called["video_path"]).is_absolute()
    assert Path(called["out_dir"]).is_absolute()
    assert called["logger"].log_path.is_absolute()
    data = json.loads((tmp_path / "out" / "result.json").read_text(encoding="utf-8"))
    assert Path(data["video"]["path"]).is_absolute()
    assert Path(data["summary"]["log"]).is_absolute()


def test_models_list_command(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(cli, "load_manifest", lambda root: [])
    code = cli.main(["models", "list", "--json"])
    assert code == 0


def test_clip_rejects_malformed_timestamp(tmp_path: Path, monkeypatch):
    video = tmp_path / "v.mp4"
    video.write_bytes(b"x")
    monkeypatch.setattr(cli, "probe_video", lambda p: type("M", (), {"duration": 5.0})())
    events = tmp_path / "events.json"
    events.write_text('{"events": [{"index": 1, "timestamp": "abc"}]}', encoding="utf-8")
    code = cli.main(["clip", str(video), "--events", str(events), "--out", str(tmp_path / "out"), "--json"])
    assert code == 2


def test_clip_rejects_top_level_array(tmp_path: Path, monkeypatch):
    video = tmp_path / "v.mp4"
    video.write_bytes(b"x")
    monkeypatch.setattr(cli, "probe_video", lambda p: type("M", (), {"duration": 5.0})())
    events = tmp_path / "events.json"
    events.write_text('[{"timestamp": 1.0}]', encoding="utf-8")
    code = cli.main(["clip", str(video), "--events", str(events), "--out", str(tmp_path / "out"), "--json"])
    assert code == 2


def test_clip_all_failures_return_error_code(tmp_path: Path, monkeypatch):
    video = tmp_path / "v.mp4"
    video.write_bytes(b"x")
    events = tmp_path / "events.json"
    events.write_text('{"events": [{"index": 1, "timestamp": 1.0}]}', encoding="utf-8")
    monkeypatch.setattr(cli, "probe_video", lambda p: type("M", (), {"duration": 5.0})())

    def fake_export(*args, **kwargs):
        return [{
            "index": 1, "timestamp": 1.0, "start": 0.0, "end": 2.0,
            "path": None, "ok": False,
            "error": {"code": "FFMPEG_FAILED", "message": "boom", "stage": "clip", "hint": "x"},
        }]

    monkeypatch.setattr(cli, "export_clips", fake_export)
    code = cli.main(["clip", str(video), "--events", str(events), "--out", str(tmp_path / "out"), "--json"])
    assert code == 4


def test_analyze_error_is_written_to_run_log(tmp_path: Path, monkeypatch):
    def fail_model(*args, **kwargs):
        raise HMError(ErrorCode.MODEL_NOT_FOUND, "model missing")

    monkeypatch.setattr(cli, "ensure_model", fail_model)
    video = tmp_path / "v.mp4"
    video.write_bytes(b"x")
    out = tmp_path / "out"
    code = cli.main(["analyze", str(video), "--out", str(out), "--json"])
    assert code == 3
    logs = list((out / "logs").glob("analyze-*.log"))
    assert logs
    text = logs[0].read_text(encoding="utf-8")
    assert "[ERROR]" in text
    assert "MODEL_NOT_FOUND" in text


def test_unexpected_error_prints_and_logs_traceback(tmp_path: Path, monkeypatch, capsys):
    monkeypatch.setattr(
        cli,
        "ensure_model",
        lambda *a, **k: (tmp_path / "m.onnx", type("E", (), {"name": "test", "sha256": "x"})()),
    )
    monkeypatch.setattr(cli, "YoloOnnxInference", lambda *a, **k: type("I", (), {"provider": "cpu"})())

    def boom(**kwargs):
        raise RuntimeError("boom")

    monkeypatch.setattr(cli, "analyze_video", boom)
    video = tmp_path / "v.mp4"
    video.write_bytes(b"x")
    out = tmp_path / "out"
    code = cli.main(["analyze", str(video), "--out", str(out), "--json"])
    captured = capsys.readouterr()
    assert code == 4
    assert "Traceback" in captured.err
    logs = list((out / "logs").glob("analyze-*.log"))
    assert logs and "Traceback" in logs[0].read_text(encoding="utf-8")


def test_analyze_emits_activity_lines_to_stderr(tmp_path: Path, monkeypatch, capsys):
    def fake_analyze_video(**kwargs):
        kwargs["logger"].info("analyzer", "progress", stage="detecting", percent=50)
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
    video = tmp_path / "v.mp4"
    video.write_bytes(b"x")
    out = tmp_path / "out"
    code = cli.main(["analyze", str(video), "--out", str(out), "--json"])
    err = capsys.readouterr().err
    assert code == 0
    assert "analyze started" in err
    assert "progress" in err
    assert "result saved" in err


def test_wait_streams_job_activity_to_stderr(tmp_path: Path, monkeypatch, capsys):
    from highlightmoment_cli import jobs

    monkeypatch.setattr(jobs, "jobs_dir", lambda: tmp_path / "jobs")
    job_id = jobs.new_job_id()
    jobs.create_job(job_id, stage="analyzing", activity="detecting goals")
    jobs.update_job(job_id, progress=0.3)
    code = cli.main(["wait", job_id, "--timeout", "0", "--json"])
    err = capsys.readouterr().err
    assert code == 4
    assert "status=running" in err
    assert "stage=analyzing" in err
    assert "activity=detecting goals" in err


def test_analyze_passes_rim_box_to_config(tmp_path: Path, monkeypatch):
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
    video = tmp_path / "v.mp4"
    video.write_bytes(b"x")
    out = tmp_path / "out"
    code = cli.main([
        "analyze", str(video), "--out", str(out),
        "--rim-box", "0.42,0.18,0.16,0.10", "--json",
    ])
    assert code == 0
    cfg = called["config"]
    assert cfg.initial_calibrated_box is not None
    assert cfg.initial_calibrated_box.x == pytest.approx(0.42)
    assert cfg.initial_calibrated_box.y == pytest.approx(0.18)
    assert cfg.initial_calibrated_box.width == pytest.approx(0.16)
    assert cfg.initial_calibrated_box.height == pytest.approx(0.10)
    assert cfg.periodic_recalibration_interval is None


def test_analyze_rejects_invalid_rim_box(tmp_path: Path, capsys):
    video = tmp_path / "v.mp4"
    video.write_bytes(b"x")
    code = cli.main([
        "analyze", str(video), "--out", str(tmp_path / "out"),
        "--rim-box", "0.9,0.1,0.2,0.1", "--json",
    ])
    captured = capsys.readouterr()
    assert code == 2
    payload = json.loads(captured.out)
    assert payload["error"]["code"] == "INVALID_ARGUMENT"


def test_frame_command_writes_raw_and_grid_images(tmp_path: Path, capsys):
    import cv2
    import numpy as np

    video = tmp_path / "v.mp4"
    writer = cv2.VideoWriter(
        str(video), cv2.VideoWriter_fourcc(*"mp4v"), 10.0, (160, 90)
    )
    for i in range(20):
        frame = np.full((90, 160, 3), i * 10 % 255, dtype=np.uint8)
        writer.write(frame)
    writer.release()

    out = tmp_path / "frame_out"
    code = cli.main([
        "frame", str(video), "--out", str(out), "--time", "0.5", "--json",
    ])
    captured = capsys.readouterr()
    assert code == 0
    payload = json.loads(captured.out)
    assert payload["width"] == 1280
    assert payload["height"] == 720
    assert payload["time"] == pytest.approx(0.5)
    assert Path(payload["frame"]).is_file()
    assert Path(payload["grid"]).is_file()
    assert cv2.imread(payload["frame"]) is not None
    assert cv2.imread(payload["grid"]) is not None


def test_frame_command_rejects_out_of_range_time(tmp_path: Path, capsys):
    import cv2
    import numpy as np

    video = tmp_path / "v.mp4"
    writer = cv2.VideoWriter(
        str(video), cv2.VideoWriter_fourcc(*"mp4v"), 10.0, (160, 90)
    )
    for _ in range(10):
        writer.write(np.zeros((90, 160, 3), dtype=np.uint8))
    writer.release()

    code = cli.main([
        "frame", str(video), "--out", str(tmp_path / "out"),
        "--time", "99", "--json",
    ])
    captured = capsys.readouterr()
    assert code == 2
    assert json.loads(captured.out)["error"]["code"] == "INVALID_TIME_RANGE"


def test_frame_command_with_rim_box_writes_marked_image(tmp_path: Path, capsys):
    import cv2
    import numpy as np

    video = tmp_path / "v.mp4"
    writer = cv2.VideoWriter(
        str(video), cv2.VideoWriter_fourcc(*"mp4v"), 10.0, (160, 90)
    )
    for i in range(20):
        frame = np.full((90, 160, 3), i * 10 % 255, dtype=np.uint8)
        writer.write(frame)
    writer.release()

    out = tmp_path / "frame_out"
    code = cli.main([
        "frame", str(video), "--out", str(out), "--time", "0.5",
        "--rim-box", "0.40,0.10,0.20,0.10", "--json",
    ])
    captured = capsys.readouterr()
    assert code == 0
    payload = json.loads(captured.out)
    assert Path(payload["marked"]).is_file()
    assert cv2.imread(payload["marked"]) is not None


def test_analyze_net_motion_verification_flag_defaults_off_and_can_enable(
    tmp_path: Path, monkeypatch
):
    called = []

    def fake_analyze_video(**kwargs):
        called.append(kwargs)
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
    video = tmp_path / "v.mp4"
    video.write_bytes(b"x")

    code = cli.main(["analyze", str(video), "--out", str(tmp_path / "out1"), "--json"])
    assert code == 0
    assert called[-1]["config"].net_motion_verification is False
    assert called[-1]["config"].net_motion_threshold == pytest.approx(0.012)
    assert called[-1]["config"].net_motion_confirm_threshold == pytest.approx(0.02)

    code = cli.main([
        "analyze", str(video), "--out", str(tmp_path / "out2"),
        "--net-motion-verification",
        "--net-motion-threshold", "0.03",
        "--net-motion-confirm-threshold", "0.05",
        "--json",
    ])
    assert code == 0
    assert called[-1]["config"].net_motion_verification is True
    assert called[-1]["config"].net_motion_threshold == pytest.approx(0.03)
    assert called[-1]["config"].net_motion_confirm_threshold == pytest.approx(0.05)


def test_analyze_ball_tracker_flag_defaults_to_oc_sort_and_can_switch(
    tmp_path: Path, monkeypatch
):
    called = []

    def fake_analyze_video(**kwargs):
        called.append(kwargs)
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
    video = tmp_path / "v.mp4"
    video.write_bytes(b"x")

    assert cli.main(["analyze", str(video), "--out", str(tmp_path / "o1"), "--json"]) == 0
    assert called[-1]["config"].ball_tracker == "ocSort"

    assert cli.main([
        "analyze", str(video), "--out", str(tmp_path / "o2"),
        "--ball-tracker", "legacy", "--json",
    ]) == 0
    assert called[-1]["config"].ball_tracker == "legacy"
