from pathlib import Path

import cv2
import numpy as np

from highlightmoment_cli.video.reader import VideoReader


def make_video(path: Path, frames: int = 5, fps: float = 10.0, size=(160, 90)) -> None:
    writer = cv2.VideoWriter(str(path), cv2.VideoWriter_fourcc(*"mp4v"), fps, size)
    for i in range(frames):
        writer.write(np.full((size[1], size[0], 3), i * 10 % 255, dtype=np.uint8))
    writer.release()


def test_ffmpeg_backend_falls_back_to_opencv_when_launch_fails(tmp_path: Path, monkeypatch):
    from highlightmoment_cli.video import avfoundation_reader, ffmpeg_pipe

    def unavailable(*args, **kwargs):
        raise avfoundation_reader.AVFoundationUnavailable("skip avfoundation")

    monkeypatch.setattr(
        avfoundation_reader, "iter_avfoundation_frames", unavailable
    )
    path = tmp_path / "v.mp4"
    make_video(path, frames=30, fps=60.0)

    def boom(*args, **kwargs):
        raise OSError("ffmpeg missing")

    monkeypatch.setattr(ffmpeg_pipe.subprocess, "Popen", boom)
    full = list(VideoReader(path).frames())
    assert len(full) == 30
    assert full[0][1].shape == (720, 1280, 3)
    capped = list(VideoReader(path, max_fps=30.0).frames())
    assert 13 <= len(capped) <= 17
