from pathlib import Path

import cv2
import numpy as np
import pytest

from highlightmoment_cli.errors import HMError
from highlightmoment_cli.video.reader import probe_video, VideoReader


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
