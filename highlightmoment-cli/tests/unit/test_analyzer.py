from pathlib import Path
import threading

import numpy as np
import pytest

from highlightmoment_cli import analyzer
from highlightmoment_cli.config import AnalysisConfig, ClipConfig
from highlightmoment_cli.domain import BoundingBox, DetectedObject
from highlightmoment_cli.errors import ErrorCode, HMError
from highlightmoment_cli.logging_utils import HMLogger
from highlightmoment_cli.video.reader import VideoMeta


class FakeReader:
    instances = []
    script = []  # list of (timestamp, objects)

    def __init__(self, path, start_time=None, end_time=None, rotate180=False, max_fps=None, logger=None):
        self.meta = VideoMeta(Path(path), duration=10.0, fps=10.0, width=160, height=90)
        self.rotate180 = rotate180
        self.max_fps = max_fps
        FakeReader.instances.append(self)

    def frames(self):
        for ts, objs in FakeReader.script:
            frame = np.zeros((90, 160, 3), dtype=np.uint8)
            yield ts, frame


class FakeInference:
    def __init__(self, *args, **kwargs):
        self.provider = "cpu"
        self.script = {}
        self.calls = []

    def detect(self, frame, label_filter=None):
        ts = FakeInference.current_ts
        self.calls.append(ts)
        objs = FakeInference.script.get(ts, [])
        if label_filter is not None:
            allowed = {l.lower() for l in label_filter}
            objs = [o for o in objs if o.label.lower() in allowed]
        return objs


def ball(x, y, w=0.10):
    return DetectedObject("ball", 0.95, BoundingBox(x - w / 2, y - w / 2, w, w))


def rim():
    return DetectedObject("rim", 0.9, BoundingBox(0.40, 0.10, 0.20, 0.05))


def test_analyze_builds_result_and_clips(tmp_path: Path, monkeypatch):
    FakeReader.instances = []
    FakeReader.script = [(0.0, []), (0.04, [rim()]), (0.08, [ball(0.50, 0.125)]), (0.12, [ball(0.50, 0.20)])]
    FakeInference.script = {}
    FakeInference.current_ts = 0.0

    def fake_frames(self):
        for ts, objs in FakeReader.script:
            FakeInference.current_ts = ts
            FakeInference.script[ts] = objs
            yield ts, np.zeros((90, 160, 3), dtype=np.uint8)

    monkeypatch.setattr(FakeReader, "frames", fake_frames)
    monkeypatch.setattr(analyzer, "VideoReader", FakeReader)
    monkeypatch.setattr(analyzer, "YoloOnnxInference", FakeInference)

    cfg = AnalysisConfig(
        calibration_frames=1,
        frame_skip=1,
        initial_calibrated_box=BoundingBox(0.40, 0.10, 0.20, 0.05),
        event_cooldown=0.0,
        periodic_recalibration_interval=None,
        emit_ambiguous_goals=True,
    )
    logger = HMLogger(tmp_path / "run.log")
    result = analyzer.analyze_video(
        video_path=tmp_path / "v.mp4",
        config=cfg,
        inference=FakeInference(),
        out_dir=tmp_path / "out",
        logger=logger,
        model_name="test-model",
        model_sha256="abc",
        provider="cpu",
        emit_clips=False,
        emit_thumbs=False,
    )
    assert result["schemaVersion"] == 1
    assert result["summary"]["goals"] >= 1
    assert result["summary"]["log"] == str(tmp_path / "run.log")
    assert all({"index", "timestamp", "start", "end", "status"} <= set(e) for e in result["events"])
    logger.close()


def test_analyze_exports_clips_concurrently_while_reading(tmp_path: Path, monkeypatch):
    started = threading.Event()
    release = threading.Event()

    class SlowClipReader:
        def __init__(self, path, start_time=None, end_time=None, rotate180=False, max_fps=None, logger=None):
            self.meta = VideoMeta(Path(path), duration=10.0, fps=25.0, width=160, height=90)
            self.swaps_axes = False

        def frames(self):
            for ts, objs in [
                (0.0, []), (0.04, [ball(0.50, 0.125)]),
                (0.08, [ball(0.50, 0.17)]), (0.12, [ball(0.50, 0.20)]),
                (0.16, []),
            ]:
                if ts == 0.16:
                    # 读取还没结束时，后台剪辑必须已经被提交并开始执行
                    assert started.wait(1.0), "clip export did not start during analysis"
                    release.set()
                FakeInference.current_ts = ts
                FakeInference.script[ts] = objs
                yield ts, np.zeros((90, 160, 3), dtype=np.uint8)

    def fake_clip_video(source, start, duration, output, **kwargs):
        started.set()
        assert release.wait(1.0)
        Path(output).parent.mkdir(parents=True, exist_ok=True)
        Path(output).write_bytes(b"clip")
        return Path(output)

    def fake_thumb(source, timestamp, output, **kwargs):
        Path(output).parent.mkdir(parents=True, exist_ok=True)
        Path(output).write_bytes(b"thumb")
        return Path(output)

    monkeypatch.setattr(analyzer, "VideoReader", SlowClipReader)
    monkeypatch.setattr(analyzer, "YoloOnnxInference", FakeInference)
    monkeypatch.setattr(analyzer, "clip_video", fake_clip_video)
    monkeypatch.setattr(analyzer, "save_thumbnail", fake_thumb)
    FakeInference.script = {}
    FakeInference.current_ts = 0.0
    cfg = AnalysisConfig(
        calibration_frames=1,
        frame_skip=1,
        initial_calibrated_box=BoundingBox(0.40, 0.10, 0.20, 0.05),
        event_cooldown=0.0,
        periodic_recalibration_interval=None,
    )
    result = analyzer.analyze_video(
        video_path=tmp_path / "v.mp4", config=cfg, inference=FakeInference(),
        out_dir=tmp_path / "out", logger=HMLogger(tmp_path / "run.log"),
        model_name="m", model_sha256="x", provider="cpu",
        emit_clips=True, emit_thumbs=True, clip_config=ClipConfig(lead_time=1.0, trail_time=1.0),
    )
    assert result["events"][0]["clip"].endswith("clip_1_0s.mp4")
    assert result["events"][0]["thumb"] is not None


def test_net_motion_upgrades_ambiguous_and_keeps_confirmed(tmp_path: Path):
    from highlightmoment_cli.logic.net_motion import NetMotionGate, NetMotionSample

    cfg = AnalysisConfig(net_motion_verification=True, net_motion_confirm_threshold=0.02, emit_ambiguous_goals=False)
    samples = [NetMotionSample(4.35 + i * 0.05, 0.05, 5.0) for i in range(10)]
    sightings = [
        analyzer.BallSighting(3.8, (0.5, 0.12)),
        analyzer.BallSighting(4.1, (0.5, 0.13)),
        analyzer.BallSighting(5.0, (0.5, 0.18)),
    ]
    event = analyzer.DetectedEvent(
        timestamp=4.0,
        verdict=analyzer.GoalVerdict.AMBIGUOUS,
        evidence=analyzer.GoalEvidence(True, 0.1, analyzer.GoalStage2Outcome.INSUFFICIENT_FRAMES, 1, 0.01, 0.01),
        confidence=0.8,
    )
    out = analyzer._finish_motion_verification(
        event, 4.0, cfg,
        samples=samples,
        sightings=sightings,
        rim_box=BoundingBox(0.40, 0.10, 0.20, 0.05),
        logger=HMLogger(tmp_path / "m.log"),
    )
    assert out is not None
    assert out.verdict is analyzer.GoalVerdict.MADE
    assert out.evidence.net_motion_score == pytest.approx(0.05)


def test_adaptive_sampling_dense_during_calibration_then_sparse(tmp_path: Path, monkeypatch):
    FakeReader.instances = []
    FakeReader.script = [
        (0.0, [rim()]), (0.04, [rim()]), (0.08, [rim()]), (0.12, []),
    ]
    FakeInference.script = {ts: objs for ts, objs in FakeReader.script}
    FakeInference.current_ts = 0.0

    def fake_frames(self):
        for ts, _objs in FakeReader.script:
            FakeInference.current_ts = ts
            yield ts, np.zeros((90, 160, 3), dtype=np.uint8)

    monkeypatch.setattr(FakeReader, "frames", fake_frames)
    monkeypatch.setattr(analyzer, "VideoReader", FakeReader)
    monkeypatch.setattr(analyzer, "YoloOnnxInference", FakeInference)

    inference = FakeInference()
    cfg = AnalysisConfig(calibration_frames=3, periodic_recalibration_interval=None)
    analyzer.analyze_video(
        video_path=tmp_path / "v.mp4", config=cfg, inference=inference,
        out_dir=tmp_path / "out", logger=HMLogger(tmp_path / "run.log"),
        model_name="m", model_sha256="x", provider="cpu",
        emit_clips=False, emit_thumbs=False,
    )
    assert inference.calls == pytest.approx([0.0, 0.04, 0.08])


def test_adaptive_sampling_sparse_when_idle(tmp_path: Path, monkeypatch):
    FakeReader.instances = []
    FakeReader.script = [
        (0.0, [rim()]), (0.04, []), (0.08, []), (0.12, []),
        (0.16, []), (0.24, []),
    ]
    FakeInference.script = {ts: objs for ts, objs in FakeReader.script}
    FakeInference.current_ts = 0.0

    def fake_frames(self):
        for ts, _objs in FakeReader.script:
            FakeInference.current_ts = ts
            yield ts, np.zeros((90, 160, 3), dtype=np.uint8)

    monkeypatch.setattr(FakeReader, "frames", fake_frames)
    monkeypatch.setattr(analyzer, "VideoReader", FakeReader)
    monkeypatch.setattr(analyzer, "YoloOnnxInference", FakeInference)

    inference = FakeInference()
    cfg = AnalysisConfig(calibration_frames=1, periodic_recalibration_interval=None)
    analyzer.analyze_video(
        video_path=tmp_path / "v.mp4", config=cfg, inference=inference,
        out_dir=tmp_path / "out", logger=HMLogger(tmp_path / "run.log"),
        model_name="m", model_sha256="x", provider="cpu",
        emit_clips=False, emit_thumbs=False,
    )
    assert inference.calls == pytest.approx([0.0, 0.12, 0.24])


def test_analyzer_logs_startup_and_progress(tmp_path: Path, monkeypatch):
    FakeReader.instances = []
    FakeReader.script = [(0.0, []), (0.04, [])]
    FakeInference.script = {0.0: [], 0.04: []}
    FakeInference.current_ts = 0.0

    def fake_frames(self):
        for ts, _objs in FakeReader.script:
            FakeInference.current_ts = ts
            yield ts, np.zeros((90, 160, 3), dtype=np.uint8)

    monkeypatch.setattr(FakeReader, "frames", fake_frames)
    monkeypatch.setattr(analyzer, "VideoReader", FakeReader)
    monkeypatch.setattr(analyzer, "YoloOnnxInference", FakeInference)
    logger = HMLogger(tmp_path / "run.log")
    analyzer.analyze_video(
        video_path=tmp_path / "v.mp4",
        config=AnalysisConfig(periodic_recalibration_interval=None),
        inference=FakeInference(),
        out_dir=tmp_path / "out",
        logger=logger,
        model_name="m", model_sha256="x", provider="cpu",
        emit_clips=False, emit_thumbs=False,
    )
    logger.close()
    text = (tmp_path / "run.log").read_text(encoding="utf-8")
    assert "analysis started" in text
    assert "progress" in text


def test_persistent_inference_failure_raises(tmp_path: Path, monkeypatch):
    FakeReader.instances = []
    FakeReader.script = [(i / 25.0, []) for i in range(10)]

    def fake_frames(self):
        for ts, _objs in FakeReader.script:
            yield ts, np.zeros((90, 160, 3), dtype=np.uint8)

    class FailingInference:
        provider = "cpu"

        def detect(self, frame, label_filter=None):
            raise HMError(ErrorCode.MODEL_INFERENCE_FAILED, "boom")

    monkeypatch.setattr(FakeReader, "frames", fake_frames)
    monkeypatch.setattr(analyzer, "VideoReader", FakeReader)
    monkeypatch.setattr(analyzer, "YoloOnnxInference", FailingInference)

    with pytest.raises(HMError) as exc:
        analyzer.analyze_video(
            video_path=tmp_path / "v.mp4",
            config=AnalysisConfig(periodic_recalibration_interval=None),
            inference=FailingInference(),
            out_dir=tmp_path / "out",
            logger=HMLogger(tmp_path / "run.log"),
            model_name="m", model_sha256="x", provider="cpu",
            emit_clips=False, emit_thumbs=False,
        )
    assert exc.value.code is ErrorCode.MODEL_INFERENCE_FAILED


def test_net_motion_keeps_confirmed_goal_when_motion_weak(tmp_path: Path):
    from highlightmoment_cli.logic.net_motion import NetMotionSample

    cfg = AnalysisConfig(
        net_motion_verification=True,
        net_motion_threshold=0.012,
        net_motion_confirm_threshold=0.02,
        emit_ambiguous_goals=False,
    )
    samples = [NetMotionSample(4.35 + i * 0.05, 0.001, 1.0) for i in range(10)]
    event = analyzer.DetectedEvent(
        timestamp=4.0,
        verdict=analyzer.GoalVerdict.MADE,
        evidence=analyzer.GoalEvidence(
            True, 0.1, analyzer.GoalStage2Outcome.CONFIRMED, 2, 0.05, 0.01
        ),
        confidence=0.9,
    )
    out = analyzer._finish_motion_verification(
        event, 4.0, cfg,
        samples=samples, sightings=[],
        rim_box=BoundingBox(0.40, 0.10, 0.20, 0.05),
        logger=None,
    )
    assert out is not None
    assert out.verdict is analyzer.GoalVerdict.MADE
    assert out.evidence.net_motion_score == pytest.approx(0.001)


def test_net_motion_drops_ambiguous_when_motion_weak(tmp_path: Path):
    from highlightmoment_cli.logic.net_motion import NetMotionSample

    cfg = AnalysisConfig(
        net_motion_verification=True,
        net_motion_threshold=0.012,
        net_motion_confirm_threshold=0.02,
        emit_ambiguous_goals=True,
    )
    samples = [NetMotionSample(4.35 + i * 0.05, 0.001, 1.0) for i in range(10)]
    event = analyzer.DetectedEvent(
        timestamp=4.0,
        verdict=analyzer.GoalVerdict.AMBIGUOUS,
        evidence=analyzer.GoalEvidence(
            True, 0.1, analyzer.GoalStage2Outcome.INSUFFICIENT_FRAMES, 1, 0.01, 0.01
        ),
        confidence=0.8,
    )
    out = analyzer._finish_motion_verification(
        event, 4.0, cfg,
        samples=samples, sightings=[],
        rim_box=BoundingBox(0.40, 0.10, 0.20, 0.05),
        logger=None,
    )
    assert out is None


def test_net_motion_keeps_ambiguous_with_score_when_ball_not_reappearing(tmp_path: Path):
    from highlightmoment_cli.logic.net_motion import NetMotionSample

    cfg = AnalysisConfig(
        net_motion_verification=True,
        net_motion_threshold=0.012,
        net_motion_confirm_threshold=0.02,
        emit_ambiguous_goals=True,
    )
    samples = [NetMotionSample(4.35 + i * 0.05, 0.05, 5.0) for i in range(10)]
    event = analyzer.DetectedEvent(
        timestamp=4.0,
        verdict=analyzer.GoalVerdict.AMBIGUOUS,
        evidence=analyzer.GoalEvidence(
            True, 0.1, analyzer.GoalStage2Outcome.INSUFFICIENT_FRAMES, 1, 0.01, 0.01
        ),
        confidence=0.8,
    )
    out = analyzer._finish_motion_verification(
        event, 4.0, cfg,
        samples=samples,
        sightings=[analyzer.BallSighting(4.1, (0.5, 0.13))],
        rim_box=BoundingBox(0.40, 0.10, 0.20, 0.05),
        logger=None,
    )
    assert out is not None
    assert out.verdict is analyzer.GoalVerdict.AMBIGUOUS
    assert out.evidence.net_motion_score == pytest.approx(0.05)


def test_analyzer_caps_reader_fps_unless_net_motion_enabled(tmp_path: Path, monkeypatch):
    FakeReader.instances = []
    FakeReader.script = [(0.0, [])]
    monkeypatch.setattr(analyzer, "VideoReader", FakeReader)
    monkeypatch.setattr(analyzer, "YoloOnnxInference", FakeInference)
    FakeInference.script = {}
    FakeInference.current_ts = 0.0
    cfg = AnalysisConfig(
        calibration_frames=1,
        initial_calibrated_box=BoundingBox(0.40, 0.10, 0.20, 0.05),
        periodic_recalibration_interval=None,
    )
    analyzer.analyze_video(
        video_path=tmp_path / "v.mp4", config=cfg, inference=FakeInference(),
        out_dir=tmp_path / "out", logger=HMLogger(tmp_path / "run.log"),
        model_name="m", model_sha256="x", provider="cpu",
        emit_clips=False, emit_thumbs=False,
    )
    assert FakeReader.instances[-1].max_fps == 30.0

    cfg_net = AnalysisConfig(
        calibration_frames=1,
        initial_calibrated_box=BoundingBox(0.40, 0.10, 0.20, 0.05),
        periodic_recalibration_interval=None,
        net_motion_verification=True,
    )
    analyzer.analyze_video(
        video_path=tmp_path / "v.mp4", config=cfg_net, inference=FakeInference(),
        out_dir=tmp_path / "out", logger=HMLogger(tmp_path / "run.log"),
        model_name="m", model_sha256="x", provider="cpu",
        emit_clips=False, emit_thumbs=False,
    )
    assert FakeReader.instances[-1].max_fps is None


def test_analyzer_logs_activity_stages_and_progress_fields(tmp_path: Path, monkeypatch):
    FakeReader.instances = []
    FakeReader.script = [(0.0, []), (0.04, []), (0.08, [])]
    FakeInference.script = {0.0: [], 0.04: [], 0.08: []}
    FakeInference.current_ts = 0.0

    def fake_frames(self):
        for ts, _objs in FakeReader.script:
            FakeInference.current_ts = ts
            yield ts, np.zeros((90, 160, 3), dtype=np.uint8)

    monkeypatch.setattr(FakeReader, "frames", fake_frames)
    monkeypatch.setattr(analyzer, "VideoReader", FakeReader)
    logger = HMLogger(tmp_path / "run.log")
    analyzer.analyze_video(
        video_path=tmp_path / "v.mp4",
        config=AnalysisConfig(calibration_frames=1, periodic_recalibration_interval=None),
        inference=FakeInference(),
        out_dir=tmp_path / "out",
        logger=logger,
        model_name="m", model_sha256="x", provider="cpu",
        emit_clips=False, emit_thumbs=False,
    )
    logger.close()
    text = (tmp_path / "run.log").read_text(encoding="utf-8")
    assert "opening video" in text
    assert "video ready" in text
    assert "video scan finished" in text
    assert "analysis finished" in text
    progress_lines = [line for line in text.splitlines() if "progress" in line]
    assert progress_lines
    assert any("stage=" in line and "frames=" in line for line in progress_lines)


def test_calibration_failure_emits_warning_and_grid_frame(tmp_path: Path, monkeypatch):
    import cv2

    FakeReader.instances = []
    FakeReader.script = [(0.0, []), (0.04, []), (0.08, [])]
    FakeInference.script = {0.0: [], 0.04: [], 0.08: []}
    FakeInference.current_ts = 0.0

    def fake_frames(self):
        for ts, _objs in FakeReader.script:
            FakeInference.current_ts = ts
            yield ts, np.zeros((90, 160, 3), dtype=np.uint8)

    monkeypatch.setattr(FakeReader, "frames", fake_frames)
    monkeypatch.setattr(analyzer, "VideoReader", FakeReader)
    logger = HMLogger(tmp_path / "run.log")
    result = analyzer.analyze_video(
        video_path=tmp_path / "v.mp4",
        config=AnalysisConfig(periodic_recalibration_interval=None),
        inference=FakeInference(),
        out_dir=tmp_path / "out",
        logger=logger,
        model_name="m",
        model_sha256="x",
        provider="cpu",
        emit_clips=False,
        emit_thumbs=False,
    )
    logger.close()

    warnings = [
        item
        for item in result["warnings"]
        if item["code"] == "CALIBRATION_LOW_CONFIDENCE"
    ]
    assert len(warnings) == 1
    warning = warnings[0]
    assert "--rim-box" in warning["hint"]
    assert "iron rim ring" in warning["hint"]
    assert "5 reference frames" in warning["hint"]
    assert "confirm" in warning["hint"]
    assert warning["frame"]
    frame_path = Path(warning["frame"])
    assert frame_path.is_file()
    assert frame_path.name == "calibration_frame-grid.jpg"
    assert cv2.imread(str(frame_path)) is not None
    assert Path(warning["rawFrame"]).is_file()
    log_text = (tmp_path / "run.log").read_text(encoding="utf-8")
    assert "rim calibration failed" in log_text
    assert "--rim-box" in log_text


def test_manual_rim_box_skips_calibration_warning(tmp_path: Path, monkeypatch):
    FakeReader.instances = []
    FakeReader.script = [(0.0, []), (0.04, [])]
    FakeInference.script = {0.0: [], 0.04: []}
    FakeInference.current_ts = 0.0

    def fake_frames(self):
        for ts, _objs in FakeReader.script:
            FakeInference.current_ts = ts
            yield ts, np.zeros((90, 160, 3), dtype=np.uint8)

    monkeypatch.setattr(FakeReader, "frames", fake_frames)
    monkeypatch.setattr(analyzer, "VideoReader", FakeReader)
    box = BoundingBox(0.42, 0.18, 0.16, 0.10)
    result = analyzer.analyze_video(
        video_path=tmp_path / "v.mp4",
        config=AnalysisConfig(
            initial_calibrated_box=box,
            periodic_recalibration_interval=None,
        ),
        inference=FakeInference(),
        out_dir=tmp_path / "out",
        logger=HMLogger(tmp_path / "run.log"),
        model_name="m",
        model_sha256="x",
        provider="cpu",
        emit_clips=False,
        emit_thumbs=False,
    )
    assert result["warnings"] == []
    assert result["config"]["rimBox"] == pytest.approx(
        {"x": 0.42, "y": 0.18, "width": 0.16, "height": 0.10}
    )


def test_analyzer_applies_locked_rim_roi_only_for_distant_rim(tmp_path: Path, monkeypatch):
    shapes = []

    class ShapeInference(FakeInference):
        def detect(self, frame, label_filter=None):
            shapes.append(frame.shape)
            return []

    def run_with_box(box):
        shapes.clear()
        FakeReader.instances = []
        FakeReader.script = [(0.0, []), (0.07, [])]

        def fake_frames(self):
            for ts, _objs in FakeReader.script:
                FakeInference.current_ts = ts
                yield ts, np.zeros((90, 160, 3), dtype=np.uint8)

        monkeypatch.setattr(FakeReader, "frames", fake_frames)
        monkeypatch.setattr(analyzer, "VideoReader", FakeReader)
        FakeInference.script = {}
        analyzer.analyze_video(
            video_path=tmp_path / "v.mp4",
            config=AnalysisConfig(
                initial_calibrated_box=box,
                periodic_recalibration_interval=None,
            ),
            inference=ShapeInference(),
            out_dir=tmp_path / "out",
            logger=HMLogger(tmp_path / "run.log"),
            model_name="m",
            model_sha256="x",
            provider="cpu",
            emit_clips=False,
            emit_thumbs=False,
        )
        return list(shapes)

    distant = run_with_box(BoundingBox(0.40, 0.20, 0.03, 0.02))
    assert distant
    assert all(shape[1] < 160 for shape in distant)
    near = run_with_box(BoundingBox(0.40, 0.20, 0.20, 0.10))
    assert near
    assert all(shape == (90, 160, 3) for shape in near)
