from pathlib import Path

import cv2
import numpy as np
import pytest

from highlightmoment_cli.video.clipper import clip_filename, clip_video, export_clips, ffmpeg_path
from highlightmoment_cli.video.reader import probe_video
from highlightmoment_cli.video.thumbs import save_thumbnail


def make_video(path: Path, frames: int = 60, fps: float = 10.0, size=(160, 90)):
    writer = cv2.VideoWriter(str(path), cv2.VideoWriter_fourcc(*"mp4v"), fps, size)
    for i in range(frames):
        writer.write(np.full((size[1], size[0], 3), (i * 4) % 255, dtype=np.uint8))
    writer.release()


def test_ffmpeg_available():
    assert Path(ffmpeg_path()).exists()


def test_clip_video_creates_playable_file(tmp_path: Path):
    src = tmp_path / "src.mp4"
    make_video(src)
    out = tmp_path / "clip.mp4"
    clip_video(src, start=1.0, duration=2.0, output=out)
    assert out.exists() and out.stat().st_size > 0
    meta = probe_video(out)
    assert meta.duration == pytest.approx(2.0, abs=0.4)


def test_export_clips_names_and_indices(tmp_path: Path):
    src = tmp_path / "src.mp4"
    make_video(src)
    out_dir = tmp_path / "out"
    clips = export_clips(
        src, timestamps=[2.0, 4.0], out_dir=out_dir,
        lead=1.0, trail=1.0, video_duration=6.0, starting_index=1,
    )
    assert [c["index"] for c in clips] == [1, 2]
    assert [Path(c["path"]).name for c in clips] == ["clip_1_2s.mp4", "clip_2_4s.mp4"]
    for c in clips:
        assert Path(c["path"]).exists()
    assert clip_filename(3, 12.9) == "clip_3_12s.mp4"
    assert clip_filename(3, 12.9, include_timestamp_in_filename=False) == "clip_3.mp4"


def test_save_thumbnail(tmp_path: Path):
    src = tmp_path / "src.mp4"
    make_video(src)
    thumb = tmp_path / "t.jpg"
    save_thumbnail(src, 1.0, thumb)
    assert thumb.exists() and thumb.stat().st_size > 0


def test_clip_video_cleans_partial_output_on_failure(tmp_path: Path, monkeypatch):
    from highlightmoment_cli import video
    from highlightmoment_cli.errors import ErrorCode, HMError

    clipper = video.clipper
    src = tmp_path / "src.mp4"
    src.write_bytes(b"x")
    out = tmp_path / "clip.mp4"

    def fail(args, timeout=120.0):
        Path(args[-1]).write_bytes(b"partial")
        raise HMError(ErrorCode.FFMPEG_FAILED, "boom")

    monkeypatch.setattr(clipper, "_run_ffmpeg", fail)
    with pytest.raises(HMError):
        clip_video(src, 0.0, 1.0, out)
    assert not out.exists()
    assert not list(tmp_path.glob("*.part*"))
