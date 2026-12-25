from pathlib import Path

import numpy as np
import pytest

from highlightmoment_cli.decision import rim
from highlightmoment_cli.domain import BoundingBox, DetectedObject


def _box(x, y, w=0.03, h=0.02):
    return BoundingBox(x, y, w, h)


def test_select_stable_rim_box_uses_median_and_filters_outliers():
    boxes = [_box(0.30, 0.25), _box(0.31, 0.26), _box(0.32, 0.24), _box(0.305, 0.255), _box(0.315, 0.26), _box(0.31, 0.25)]
    boxes.append(_box(0.80, 0.70))
    result = rim.select_stable_rim_box(boxes, min_detections=5)
    assert result is not None
    assert result.x == pytest.approx(0.31, abs=0.01)
    assert result.y == pytest.approx(0.255, abs=0.01)


def test_select_stable_rim_box_rejects_too_few_or_unstable():
    assert rim.select_stable_rim_box([_box(0.3, 0.2)] * 5, min_detections=6) is None
    scattered = [
        _box(0.1, 0.1),
        _box(0.4, 0.4),
        _box(0.7, 0.7),
        _box(0.2, 0.8),
        _box(0.8, 0.2),
        _box(0.5, 0.1),
    ]
    assert rim.select_stable_rim_box(scattered, min_detections=6) is None


class _FakeReader:
    instances = []

    def __init__(self, path, start_time=None, end_time=None, rotate180=False, max_fps=None, logger=None):
        self.path = path
        self.start_time = 0.0 if start_time is None else start_time
        self.end_time = end_time
        self.rotate180 = rotate180
        self.max_fps = max_fps
        self.meta = type("Meta", (), {"duration": 100.0})()
        self.__class__.instances.append(self)

    def frames(self):
        frame = np.zeros((10, 10, 3), dtype=np.uint8)
        for i in range(5):
            yield float(i), frame


class _FakeInference:
    def __init__(self, responses):
        self.responses = responses
        self.labels_seen = []

    def detect(self, frame, label_filter=None):
        self.labels_seen.append(set(label_filter or set()))
        return self.responses.pop(0) if self.responses else []


def _rim_det(x, y, conf=0.5, label="rim"):
    return DetectedObject(label=label, confidence=conf, bbox=_box(x, y))


def test_detect_rim_box_samples_window_and_clusters(monkeypatch):
    _FakeReader.instances.clear()
    responses = [
        [_rim_det(0.31, 0.26, 0.6)],
        [],
        [_rim_det(0.31, 0.26, 0.2)],
        [_rim_det(0.30, 0.25, 0.4)],
        [_rim_det(0.32, 0.25, 0.5)],
    ]
    inference = _FakeInference(responses)
    monkeypatch.setattr(rim, "VideoReader", _FakeReader)
    result = rim.detect_rim_box(
        Path("v.mp4"),
        inference,
        start_time=10.0,
        end_time=90.0,
        rotate180=True,
        min_detections=3,
        max_samples=5,
    )
    assert result is not None
    assert result.x == pytest.approx(0.31, abs=0.015)
    assert _FakeReader.instances[-1].start_time == pytest.approx(10.0)
    assert _FakeReader.instances[-1].end_time == pytest.approx(25.0)
    assert _FakeReader.instances[-1].rotate180 is True
    assert _FakeReader.instances[-1].max_fps == 8.0
    assert inference.labels_seen[0] == {
        "rim",
        "1",
        "basket",
        "class_1",
        "hoop",
        "3",
        "class_3",
    }


def test_detect_rim_box_returns_none_without_enough_detections(monkeypatch):
    _FakeReader.instances.clear()
    inference = _FakeInference([[_rim_det(0.31, 0.26)], [], [], [], []])
    monkeypatch.setattr(rim, "VideoReader", _FakeReader)
    result = rim.detect_rim_box(Path("v.mp4"), inference, min_detections=3)
    assert result is None


def test_detect_rim_box_filters_low_confidence_and_other_labels(monkeypatch):
    _FakeReader.instances.clear()
    responses = [
        [_rim_det(0.31, 0.26, conf=0.05)],
        [_rim_det(0.31, 0.26, conf=0.9, label="basketball")],
        [_rim_det(0.31, 0.26, conf=0.3)],
    ]
    inference = _FakeInference(responses)
    monkeypatch.setattr(rim, "VideoReader", _FakeReader)
    result = rim.detect_rim_box(Path("v.mp4"), inference, min_detections=1, max_samples=3)
    assert result is not None
    assert result.x == pytest.approx(0.31)


def test_detect_rim_box_retries_next_window_when_first_fails(monkeypatch):
    _FakeReader.instances.clear()
    responses = [
        [_rim_det(0.1, 0.1)],
        [_rim_det(0.4, 0.4)],
        [_rim_det(0.7, 0.7)],
        [_rim_det(0.2, 0.8)],
        [_rim_det(0.8, 0.2)],
    ] + [[_rim_det(0.31, 0.26, conf=0.6)] for _ in range(5)]
    inference = _FakeInference(responses)
    monkeypatch.setattr(rim, "VideoReader", _FakeReader)
    result = rim.detect_rim_box(Path("v.mp4"), inference, min_detections=3, max_samples=5)
    assert result is not None
    assert result.x == pytest.approx(0.31, abs=0.01)
    assert len(_FakeReader.instances) == 3
    assert _FakeReader.instances[-2].start_time == pytest.approx(0.0)
    assert _FakeReader.instances[-1].start_time == pytest.approx(15.0)


def test_detect_rim_box_clamps_coordinates_into_frame(monkeypatch):
    _FakeReader.instances.clear()
    responses = [[_rim_det(0.98, -0.01, conf=0.6)] for _ in range(5)]
    inference = _FakeInference(responses)
    monkeypatch.setattr(rim, "VideoReader", _FakeReader)
    result = rim.detect_rim_box(Path("v.mp4"), inference, min_detections=3, max_samples=5)
    assert result is not None
    assert result.x >= 0.0
    assert result.y >= 0.0
    assert result.x + result.width <= 1.0
    assert result.y + result.height <= 1.0


def test_detect_rim_box_prefers_hoop_and_estimates_rim(monkeypatch):
    _FakeReader.instances.clear()
    hoop_box = BoundingBox(0.30, 0.20, 0.04, 0.05)
    rim_box = BoundingBox(0.80, 0.70, 0.04, 0.02)
    responses = [
        [
            DetectedObject(label="hoop", confidence=0.85, bbox=hoop_box),
            DetectedObject(label="rim", confidence=0.95, bbox=rim_box),
        ]
        for _ in range(5)
    ]
    inference = _FakeInference(responses)
    monkeypatch.setattr(rim, "VideoReader", _FakeReader)
    result = rim.detect_rim_box(Path("v.mp4"), inference, min_detections=3, max_samples=5)
    assert result is not None
    assert result.x == pytest.approx(0.30)
    assert result.y == pytest.approx(0.20 + 0.05 * 0.02)
    assert result.width == pytest.approx(0.04)
    assert result.height == pytest.approx(0.05 * 0.36)
