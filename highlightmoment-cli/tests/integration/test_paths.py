import json
from pathlib import Path

import cv2
import numpy as np

from highlightmoment_cli import cli
from highlightmoment_cli.video.clipper import clip_video
from highlightmoment_cli.video.reader import probe_video, VideoReader
from highlightmoment_cli.video.thumbs import save_thumbnail


def make_video(path: Path, frames: int = 30, fps: float = 10.0, size=(160, 90)) -> None:
    writer = cv2.VideoWriter(str(path), cv2.VideoWriter_fourcc(*"mp4v"), fps, size)
    for i in range(frames):
        writer.write(np.full((size[1], size[0], 3), (i * 4) % 255, dtype=np.uint8))
    writer.release()


class EmptyInference:
    provider = "cpu"

    def detect(self, frame, label_filter=None):
        return []


def test_chinese_and_space_paths_real_io(tmp_path: Path, monkeypatch):
    base = tmp_path / "测试 路径"
    base.mkdir()
    src = base / "视频 1.mp4"
    make_video(src)
    assert probe_video(src).duration > 0
    assert list(VideoReader(src).frames())

    out_dir = base / "输出 目录"
    out_dir.mkdir()
    clip = out_dir / "切片 1.mp4"
    clip_video(src, 0.0, 1.0, clip)
    assert clip.exists() and clip.stat().st_size > 0
    thumb = out_dir / "缩略 1.jpg"
    save_thumbnail(src, 0.5, thumb)
    assert thumb.exists() and thumb.stat().st_size > 0

    monkeypatch.setattr(
        cli,
        "ensure_model",
        lambda *a, **k: (tmp_path / "m.onnx", type("E", (), {"name": "test", "sha256": "x"})()),
    )
    monkeypatch.setattr(cli, "YoloOnnxInference", lambda *a, **k: EmptyInference())
    analyze_out = base / "分析 输出"
    code = cli.main(
        ["analyze", str(src), "--out", str(analyze_out), "--no-clip", "--json"]
    )
    assert code == 0
    data = json.loads((analyze_out / "result.json").read_text(encoding="utf-8"))
    assert data["video"]["path"] == str(src.resolve())
    assert Path(data["summary"]["log"]).is_absolute()
