from pathlib import Path

import pytest

from highlightmoment_cli.decision import clips
from highlightmoment_cli.decision.scanner import Candidate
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
