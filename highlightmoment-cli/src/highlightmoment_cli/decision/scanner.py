from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Optional

import numpy as np

from ..domain import BoundingBox
from ..models.yolo_onnx import YoloOnnxInference
from ..video.reader import VideoReader

DEFAULT_SAMPLE_FPS = 8.0
DEFAULT_TRIGGER_MARGIN_X = 2.5
DEFAULT_TRIGGER_MARGIN_Y = 3.0
DEFAULT_CROP_MARGIN_X = 4.0
DEFAULT_CROP_MARGIN_Y = 5.0
DEFAULT_CLUSTER_GAP = 2.5
DEFAULT_MAX_CLUSTER_SPAN = 3.5
BALL_CONFIDENCE_THRESHOLD = 0.15


@dataclass(frozen=True)
class Candidate:
    timestamp: float
    confidence: float
    distance: float
    source: str = "rim_trigger"
    index: int = 0


def expand_box(rim: BoundingBox, margin_x: float, margin_y: float) -> BoundingBox:
    return BoundingBox(
        rim.x - margin_x * rim.width,
        rim.y - margin_y * rim.height,
        rim.width + 2.0 * margin_x * rim.width,
        rim.height + 2.0 * margin_y * rim.height,
    )


def clamp_box(box: BoundingBox) -> BoundingBox:
    x1 = max(0.0, box.x)
    y1 = max(0.0, box.y)
    x2 = min(1.0, box.x + box.width)
    y2 = min(1.0, box.y + box.height)
    return BoundingBox(x1, y1, max(1e-6, x2 - x1), max(1e-6, y2 - y1))


def crop_frame(
    frame: np.ndarray, box: BoundingBox
) -> tuple[np.ndarray, tuple[int, int, int, int]]:
    height, width = frame.shape[:2]
    x0 = max(0, min(width - 1, int(round(box.x * width))))
    y0 = max(0, min(height - 1, int(round(box.y * height))))
    x1 = max(x0 + 1, min(width, int(round((box.x + box.width) * width))))
    y1 = max(y0 + 1, min(height, int(round((box.y + box.height) * height))))
    return frame[y0:y1, x0:x1], (x0, y0, x1, y1)


def cluster_hits(
    hits: list[tuple[float, float, float]],
    cluster_gap: float = DEFAULT_CLUSTER_GAP,
    max_cluster_span: float = DEFAULT_MAX_CLUSTER_SPAN,
) -> list[Candidate]:
    """Merge hits within cluster_gap and max_cluster_span; keep nearest to rim.

    The max_cluster_span cap prevents long chains of adjacent hits (e.g. rapid
    shots or highlights) from collapsing multiple goals into one candidate.
    """
    if not hits:
        return []
    ordered = sorted(hits, key=lambda item: item[0])
    candidates: list[Candidate] = []
    cluster: list[tuple[float, float, float]] = []

    def flush() -> None:
        if not cluster:
            return
        best = min(cluster, key=lambda item: item[2])
        candidates.append(
            Candidate(
                timestamp=round(best[0], 3),
                confidence=round(best[1], 4),
                distance=round(best[2], 5),
            )
        )

    for hit in ordered:
        if cluster and (
            hit[0] - cluster[-1][0] > cluster_gap
            or (max_cluster_span > 0 and hit[0] - cluster[0][0] > max_cluster_span)
        ):
            flush()
            cluster = []
        cluster.append(hit)
    flush()
    return candidates


def scan_candidates(
    video_path: Path,
    rim_box: BoundingBox,
    inference: YoloOnnxInference,
    *,
    sample_fps: float = DEFAULT_SAMPLE_FPS,
    trigger_margin_x: float = DEFAULT_TRIGGER_MARGIN_X,
    trigger_margin_y: float = DEFAULT_TRIGGER_MARGIN_Y,
    crop_margin_x: float = DEFAULT_CROP_MARGIN_X,
    crop_margin_y: float = DEFAULT_CROP_MARGIN_Y,
    cluster_gap: float = DEFAULT_CLUSTER_GAP,
    start_time: Optional[float] = None,
    end_time: Optional[float] = None,
    rotate180: bool = False,
    progress_cb: Optional[Callable[[float], None]] = None,
    stats_out: Optional[dict] = None,
    logger=None,
) -> list[Candidate]:
    trigger_zone = clamp_box(expand_box(rim_box, trigger_margin_x, trigger_margin_y))
    crop_box = clamp_box(expand_box(rim_box, crop_margin_x, crop_margin_y))
    reader = VideoReader(
        Path(video_path),
        start_time=start_time,
        end_time=end_time,
        rotate180=rotate180,
        max_fps=sample_fps,
        logger=logger,
    )
    duration = max(1e-6, reader.meta.duration - reader.start_time)
    hits: list[tuple[float, float, float]] = []
    frame_count = 0

    for timestamp, frame in reader.frames():
        frame_count += 1
        crop, (x0, y0, x1, y1) = crop_frame(frame, crop_box)
        detections = inference.detect(crop, label_filter={"basketball"})
        frame_h, frame_w = frame.shape[:2]
        crop_w = max(1, x1 - x0)
        crop_h = max(1, y1 - y0)
        for detection in detections:
            cx = (x0 + detection.bbox.center_x * crop_w) / frame_w
            cy = (y0 + detection.bbox.center_y * crop_h) / frame_h
            if trigger_zone.contains(cx, cy):
                distance = (
                    (cx - rim_box.center_x) ** 2
                    + (cy - rim_box.center_y) ** 2
                ) ** 0.5
                hits.append((timestamp, detection.confidence, distance))
        if progress_cb is not None:
            progress_cb(min(1.0, max(0.0, (timestamp - reader.start_time) / duration)))

    if logger is not None:
        logger.info(
            "decision",
            "candidate scan finished",
            frames=frame_count,
            hits=len(hits),
        )
    if stats_out is not None:
        stats_out["frames"] = frame_count
        stats_out["hits"] = len(hits)
        stats_out["triggerZone"] = {
            "x": trigger_zone.x,
            "y": trigger_zone.y,
            "width": trigger_zone.width,
            "height": trigger_zone.height,
        }
        stats_out["cropBox"] = {
            "x": crop_box.x,
            "y": crop_box.y,
            "width": crop_box.width,
            "height": crop_box.height,
        }
    return cluster_hits(hits, cluster_gap=cluster_gap)
