from pathlib import Path

import pytest

from highlightmoment_cli.decision import clips
from highlightmoment_cli.decision.scanner import Candidate
from highlightmoment_cli.domain import BoundingBox
from highlightmoment_cli.errors import ErrorCode, HMError


def test_cut_clip_builds_expected_ffmpeg_command_and_reuses(tmp_path: Path, monkeypatch):
    captured = {}

    class FakeProc:
        returncode = 0
        stderr = ""

    def fake_run(args, **kwargs):
        captured["args"] = args
        # ffmpeg writes to the last argument (temporary file)
        Path(args[-1]).write_bytes(b"mp4")
        return FakeProc()

    monkeypatch.setattr(clips, "ffmpeg_path", lambda: "ffmpeg")
    monkeypatch.setattr(clips.subprocess, "run", fake_run)
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")
    output = tmp_path / "out" / "clip.mp4"

    result = clips.cut_clip(
        video,
        timestamp=10.0,
        output=output,
        duration=60.0,
        pre=3.0,
        post=3.0,
        rotate180=True,
    )
    assert result == output
    assert output.read_bytes() == b"mp4"
    args = captured["args"]
    assert args[0] == "ffmpeg"
    # input options must come before -i for accurate clip boundaries
    assert args.index("-ss") < args.index("-i")
    assert args.index("-t") < args.index("-i")
    assert args[args.index("-ss") + 1] == "7.000"
    assert args[args.index("-t") + 1] == "6.000"
    assert args[args.index("-map") + 1] == "0:v:0"
    assert "0:a:0?" in args
    assert "-sn" in args and "-dn" in args
    assert "hflip,vflip,scale=-2:1080" in args
    assert args[args.index("-crf") + 1] == "26"
    assert args[args.index("-ac") + 1] == "1"
    assert args[args.index("-b:a") + 1] == "64k"

    # second call reuses the existing non-empty clip without running ffmpeg
    captured.clear()
    clips.cut_clip(video, 10.0, output, duration=60.0, pre=3.0, post=3.0, rotate180=True)
    assert captured == {}


def test_cut_clip_clamps_start_and_end(tmp_path: Path, monkeypatch):
    captured = {}

    class FakeProc:
        returncode = 0
        stderr = ""

    def fake_run(args, **kwargs):
        captured["args"] = args
        Path(args[-1]).write_bytes(b"mp4")
        return FakeProc()

    monkeypatch.setattr(clips, "ffmpeg_path", lambda: "ffmpeg")
    monkeypatch.setattr(clips.subprocess, "run", fake_run)
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")
    output = tmp_path / "clip.mp4"
    clips.cut_clip(video, 1.0, output, duration=5.0, pre=3.0, post=3.0)
    args = captured["args"]
    assert args[args.index("-ss") + 1] == "0.000"
    assert args[args.index("-t") + 1] == "4.000"


def test_cut_clip_raises_on_ffmpeg_failure_and_cleans_tmp(tmp_path: Path, monkeypatch):
    class FakeProc:
        returncode = 1
        stderr = "boom"

    monkeypatch.setattr(clips, "ffmpeg_path", lambda: "ffmpeg")
    monkeypatch.setattr(clips.subprocess, "run", lambda args, **kwargs: FakeProc())
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")
    output = tmp_path / "clip.mp4"
    with pytest.raises(HMError) as excinfo:
        clips.cut_clip(video, 1.0, output, duration=5.0)
    assert excinfo.value.code is ErrorCode.FFMPEG_FAILED
    assert not output.exists()
    assert list(tmp_path.glob("*.part*")) == []


def test_cut_candidate_clips_collects_success_and_errors(tmp_path: Path, monkeypatch):
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")
    calls = []

    def fake_cut(video_arg, timestamp, output, **kwargs):
        calls.append(timestamp)
        if timestamp == 20.0:
            raise HMError(ErrorCode.FFMPEG_FAILED, "bad seek")
        Path(output).parent.mkdir(parents=True, exist_ok=True)
        Path(output).write_bytes(b"clip")
        return output

    def fake_review(source, output, **kwargs):
        Path(output).parent.mkdir(parents=True, exist_ok=True)
        Path(output).write_bytes(b"review")
        return output

    monkeypatch.setattr(clips, "cut_clip", fake_cut)
    monkeypatch.setattr(clips, "cut_decision_clip", fake_review)
    candidates = [
        Candidate(timestamp=10.0, confidence=0.8, distance=0.1, index=1),
        Candidate(timestamp=20.0, confidence=0.7, distance=0.2, index=2),
    ]
    results = clips.cut_candidate_clips(
        video,
        candidates,
        tmp_path / "clips",
        duration=30.0,
        pre=3.0,
        post=3.0,
        workers=2,
    )
    assert results[1].path is not None
    assert results[1].start == pytest.approx(7.0)
    assert results[1].end == pytest.approx(13.0)
    assert results[2].path is None
    assert results[2].error == "bad seek"
    assert results[2].error_code == "FFMPEG_FAILED"
    assert sorted(calls) == [10.0, 20.0]
    assert "p3_q3" in results[1].path.name



def test_cut_clip_supports_custom_height(tmp_path: Path, monkeypatch):
    captured = {}

    class FakeProc:
        returncode = 0
        stderr = ""

    def fake_run(args, **kwargs):
        captured["args"] = args
        Path(args[-1]).write_bytes(b"mp4")
        return FakeProc()

    monkeypatch.setattr(clips, "ffmpeg_path", lambda: "ffmpeg")
    monkeypatch.setattr(clips.subprocess, "run", fake_run)
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")
    output = tmp_path / "clip.mp4"
    clips.cut_clip(video, 10.0, output, duration=60.0, height=720)
    args = captured["args"]
    assert "scale=-2:720" in args[args.index("-vf") + 1]


def test_cut_decision_clip_builds_slow_noaudio_command(tmp_path: Path, monkeypatch):
    captured = {}

    class FakeProc:
        returncode = 0
        stderr = ""

    def fake_run(args, **kwargs):
        captured["args"] = args
        Path(args[-1]).write_bytes(b"review")
        return FakeProc()

    monkeypatch.setattr(clips, "ffmpeg_path", lambda: "ffmpeg")
    monkeypatch.setattr(clips.subprocess, "run", fake_run)
    source = tmp_path / "clip.mp4"
    source.write_bytes(b"source")
    output = tmp_path / "clip_review.mp4"

    result = clips.cut_decision_clip(source, output)
    assert result == output
    assert output.read_bytes() == b"review"
    args = captured["args"]
    assert args.index("-ss") < args.index("-i")
    assert args.index("-t") < args.index("-i")
    assert args[args.index("-ss") + 1] == "1.000"
    assert args[args.index("-t") + 1] == "4.000"
    assert args[args.index("-vf") + 1] == "setpts=1.5*PTS"
    assert "-an" in args
    assert "0:a:0?" not in args


def test_cut_candidate_clips_creates_review_clip(tmp_path: Path, monkeypatch):
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")
    review_calls = []

    def fake_cut(video_arg, timestamp, output, **kwargs):
        Path(output).parent.mkdir(parents=True, exist_ok=True)
        Path(output).write_bytes(b"clip")
        return output

    def fake_review(source, output, **kwargs):
        review_calls.append((Path(source), Path(output)))
        Path(output).parent.mkdir(parents=True, exist_ok=True)
        Path(output).write_bytes(b"review")
        return Path(output)

    monkeypatch.setattr(clips, "cut_clip", fake_cut)
    monkeypatch.setattr(clips, "cut_decision_clip", fake_review)
    results = clips.cut_candidate_clips(
        video,
        [Candidate(timestamp=10.0, confidence=0.8, distance=0.1, index=1)],
        tmp_path / "clips",
        duration=30.0,
        pre=3.0,
        post=3.0,
        workers=1,
    )
    assert results[1].path is not None
    assert results[1].decision_path is not None
    assert results[1].decision_path.name.endswith("_review.mp4")
    assert results[1].decision_path.exists()
    assert review_calls == [(results[1].path, results[1].decision_path)]


def test_review_clip_window_handles_center_and_edges():
    assert clips.review_clip_window(10.0, 60.0) == pytest.approx((8.0, 4.0))
    assert clips.review_clip_window(0.5, 60.0) == pytest.approx((1.0, 2.5))
    assert clips.review_clip_window(59.5, 60.0) == pytest.approx((57.5, 2.5))


def test_cut_review_clip_from_source_args(tmp_path: Path, monkeypatch):
    captured = {}

    def fake_run(args, **kwargs):
        captured["args"] = args
        output = Path(args[-1])
        output.write_bytes(b"review")
        return type("Proc", (), {"returncode": 0, "stderr": ""})()

    monkeypatch.setattr(clips.subprocess, "run", fake_run)
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")
    output = tmp_path / "review.mp4"

    result = clips.cut_review_clip_from_source(
        video, 10.0, output, duration=60.0, rotate180=True
    )
    assert result == output
    assert output.read_bytes() == b"review"
    args = captured["args"]
    assert args[args.index("-ss") + 1] == "8.000"
    assert args[args.index("-t") + 1] == "4.000"
    assert args[args.index("-vf") + 1] == "hflip,vflip,scale=-2:1080,setpts=1.5*PTS"
    assert "-an" in args
    assert "-i" in args and args.index("-ss") < args.index("-i")


def test_cut_review_clips_reports_progress(tmp_path: Path, monkeypatch):
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")

    def fake_review(video_arg, timestamp, output, **kwargs):
        Path(output).parent.mkdir(parents=True, exist_ok=True)
        Path(output).write_bytes(b"review")
        return output

    monkeypatch.setattr(clips, "cut_review_clip_from_source", fake_review)
    seen = []
    results = clips.cut_review_clips(
        video,
        [
            Candidate(timestamp=10.0, confidence=0.8, distance=0.1, index=1),
            Candidate(timestamp=20.0, confidence=0.7, distance=0.2, index=2),
        ],
        tmp_path / "clips",
        duration=30.0,
        workers=2,
        progress_cb=lambda done, total: seen.append((done, total)),
    )
    assert sorted(seen) == [(1, 2), (2, 2)]
    assert results[1].path is None
    assert results[1].decision_path is not None
    assert results[1].decision_path.name.endswith("_review.mp4")
    assert results[1].decision_path.exists()


def test_should_use_rim_roi_only_for_distant_small_rim():
    far_rim = BoundingBox(0.45, 0.35, 0.028, 0.013)
    near_rim = BoundingBox(0.48, 0.05, 0.088, 0.070)
    assert clips.should_use_rim_roi(far_rim, 1920, 1080) is True
    assert clips.should_use_rim_roi(near_rim, 1920, 1080) is False
    assert clips.should_use_rim_roi(None, 1920, 1080) is False
    assert clips.should_use_rim_roi(far_rim, 0, 1080) is False


def test_compute_rim_roi_crop_clamps_and_handles_resolutions():
    far_rim = BoundingBox(0.4497, 0.3506, 0.0276, 0.0125)
    x0, y0, w, h = clips.compute_rim_roi_crop(far_rim, 1920, 1080)
    assert w == h == 486
    assert 0 <= x0 <= 1920 - w
    assert 0 <= y0 <= 1080 - h

    # Low-resolution video must never produce crop > short side
    x0_lo, y0_lo, w_lo, h_lo = clips.compute_rim_roi_crop(far_rim, 640, 360)
    assert w_lo == h_lo <= 360
    assert w_lo % 2 == 0
    assert 0 <= x0_lo <= 640 - w_lo
    assert 0 <= y0_lo <= 360 - h_lo


def test_cut_review_clip_from_source_uses_roi_2x_for_distant_rim(
    tmp_path: Path, monkeypatch
):
    captured = {}

    def fake_run(args, **kwargs):
        captured["args"] = args
        Path(args[-1]).write_bytes(b"review-roi")
        return type("Proc", (), {"returncode": 0, "stderr": ""})()

    monkeypatch.setattr(clips.subprocess, "run", fake_run)
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")
    output = tmp_path / "review_roi.mp4"
    far_rim = BoundingBox(0.4497, 0.3506, 0.0276, 0.0125)

    clips.cut_review_clip_from_source(
        video,
        10.0,
        output,
        duration=60.0,
        rim_box=far_rim,
        frame_width=1920,
        frame_height=1080,
    )
    args = captured["args"]
    assert args[args.index("-ss") + 1] == "8.500"
    assert args[args.index("-t") + 1] == "3.500"
    vf = args[args.index("-vf") + 1]
    assert vf.startswith("crop=486:486:")
    assert "scale=720:720:flags=lanczos" in vf
    assert vf.endswith("setpts=2*PTS")
    assert args[args.index("-crf") + 1] == "24"
    assert "-an" in args


def test_cut_review_clips_tags_roi_filename_for_distant_rim(
    tmp_path: Path, monkeypatch
):
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")

    def fake_review(video_arg, timestamp, output, **kwargs):
        Path(output).parent.mkdir(parents=True, exist_ok=True)
        Path(output).write_bytes(b"review")
        return output

    monkeypatch.setattr(clips, "cut_review_clip_from_source", fake_review)
    far_rim = BoundingBox(0.45, 0.35, 0.028, 0.013)
    results = clips.cut_review_clips(
        video,
        [Candidate(timestamp=10.0, confidence=0.8, distance=0.1, index=1)],
        tmp_path / "clips",
        duration=30.0,
        rim_box=far_rim,
        frame_width=1920,
        frame_height=1080,
        workers=1,
    )
    assert results[1].decision_path is not None
    assert results[1].decision_path.name.endswith("_review_roi.mp4")


def test_cut_review_clip_uses_wide_roi_for_dynamic_camera(
    tmp_path: Path, monkeypatch
):
    captured = {}

    def fake_run(args, **kwargs):
        captured["args"] = args
        Path(args[-1]).write_bytes(b"review-wide-roi")
        return type("Proc", (), {"returncode": 0, "stderr": ""})()

    monkeypatch.setattr(clips.subprocess, "run", fake_run)
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")
    output = tmp_path / "review_wide_roi.mp4"
    far_rim = BoundingBox(0.4497, 0.3506, 0.0276, 0.0125)

    clips.cut_review_clip_from_source(
        video,
        10.0,
        output,
        duration=60.0,
        rim_box=far_rim,
        frame_width=1920,
        frame_height=1080,
        is_dynamic_camera=True,
    )
    vf = captured["args"][captured["args"].index("-vf") + 1]
    # min_side = round(0.55 * 1080) = 594; desired = round(12.0 * 0.0276 * 1920) = 636
    assert vf.startswith("crop=636:636:")


def test_cut_review_clips_uses_per_candidate_rim_box(tmp_path: Path, monkeypatch):
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")
    seen = []

    def fake_review(video_arg, timestamp, output, **kwargs):
        seen.append((timestamp, kwargs.get("rim_box"), kwargs.get("is_dynamic_camera")))
        Path(output).parent.mkdir(parents=True, exist_ok=True)
        Path(output).write_bytes(b"review")
        return output

    monkeypatch.setattr(clips, "cut_review_clip_from_source", fake_review)
    far_rim = BoundingBox(0.45, 0.35, 0.028, 0.013)
    near_rim = BoundingBox(0.40, 0.20, 0.12, 0.05)
    cands = [
        Candidate(timestamp=5.0, confidence=0.8, distance=0.1, index=1, rim_box=far_rim),
        Candidate(timestamp=15.0, confidence=0.8, distance=0.1, index=2, rim_box=near_rim),
    ]
    results = clips.cut_review_clips(
        video,
        cands,
        tmp_path / "clips",
        duration=30.0,
        rim_box=near_rim,
        frame_width=1920,
        frame_height=1080,
        is_dynamic_camera=True,
        workers=1,
    )
    assert results[1].decision_path.name.endswith("_review_wide_roi.mp4")
    assert results[2].decision_path.name.endswith("_review.mp4")
    assert all(item[2] is True for item in seen)


def test_review_output_fps_matches_sdk_bounds():
    assert clips.review_output_fps(60.0, 1.5) == 30
    assert clips.review_output_fps(60.0, 2.0) == 30
    assert clips.review_output_fps(30.0, 1.5) == 20
    assert clips.review_output_fps(30.0, 2.0) == 15
    assert clips.review_output_fps(120.0, 1.5) == 30
    assert clips.review_output_fps(24.0, 2.0) == 15
    assert clips.review_output_fps(None, 1.5) == 30


def test_cut_review_clip_caps_fps_and_bitrate_for_full_and_roi(
    tmp_path: Path, monkeypatch
):
    captured = []

    def fake_run(args, **kwargs):
        captured.append(args)
        Path(args[-1]).write_bytes(b"review")
        return type("Proc", (), {"returncode": 0, "stderr": ""})()

    monkeypatch.setattr(clips.subprocess, "run", fake_run)
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")

    # Near rim -> full 1.5x with 900k/1800k cap and 30fps cap on 60fps source
    clips.cut_review_clip_from_source(
        video,
        10.0,
        tmp_path / "full.mp4",
        duration=60.0,
        source_fps=60.0,
    )
    full_args = captured[0]
    assert full_args[full_args.index("-r") + 1] == "30"
    assert full_args[full_args.index("-maxrate") + 1] == "900k"
    assert full_args[full_args.index("-bufsize") + 1] == "1800k"

    # Distant rim -> ROI 2.0x with 450k/900k cap and 15fps on 30fps source
    far_rim = BoundingBox(0.45, 0.35, 0.028, 0.013)
    clips.cut_review_clip_from_source(
        video,
        10.0,
        tmp_path / "roi.mp4",
        duration=60.0,
        rim_box=far_rim,
        frame_width=1920,
        frame_height=1080,
        source_fps=30.0,
    )
    roi_args = captured[1]
    assert roi_args[roi_args.index("-r") + 1] == "15"
    assert roi_args[roi_args.index("-maxrate") + 1] == "450k"
    assert roi_args[roi_args.index("-bufsize") + 1] == "900k"
