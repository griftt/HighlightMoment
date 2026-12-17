from pathlib import Path

import cv2
import numpy as np
import pytest

from highlightmoment_cli.errors import HMError
from highlightmoment_cli.video.reader import apply_orientation, probe_video, VideoReader


def make_video(path: Path, frames: int = 30, fps: float = 10.0, size=(160, 90)):
    writer = cv2.VideoWriter(
        str(path),
        cv2.VideoWriter_fourcc(*"mp4v"),
        fps,
        size,
    )
    for i in range(frames):
        # 非对称图案，保证 rotate180 后像素确实不同
        frame = np.full((size[1], size[0], 3), i * 5 % 255, dtype=np.uint8)
        frame[:, : size[0] // 2, 1] = 200
        writer.write(frame)
    writer.release()


def test_probe_video(tmp_path: Path):
    path = tmp_path / "v.mp4"
    make_video(path)
    meta = probe_video(path)
    assert meta.fps == pytest.approx(10.0, abs=0.1)
    assert meta.width == 160 and meta.height == 90
    assert meta.duration == pytest.approx(3.0, abs=0.3)


def test_probe_missing_video_raises(tmp_path: Path):
    with pytest.raises(HMError) as exc:
        probe_video(tmp_path / "missing.mp4")
    assert exc.value.code.value == "VIDEO_NOT_FOUND"


def test_invalid_time_range_raises(tmp_path: Path):
    path = tmp_path / "v.mp4"
    make_video(path)
    with pytest.raises(HMError) as exc:
        list(VideoReader(path, start_time=2.5, end_time=1.0).frames())
    assert exc.value.code.value == "INVALID_TIME_RANGE"


def test_reader_yields_timestamps_and_rotate180(tmp_path: Path):
    path = tmp_path / "v.mp4"
    make_video(path, frames=10, fps=10.0)
    frames = list(VideoReader(path).frames())
    assert len(frames) == 10
    assert frames[0][0] == pytest.approx(0.0)
    assert frames[1][0] == pytest.approx(0.1)
    # 对齐 Swift 解码尺寸：16:9 素材统一缩放为 1280x720
    assert frames[0][1].shape == (720, 1280, 3)

    rotated = list(VideoReader(path, rotate180=True).frames())
    assert rotated[0][1].shape == (720, 1280, 3)
    assert not np.array_equal(frames[0][1], rotated[0][1])


def test_reader_respects_start_and_end(tmp_path: Path):
    path = tmp_path / "v.mp4"
    make_video(path, frames=30, fps=10.0)
    frames = list(VideoReader(path, start_time=1.0, end_time=2.0).frames())
    assert 8 <= len(frames) <= 12
    assert frames[0][0] >= 0.9
    assert frames[-1][0] <= 2.1
    for index, (ts, _frame) in enumerate(frames):
        assert ts == pytest.approx(1.0 + index * 0.1, abs=0.05)


def test_reader_end_beyond_duration_raises(tmp_path: Path):
    path = tmp_path / "v.mp4"
    make_video(path, frames=10, fps=10.0)
    with pytest.raises(HMError) as exc:
        VideoReader(path, start_time=0.0, end_time=5.0)
    assert exc.value.code.value == "INVALID_TIME_RANGE"


def test_reader_very_short_and_unusual_fps(tmp_path: Path):
    short = tmp_path / "short.mp4"
    make_video(short, frames=1, fps=10.0)
    meta = probe_video(short)
    assert meta.duration == pytest.approx(0.1, abs=0.05)
    frames = list(VideoReader(short).frames())
    assert len(frames) == 1
    assert frames[0][0] == pytest.approx(0.0, abs=0.05)

    ntsc = tmp_path / "ntsc.mp4"
    make_video(ntsc, frames=30, fps=29.97)
    assert probe_video(ntsc).fps == pytest.approx(29.97, abs=0.2)


def test_apply_orientation_and_rotated_metadata(tmp_path: Path, monkeypatch):
    img = np.zeros((90, 160, 3), dtype=np.uint8)
    img[0, 0] = (1, 2, 3)
    assert apply_orientation(img, 0).shape == (90, 160, 3)
    assert apply_orientation(img, 90).shape == (160, 90, 3)
    assert apply_orientation(img, 180).shape == (90, 160, 3)
    assert apply_orientation(img, 270).shape == (160, 90, 3)
    assert not np.array_equal(apply_orientation(img, 180), img)

    path = tmp_path / "v.mp4"
    make_video(path, frames=5, fps=10.0)
    meta = probe_video(path)
    rotated_meta = type(meta)(
        path=meta.path,
        duration=meta.duration,
        fps=meta.fps,
        width=meta.height,
        height=meta.width,
        rotation=90,
        swaps_axes=True,
    )
    monkeypatch.setattr("highlightmoment_cli.video.reader.probe_video", lambda p: rotated_meta)
    frames = list(VideoReader(path).frames())
    assert frames
    assert frames[0][1].shape == (1280, 720, 3)


def test_reader_caps_frame_rate_when_max_fps_set(tmp_path: Path):
    path = tmp_path / "fast.mp4"
    make_video(path, frames=30, fps=60.0)
    full = list(VideoReader(path).frames())
    capped = list(VideoReader(path, max_fps=30.0).frames())
    assert len(full) == 30
    assert 13 <= len(capped) <= 17
    assert capped[0][0] == pytest.approx(0.0, abs=0.05)
    for index, (ts, _frame) in enumerate(capped):
        assert ts == pytest.approx(index / 30.0, abs=0.05)


def test_reader_rotate180_matches_orientation_helper(tmp_path: Path):
    path = tmp_path / "v.mp4"
    make_video(path, frames=5, fps=10.0)
    normal = list(VideoReader(path).frames())
    rotated = list(VideoReader(path, rotate180=True).frames())
    assert np.array_equal(
        rotated[0][1], apply_orientation(normal[0][1], 0, rotate180=True)
    )


def test_reader_logs_selected_decoder(tmp_path: Path):
    from highlightmoment_cli.logging_utils import HMLogger

    path = tmp_path / "v.mp4"
    make_video(path, frames=5, fps=10.0)
    logger = HMLogger(tmp_path / "reader.log")
    frames = list(VideoReader(path, logger=logger).frames())
    logger.close()
    assert frames
    text = (tmp_path / "reader.log").read_text(encoding="utf-8")
    assert "[reader] decoder selected" in text
    assert "backend=" in text
