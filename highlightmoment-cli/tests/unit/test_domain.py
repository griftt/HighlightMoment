import pytest

from highlightmoment_cli.domain import BoundingBox, DetectedObject


def test_bounding_box_geometry():
    box = BoundingBox(x=0.4, y=0.1, width=0.2, height=0.05)
    assert box.center_x == pytest.approx(0.5)
    assert box.center_y == pytest.approx(0.125)
    assert box.max_x == pytest.approx(0.6)
    assert box.max_y == pytest.approx(0.15)
    assert box.contains(0.5, 0.125) is True
    assert box.contains(0.1, 0.125) is False


def test_bounding_box_iou():
    a = BoundingBox(0.0, 0.0, 0.2, 0.2)
    b = BoundingBox(0.1, 0.0, 0.2, 0.2)
    assert a.iou(b) == pytest.approx(1 / 3)
    assert a.iou(BoundingBox(0.5, 0.5, 0.1, 0.1)) == 0.0


def test_detected_object_construction():
    obj = DetectedObject(label="ball", confidence=0.9, bbox=BoundingBox(0, 0, 0.1, 0.1))
    assert obj.label == "ball"
    assert obj.confidence == 0.9
