from pathlib import Path

import cv2
import numpy as np
import pytest

from highlightmoment_cli.errors import HMError


def make_video(path: Path, frames: int = 20, fps: float = 10.0) -> None:
    width, height = 160, 90
    writer = cv2.VideoWriter(
        str(path),
        cv2.VideoWriter_fourcc(*"mp4v"),
        fps,
        (width, height),
    )
    for i in range(frames):
        frame = np.full((height, width, 3), i * 10 % 255, dtype=np.uint8)
        frame[:, : width // 2, 1] = 200
        writer.write(frame)
    writer.release()


def test_draw_normalized_grid_keeps_shape_and_changes_pixels():
    from highlightmoment_cli.video.reference_frame import draw_normalized_grid

    frame = np.zeros((90, 160, 3), dtype=np.uint8)
    grid = draw_normalized_grid(frame)
    assert grid.shape == frame.shape
    assert grid.dtype == frame.dtype
    assert not np.array_equal(grid, frame)
    # 网格线穿过画面中心附近
    assert not np.array_equal(grid[45, 80], frame[45, 80])


def test_save_reference_images_writes_raw_and_grid(tmp_path: Path):
    from highlightmoment_cli.video.reference_frame import save_reference_images

    frame = np.full((90, 160, 3), 30, dtype=np.uint8)
    raw, grid = save_reference_images(frame, tmp_path / "out", "calibration_frame")
    assert raw.name == "calibration_frame.jpg"
    assert grid.name == "calibration_frame-grid.jpg"
    assert raw.is_file() and grid.is_file()
    raw_img = cv2.imread(str(raw))
    grid_img = cv2.imread(str(grid))
    assert raw_img is not None and raw_img.shape == (90, 160, 3)
    assert grid_img is not None and grid_img.shape == (90, 160, 3)
    assert not np.array_equal(raw_img, grid_img)


def test_export_reference_frame_reports_metadata(tmp_path: Path):
    from highlightmoment_cli.video.reference_frame import export_reference_frame

    video = tmp_path / "v.mp4"
    make_video(video)
    out = tmp_path / "frame_out"
    payload = export_reference_frame(video, out, time=0.5)
    assert Path(payload["video"]) == video
    assert payload["time"] == pytest.approx(0.5)
    assert payload["width"] == 1280
    assert payload["height"] == 720
    assert payload["gridStep"] == pytest.approx(0.1)
    assert Path(payload["frame"]).is_file()
    assert Path(payload["grid"]).is_file()
    assert cv2.imread(payload["grid"]) is not None


def test_export_reference_frame_rejects_out_of_range_time(tmp_path: Path):
    from highlightmoment_cli.video.reference_frame import export_reference_frame

    video = tmp_path / "v.mp4"
    make_video(video)
    with pytest.raises(HMError) as exc:
        export_reference_frame(video, tmp_path / "out", time=99.0)
    assert exc.value.code.value == "INVALID_TIME_RANGE"


def test_export_reference_frame_with_rim_box_writes_marked_image(tmp_path: Path):
    from highlightmoment_cli.domain import BoundingBox
    from highlightmoment_cli.video.reference_frame import export_reference_frame

    video = tmp_path / "v.mp4"
    make_video(video)
    payload = export_reference_frame(
        video,
        tmp_path / "out",
        time=0.5,
        rim_box=BoundingBox(0.40, 0.10, 0.20, 0.10),
    )
    assert payload["marked"]
    marked = Path(payload["marked"])
    assert marked.is_file()
    assert marked.name == "frame-marked.jpg"
    assert cv2.imread(str(marked)) is not None
