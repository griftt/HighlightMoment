from __future__ import annotations

import math
from pathlib import Path
from typing import Optional

import cv2
import numpy as np

from ..domain import BoundingBox
from ..errors import ErrorCode, HMError
from .reader import VideoReader, probe_video

GRID_STEP = 0.1


def draw_normalized_grid(
    frame: np.ndarray,
    step: float = GRID_STEP,
) -> np.ndarray:
    if not math.isfinite(step) or step <= 0 or step > 1:
        raise ValueError(f"invalid grid step: {step}")
    height, width = frame.shape[:2]
    overlay = frame.copy()
    line_color = (0, 255, 255)
    steps = int(round(1.0 / step))
    for index in range(steps + 1):
        ratio = min(1.0, index * step)
        x = min(width - 1, max(0, int(round(ratio * (width - 1)))))
        y = min(height - 1, max(0, int(round(ratio * (height - 1)))))
        cv2.line(overlay, (x, 0), (x, height - 1), line_color, 1)
        cv2.line(overlay, (0, y), (width - 1, y), line_color, 1)
    grid = cv2.addWeighted(frame, 0.5, overlay, 0.5, 0)
    for index in range(1, steps):
        ratio = min(1.0, index * step)
        x = int(round(ratio * (width - 1)))
        y = int(round(ratio * (height - 1)))
        label = f"{ratio:.1f}"
        _draw_label(grid, label, x + 3, 16)
        _draw_label(grid, label, 3, max(14, y - 3))
    _draw_label(grid, "normalized x,y 0-1", 6, height - 8)
    return grid


def _draw_label(frame: np.ndarray, text: str, x: int, y: int) -> None:
    font = cv2.FONT_HERSHEY_SIMPLEX
    cv2.putText(frame, text, (x, y), font, 0.42, (0, 0, 0), 3, cv2.LINE_AA)
    cv2.putText(frame, text, (x, y), font, 0.42, (0, 255, 255), 1, cv2.LINE_AA)


def save_reference_images(
    frame: np.ndarray,
    out_dir: Path,
    prefix: str = "frame",
) -> tuple[Path, Path]:
    out_dir = Path(out_dir)
    try:
        out_dir.mkdir(parents=True, exist_ok=True)
    except OSError as exc:
        raise HMError(
            ErrorCode.OUTPUT_DIR_NOT_WRITABLE,
            f"cannot create output directory {out_dir}: {exc}",
            cause=exc,
        ) from exc
    raw_path = out_dir / f"{prefix}.jpg"
    grid_path = out_dir / f"{prefix}-grid.jpg"
    grid = draw_normalized_grid(frame)
    _write_jpeg(raw_path, frame)
    _write_jpeg(grid_path, grid)
    return raw_path, grid_path


def _write_jpeg(path: Path, image: np.ndarray) -> None:
    try:
        written = cv2.imwrite(
            str(path),
            image,
            [int(cv2.IMWRITE_JPEG_QUALITY), 92],
        )
    except cv2.error as exc:
        raise HMError(
            ErrorCode.OUTPUT_WRITE_FAILED,
            f"cannot write reference frame {path}: {exc}",
            cause=exc,
        ) from exc
    if not written:
        raise HMError(
            ErrorCode.OUTPUT_WRITE_FAILED,
            f"cannot write reference frame {path}",
        )


def draw_rim_box(frame: np.ndarray, box: BoundingBox) -> np.ndarray:
    marked = frame.copy()
    height, width = frame.shape[:2]
    x1 = min(width - 1, max(0, int(round(box.x * (width - 1)))))
    y1 = min(height - 1, max(0, int(round(box.y * (height - 1)))))
    x2 = min(width - 1, max(0, int(round(box.max_x * (width - 1)))))
    y2 = min(height - 1, max(0, int(round(box.max_y * (height - 1)))))
    cv2.rectangle(marked, (x1, y1), (x2, y2), (0, 255, 0), 2)
    _draw_label(marked, "rim", x1, max(14, y1 - 5))
    return marked


def save_marked_reference_image(
    frame: np.ndarray,
    out_dir: Path,
    prefix: str,
    rim_box: BoundingBox,
) -> Path:
    out_dir = Path(out_dir)
    try:
        out_dir.mkdir(parents=True, exist_ok=True)
    except OSError as exc:
        raise HMError(
            ErrorCode.OUTPUT_DIR_NOT_WRITABLE,
            f"cannot create output directory {out_dir}: {exc}",
            cause=exc,
        ) from exc
    marked = draw_rim_box(draw_normalized_grid(frame), rim_box)
    marked_path = out_dir / f"{prefix}-marked.jpg"
    _write_jpeg(marked_path, marked)
    return marked_path


def extract_reference_frame(
    video_path: Path,
    time: Optional[float] = None,
    rotate180: bool = False,
    logger=None,
) -> tuple[float, np.ndarray]:
    video_path = Path(video_path)
    meta = probe_video(video_path)
    duration = float(meta.duration)
    if time is None:
        timestamp = min(1.0, max(0.0, duration / 2.0))
    else:
        timestamp = float(time)
        if (
            not math.isfinite(timestamp)
            or timestamp < 0
            or timestamp >= duration
        ):
            raise HMError(
                ErrorCode.INVALID_TIME_RANGE,
                f"time {timestamp} outside video duration {duration:.3f}s",
                hint="使用 0 到视频时长之间的秒数",
            )
    end_time = min(duration, timestamp + 1.0)
    if end_time <= timestamp:
        raise HMError(
            ErrorCode.INVALID_TIME_RANGE,
            f"invalid frame extraction range: start={timestamp}, duration={duration:.3f}s",
            hint="使用 0 到视频时长之间的秒数",
        )
    reader = VideoReader(
        video_path,
        start_time=timestamp,
        end_time=end_time,
        rotate180=rotate180,
        max_fps=30.0,
        logger=logger,
    )
    for _frame_ts, frame in reader.frames():
        return timestamp, frame
    raise HMError(
        ErrorCode.VIDEO_UNREADABLE,
        f"cannot decode frame at {timestamp:.3f}s: {video_path}",
        hint="尝试换一个 --time，或确认视频可正常播放",
    )


def export_reference_frame(
    video_path: Path,
    out_dir: Path,
    time: Optional[float] = None,
    rotate180: bool = False,
    logger=None,
    rim_box: Optional[BoundingBox] = None,
) -> dict:
    timestamp, frame = extract_reference_frame(
        video_path,
        time=time,
        rotate180=rotate180,
        logger=logger,
    )
    raw_path, grid_path = save_reference_images(frame, out_dir, "frame")
    result = {
        "video": str(video_path),
        "time": round(timestamp, 3),
        "width": int(frame.shape[1]),
        "height": int(frame.shape[0]),
        "gridStep": GRID_STEP,
        "frame": str(raw_path),
        "grid": str(grid_path),
    }
    if rim_box is not None:
        marked_path = save_marked_reference_image(
            frame, out_dir, "frame", rim_box
        )
        result["marked"] = str(marked_path)
    return result
