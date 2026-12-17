import subprocess
from pathlib import Path

import cv2
import imageio_ffmpeg
import numpy as np
import pytest

from highlightmoment_cli.video.reader import VideoReader, apply_orientation, probe_video

pytest.importorskip("AVFoundation")


def make_h264_video(path: Path, frames: int = 20, fps: float = 10.0, size=(160, 90)) -> None:
    exe = imageio_ffmpeg.get_ffmpeg_exe()
    w, h = size
    cmd = [
        exe, "-y", "-hide_banner", "-loglevel", "error",
        "-f", "rawvideo", "-pix_fmt", "bgr24", "-s", f"{w}x{h}", "-r", str(fps),
        "-i", "pipe:0", "-c:v", "libx264", "-pix_fmt", "yuv420p",
        "-movflags", "+faststart", str(path),
    ]
    proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stderr=subprocess.PIPE)
    assert proc.stdin is not None
    for i in range(frames):
        frame = np.full((h, w, 3), (i * 9) % 255, dtype=np.uint8)
        frame[:, : w // 2, 1] = 200
        proc.stdin.write(frame.tobytes())
    proc.stdin.close()
    stderr = proc.stderr.read() if proc.stderr else b""
    assert proc.wait() == 0, stderr.decode("utf-8", "replace")


def test_avfoundation_reader_yields_timestamps_and_shape(tmp_path: Path):
    from highlightmoment_cli.video.avfoundation_reader import iter_avfoundation_frames

    path = tmp_path / "h264.mp4"
    make_h264_video(path, frames=20, fps=10.0)
    meta = probe_video(path)
    frames = list(
        iter_avfoundation_frames(
            path,
            start_time=0.0,
            end_time=meta.duration,
            duration=meta.duration,
            fps=meta.fps,
            rotation=meta.rotation,
            rotate180=False,
            decode_w=1280,
            decode_h=720,
            max_fps=None,
        )
    )
    assert len(frames) == 20
    assert frames[0][0] == pytest.approx(0.0, abs=0.05)
    assert frames[1][0] == pytest.approx(0.1, abs=0.05)
    assert frames[0][1].shape == (720, 1280, 3)


def test_avfoundation_reader_start_end_and_max_fps(tmp_path: Path):
    from highlightmoment_cli.video.avfoundation_reader import iter_avfoundation_frames

    path = tmp_path / "fast.mp4"
    make_h264_video(path, frames=30, fps=60.0)
    meta = probe_video(path)

    def read(**kwargs):
        return list(
            iter_avfoundation_frames(
                path,
                duration=meta.duration,
                fps=meta.fps,
                rotation=meta.rotation,
                rotate180=False,
                decode_w=1280,
                decode_h=720,
                **kwargs,
            )
        )

    full = read(start_time=0.0, end_time=meta.duration, max_fps=None)
    assert len(full) == 30
    capped = read(start_time=0.0, end_time=meta.duration, max_fps=30.0)
    assert 13 <= len(capped) <= 17
    window = read(start_time=0.1, end_time=0.3, max_fps=None)
    assert 10 <= len(window) <= 13
    assert window[0][0] >= 0.09
    assert window[-1][0] <= 0.31


def test_video_reader_prefers_avfoundation_and_falls_back(tmp_path: Path, monkeypatch):
    from highlightmoment_cli.video import avfoundation_reader

    path = tmp_path / "h264.mp4"
    make_h264_video(path, frames=10, fps=10.0)

    calls = []
    original = avfoundation_reader.iter_avfoundation_frames

    def spy(*args, **kwargs):
        calls.append(1)
        yield from original(*args, **kwargs)

    monkeypatch.setattr(avfoundation_reader, "iter_avfoundation_frames", spy)
    frames = list(VideoReader(path).frames())
    assert len(frames) == 10
    assert calls

    def broken(*args, **kwargs):
        raise avfoundation_reader.AVFoundationUnavailable("no pyobjc")

    monkeypatch.setattr(avfoundation_reader, "iter_avfoundation_frames", broken)
    fallback = list(VideoReader(path).frames())
    assert len(fallback) == 10
    assert fallback[0][1].shape == (720, 1280, 3)


def test_avfoundation_reader_rotate180_matches_orientation_helper(tmp_path: Path):
    path = tmp_path / "h264.mp4"
    make_h264_video(path, frames=5, fps=10.0)
    normal = list(VideoReader(path).frames())
    rotated = list(VideoReader(path, rotate180=True).frames())
    assert np.array_equal(
        rotated[0][1], apply_orientation(normal[0][1], 0, rotate180=True)
    )
