from __future__ import annotations

from dataclasses import replace
from typing import Iterable

import numpy as np

from ..domain import BoundingBox, DetectedObject

DEFAULT_MIN_ROI_SPAN = 0.70
DISTANT_RIM_TRIGGER = 0.055
TARGET_RIM_SPAN_IN_ROI = 0.085
DISTANT_MIN_ROI_SPAN = 0.28


def should_apply_locked_rim_roi(
    rim_box: BoundingBox,
    oriented_aspect: float,
    config_enabled: bool = False,
) -> bool:
    """Mirror VideoAnalysisService.shouldApplyLockedRimROI."""
    if config_enabled:
        return True
    safe_aspect = max(0.1, oriented_aspect)
    if safe_aspect >= 1.0:
        return rim_box.width > 0 and rim_box.width < DISTANT_RIM_TRIGGER
    return rim_box.height > 0 and rim_box.height < DISTANT_RIM_TRIGGER


def compute_locked_rim_roi(
    rim_box: BoundingBox,
    oriented_aspect: float,
) -> BoundingBox:
    """Mirror VideoAnalysisService.computeLockedRimROI (normalized coords)."""
    safe_aspect = max(0.1, oriented_aspect)
    if safe_aspect >= 1.0:
        if rim_box.width > 0 and rim_box.width < DISTANT_RIM_TRIGGER:
            rw = min(
                DEFAULT_MIN_ROI_SPAN,
                max(DISTANT_MIN_ROI_SPAN, rim_box.width / TARGET_RIM_SPAN_IN_ROI),
            )
            rh = min(0.86, max(0.35, rw * safe_aspect))
        else:
            rh = min(1.0, max(0.86, rim_box.height * 7.5))
            rw = min(1.0, max(DEFAULT_MIN_ROI_SPAN, rh / safe_aspect))
    else:
        if rim_box.height > 0 and rim_box.height < DISTANT_RIM_TRIGGER:
            rh = min(
                DEFAULT_MIN_ROI_SPAN,
                max(DISTANT_MIN_ROI_SPAN, rim_box.height / TARGET_RIM_SPAN_IN_ROI),
            )
            rw = min(0.86, max(0.35, rh / safe_aspect))
        else:
            rw = min(1.0, max(0.86, rim_box.width * 7.5))
            rh = min(1.0, max(DEFAULT_MIN_ROI_SPAN, rw * safe_aspect))

    origin_x = min(max(0.0, rim_box.center_x - rw * 0.5), 1.0 - rw)
    origin_y = min(max(0.0, rim_box.center_y - rh * 0.40), 1.0 - rh)
    return BoundingBox(origin_x, origin_y, rw, rh)


def crop_roi(
    frame: np.ndarray,
    roi: BoundingBox,
) -> tuple[np.ndarray, tuple[int, int, int, int]]:
    height, width = frame.shape[:2]
    x0 = max(0, min(width - 1, int(round(roi.x * width))))
    y0 = max(0, min(height - 1, int(round(roi.y * height))))
    x1 = max(x0 + 1, min(width, int(round((roi.x + roi.width) * width))))
    y1 = max(y0 + 1, min(height, int(round((roi.y + roi.height) * height))))
    return frame[y0:y1, x0:x1], (x0, y0, x1, y1)


def map_objects_from_roi(
    objects: Iterable[DetectedObject],
    rect: tuple[int, int, int, int],
    frame_width: int,
    frame_height: int,
) -> list[DetectedObject]:
    x0, y0, x1, y1 = rect
    crop_width = max(1, x1 - x0)
    crop_height = max(1, y1 - y0)
    mapped: list[DetectedObject] = []
    for obj in objects:
        bbox = obj.bbox
        mapped.append(
            replace(
                obj,
                bbox=BoundingBox(
                    (x0 + bbox.x * crop_width) / frame_width,
                    (y0 + bbox.y * crop_height) / frame_height,
                    bbox.width * crop_width / frame_width,
                    bbox.height * crop_height / frame_height,
                ),
            )
        )
    return mapped
