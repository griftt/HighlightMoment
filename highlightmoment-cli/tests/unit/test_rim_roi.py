import numpy as np
import pytest

from highlightmoment_cli.domain import BoundingBox, DetectedObject
from highlightmoment_cli.logic.rim_roi import (
    compute_locked_rim_roi,
    crop_roi,
    map_objects_from_roi,
    should_apply_locked_rim_roi,
)


def test_distant_landscape_rim_auto_enables_and_computes_small_roi():
    rim = BoundingBox(0.312727, 0.263000, 0.026228, 0.018018)
    aspect = 16.0 / 9.0
    assert should_apply_locked_rim_roi(rim, aspect, config_enabled=False) is True
    roi = compute_locked_rim_roi(rim, aspect)
    assert roi.width == pytest.approx(0.026228 / 0.085)
    assert roi.height == pytest.approx(roi.width * aspect)
    assert roi.center_x == pytest.approx(rim.center_x, abs=0.25)
    assert roi.y >= 0.0
    assert roi.x >= 0.0
    assert roi.x + roi.width <= 1.0 + 1e-9
    assert roi.y + roi.height <= 1.0 + 1e-9


def test_near_landscape_rim_does_not_auto_enable_unless_configured():
    rim = BoundingBox(0.40, 0.10, 0.20, 0.05)
    aspect = 16.0 / 9.0
    assert should_apply_locked_rim_roi(rim, aspect, config_enabled=False) is False
    assert should_apply_locked_rim_roi(rim, aspect, config_enabled=True) is True
    roi = compute_locked_rim_roi(rim, aspect)
    assert roi.height == pytest.approx(0.86)
    assert roi.width == pytest.approx(0.70)


def test_crop_and_map_objects_back_to_full_frame_coordinates():
    frame = np.zeros((90, 160, 3), dtype=np.uint8)
    roi = BoundingBox(0.25, 0.20, 0.50, 0.50)
    crop, rect = crop_roi(frame, roi)
    x0, y0, x1, y1 = rect
    assert crop.shape == (y1 - y0, x1 - x0, 3)
    objects = [
        DetectedObject(
            label="basketball",
            confidence=0.9,
            bbox=BoundingBox(0.25, 0.50, 0.10, 0.20),
        )
    ]
    mapped = map_objects_from_roi(objects, rect, 160, 90)
    bbox = mapped[0].bbox
    assert bbox.x == pytest.approx((x0 + 0.25 * (x1 - x0)) / 160)
    assert bbox.y == pytest.approx((y0 + 0.50 * (y1 - y0)) / 90)
    assert bbox.width == pytest.approx(0.10 * (x1 - x0) / 160)
    assert bbox.height == pytest.approx(0.20 * (y1 - y0) / 90)
    assert mapped[0].label == "basketball"
    assert mapped[0].confidence == pytest.approx(0.9)
