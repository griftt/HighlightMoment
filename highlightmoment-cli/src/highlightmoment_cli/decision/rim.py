from __future__ import annotations

from pathlib import Path
from statistics import median
from typing import Optional

from ..domain import BoundingBox
from ..logic.analysis_logic import estimate_rim_box
from ..video.reader import VideoReader

DEFAULT_AUTO_SAMPLE_FPS = 8.0
DEFAULT_AUTO_WINDOW_SECONDS = 15.0
DEFAULT_AUTO_MAX_SAMPLES = 60
DEFAULT_AUTO_MIN_DETECTIONS = 6
DEFAULT_AUTO_MIN_CONFIDENCE = 0.15
DEFAULT_AUTO_MAX_WINDOWS = 4


def _median_box(boxes: list[BoundingBox]) -> BoundingBox:
    return BoundingBox(
        x=float(median(box.x for box in boxes)),
        y=float(median(box.y for box in boxes)),
        width=float(median(box.width for box in boxes)),
        height=float(median(box.height for box in boxes)),
    )


def _clamp_box(box: BoundingBox) -> BoundingBox:
    width = min(max(box.width, 0.0), 1.0)
    height = min(max(box.height, 0.0), 1.0)
    x = min(max(box.x, 0.0), max(0.0, 1.0 - width))
    y = min(max(box.y, 0.0), max(0.0, 1.0 - height))
    return BoundingBox(x=x, y=y, width=width, height=height)


def select_stable_rim_box(
    boxes: list[BoundingBox],
    *,
    min_detections: int = DEFAULT_AUTO_MIN_DETECTIONS,
) -> Optional[BoundingBox]:
    """Pick the median of the dominant cluster of rim boxes."""
    if len(boxes) < min_detections:
        return None
    center = _median_box(boxes)
    tolerance = max(0.02, center.width * 1.5)
    inliers = [
        box
        for box in boxes
        if (
            (box.center_x - center.center_x) ** 2
            + (box.center_y - center.center_y) ** 2
        )
        ** 0.5
        <= tolerance
        and 0.4 <= box.width / max(center.width, 1e-6) <= 2.5
        and 0.4 <= box.height / max(center.height, 1e-6) <= 2.5
    ]
    if len(inliers) < min_detections:
        return None
    refined = _clamp_box(_median_box(inliers))
    if refined.width <= 0.005 or refined.height <= 0.005:
        return None
    return refined


def detect_rim_box(
    video_path: Path,
    inference,
    *,
    start_time: Optional[float] = None,
    end_time: Optional[float] = None,
    rotate180: bool = False,
    target_labels: Optional[set[str]] = None,
    hoop_fallback_labels: Optional[set[str]] = None,
    sample_fps: float = DEFAULT_AUTO_SAMPLE_FPS,
    window_seconds: float = DEFAULT_AUTO_WINDOW_SECONDS,
    max_samples: int = DEFAULT_AUTO_MAX_SAMPLES,
    min_detections: int = DEFAULT_AUTO_MIN_DETECTIONS,
    min_confidence: float = DEFAULT_AUTO_MIN_CONFIDENCE,
    max_windows: int = DEFAULT_AUTO_MAX_WINDOWS,
    logger=None,
) -> Optional[BoundingBox]:
    """Locate the rim automatically by sampling frames and clustering detections.

    Matches VideoAnalysisSDK hoop-first strategy: prefers 4-class ``hoop``
    detections (converted to iron rim via ``estimate_rim_box``) and falls back
    to ``rim`` detections when ``hoop`` is absent or using a 3-class model.
    """
    labels = {label.lower() for label in (target_labels or {"rim", "1", "basket", "class_1"})}
    hoop_labels = {
        label.lower()
        for label in (
            {"hoop", "3", "class_3"}
            if hoop_fallback_labels is None
            else hoop_fallback_labels
        )
    }
    query_labels = labels | hoop_labels
    hoop_min_confidence = max(min_confidence, 0.25)
    video_path = Path(video_path)
    reader_probe = VideoReader(video_path, start_time=start_time, end_time=end_time)
    duration = reader_probe.meta.duration
    window_start = 0.0 if start_time is None else float(start_time)
    limit = duration if end_time is None else min(duration, float(end_time))
    if limit <= window_start + 1e-3:
        return None
    result: Optional[BoundingBox] = None
    samples = 0
    detections_count = 0
    windows_tried = 0
    cursor = window_start
    while cursor < limit - 1e-3 and windows_tried < max_windows:
        window_end = min(limit, cursor + window_seconds)
        windows_tried += 1
        reader = VideoReader(
            video_path,
            start_time=cursor,
            end_time=window_end,
            rotate180=rotate180,
            max_fps=sample_fps,
            logger=logger,
        )
        boxes: list[BoundingBox] = []
        window_samples = 0
        for _timestamp, frame in reader.frames():
            samples += 1
            window_samples += 1
            try:
                detections = inference.detect(frame, label_filter=query_labels)
            except Exception:  # noqa: BLE001
                detections = []
            hoops = [
                detection
                for detection in detections
                if detection.label.lower() in hoop_labels
                and detection.confidence >= hoop_min_confidence
            ]
            if hoops:
                best_hoop = max(hoops, key=lambda item: item.confidence)
                boxes.append(estimate_rim_box(best_hoop.bbox))
            else:
                candidates = [
                    detection
                    for detection in detections
                    if detection.label.lower() in labels
                    and detection.confidence >= min_confidence
                ]
                if candidates:
                    best = max(candidates, key=lambda item: item.confidence)
                    boxes.append(best.bbox)
            if window_samples >= max_samples:
                break
        detections_count += len(boxes)
        result = select_stable_rim_box(boxes, min_detections=min_detections)
        if result is not None:
            break
        cursor = window_end
    if logger is not None:
        logger.info(
            "decision",
            "auto rim detection finished",
            samples=samples,
            detections=detections_count,
            windows=windows_tried,
            found=result is not None,
            x=round(result.x, 4) if result is not None else None,
            y=round(result.y, 4) if result is not None else None,
            width=round(result.width, 4) if result is not None else None,
            height=round(result.height, 4) if result is not None else None,
        )
    return result
