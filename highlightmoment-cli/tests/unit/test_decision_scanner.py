from pathlib import Path

import numpy as np
import pytest

from highlightmoment_cli.decision import scanner
from highlightmoment_cli.decision.scanner import (
    Candidate,
    clamp_box,
    cluster_hits,
    crop_frame,
    expand_box,
    scan_candidates,
)
from highlightmoment_cli.domain import BoundingBox, DetectedObject


def test_expand_and_clamp_box():
    rim = BoundingBox(0.4, 0.2, 0.1, 0.05)
    expanded = expand_box(rim, 2.0, 3.0)
    assert expanded.x == pytest.approx(0.2)
    assert expanded.y == pytest.approx(0.05)
    assert expanded.width == pytest.approx(0.5)
    assert expanded.height == pytest.approx(0.35)
    clamped = clamp_box(BoundingBox(-0.2, 0.9, 1.4, 0.3))
    assert clamped.x == 0.0
    assert clamped.y == pytest.approx(0.9)
    assert clamped.width == pytest.approx(1.0)
    assert clamped.height == pytest.approx(0.1)


def test_crop_frame_maps_pixels():
    frame = np.zeros((100, 200, 3), dtype=np.uint8)
    crop, (x0, y0, x1, y1) = crop_frame(frame, BoundingBox(0.25, 0.25, 0.5, 0.5))
    assert crop.shape == (50, 100, 3)
    assert (x0, y0, x1, y1) == (50, 25, 150, 75)


def test_cluster_hits_merges_and_keeps_nearest_to_rim():
    hits = [
        (10.0, 0.4, 0.30),
        (11.2, 0.8, 0.10),
        (12.4, 0.6, 0.20),
        (15.0, 0.5, 0.40),
    ]
    candidates = cluster_hits(hits, cluster_gap=2.5)
    assert [c.timestamp for c in candidates] == [11.2, 15.0]
    assert candidates[0].confidence == pytest.approx(0.8)
    assert candidates[0].distance == pytest.approx(0.10)


def test_cluster_hits_empty():
    assert cluster_hits([]) == []


def test_cluster_hits_splits_chained_hits_by_max_span():
    hits = [
        (10.0, 0.8, 0.12),
        (11.8, 0.7, 0.25),
        (13.8, 0.9, 0.08),
        (15.6, 0.6, 0.20),
    ]
    # Adjacent gaps are all <= 2.0s, but total span exceeds 3.5s.
    candidates = cluster_hits(hits, cluster_gap=2.5, max_cluster_span=3.5)
    assert [c.timestamp for c in candidates] == [10.0, 13.8]


class _FakeReader:
    def __init__(self, frames, duration=20.0):
        self._frames = frames
        self.meta = type("Meta", (), {"duration": duration})()
        self.start_time = 0.0

    def frames(self):
        yield from self._frames


class _FakeInference:
    def __init__(self, responses):
        self.responses = responses
        self.calls = 0

    def detect(self, frame, label_filter=None):
        response = self.responses[self.calls]
        self.calls += 1
        return response


def test_scan_candidates_triggers_in_zone_and_clusters(monkeypatch):
    frame = np.zeros((100, 200, 3), dtype=np.uint8)
    # Crop box for rim (0.4,0.2,0.1,0.05) with 4x/5x margins:
    # x 0.0..0.9 (180px), y 0.0..0.5 (50px) after clamping.
    crop_w, crop_h = 180, 50

    def det(frame_x, frame_y, conf=0.8):
        # Convert normalized frame coords into normalized crop coords.
        cx = frame_x * 200.0 / crop_w
        cy = frame_y * 100.0 / crop_h
        return DetectedObject(
            label="basketball",
            confidence=conf,
            bbox=BoundingBox(cx - 0.01, cy - 0.01, 0.02, 0.02),
        )

    responses = [
        [],
        [det(0.45, 0.225, 0.9)],
        [det(0.46, 0.24, 0.7)],
        [],
        [det(0.05, 0.10, 0.99)],  # outside trigger zone
    ]
    frames = [(float(i), frame) for i in range(5)]
    monkeypatch.setattr(
        scanner, "VideoReader", lambda *a, **k: _FakeReader(frames, duration=4.0)
    )
    inference = _FakeInference(responses)
    stats = {}
    progress = []
    candidates = scan_candidates(
        Path("v.mp4"),
        BoundingBox(0.4, 0.2, 0.1, 0.05),
        inference,
        sample_fps=8.0,
        progress_cb=progress.append,
        stats_out=stats,
    )
    assert len(candidates) == 1
    assert candidates[0].timestamp == 1.0
    assert candidates[0].confidence == pytest.approx(0.9)
    assert stats["frames"] == 5
    assert stats["hits"] == 2
    assert progress[-1] == pytest.approx(1.0)
    assert isinstance(candidates[0], Candidate)


def test_scan_dynamic_candidates_tracks_hoop_and_attaches_rim_box(monkeypatch):
    frame = np.zeros((100, 200, 3), dtype=np.uint8)
    hoop_det = DetectedObject(
        label="hoop",
        confidence=0.9,
        bbox=BoundingBox(0.40, 0.20, 0.04, 0.05),
    )
    ball_near = DetectedObject(
        label="basketball",
        confidence=0.85,
        bbox=BoundingBox(0.41, 0.21, 0.02, 0.02),
    )
    responses = [
        [hoop_det],
        [hoop_det],
        [hoop_det, ball_near],
        [hoop_det],
    ]
    frames = [(float(i), frame) for i in range(4)]
    monkeypatch.setattr(
        scanner, "VideoReader", lambda *a, **k: _FakeReader(frames, duration=3.0)
    )
    inference = _FakeInference(responses)
    stats = {}
    summary_rim, candidates = scanner.scan_dynamic_candidates(
        Path("v.mp4"),
        inference,
        sample_fps=8.0,
        stats_out=stats,
    )
    assert summary_rim is not None
    assert summary_rim.x == pytest.approx(0.40)
    assert len(candidates) == 1
    assert candidates[0].timestamp == 2.0
    assert candidates[0].rim_box is not None
    assert candidates[0].rim_box.x == pytest.approx(0.40)
    assert stats["frames"] == 4
    assert stats["hits"] == 1


def test_scan_candidates_forwards_max_cluster_span(monkeypatch):
    frame = np.zeros((100, 200, 3), dtype=np.uint8)
    crop_w, crop_h = 180, 50

    def det(frame_x, frame_y, conf=0.8):
        cx = frame_x * 200.0 / crop_w
        cy = frame_y * 100.0 / crop_h
        return DetectedObject(
            label="basketball",
            confidence=conf,
            bbox=BoundingBox(cx - 0.01, cy - 0.01, 0.02, 0.02),
        )

    # Hits at t=1.0, 2.5, 4.0, 5.5 -> adjacent gaps <= 1.5s, split by max_cluster_span=3.5s
    frames = [(1.0, frame), (2.5, frame), (4.0, frame), (5.5, frame)]
    responses = [[det(0.45, 0.225, 0.9)] for _ in frames]
    monkeypatch.setattr(
        scanner, "VideoReader", lambda *a, **k: _FakeReader(frames, duration=10.0)
    )
    candidates = scan_candidates(
        Path("v.mp4"),
        BoundingBox(0.4, 0.2, 0.1, 0.05),
        _FakeInference(responses),
        cluster_gap=2.5,
        max_cluster_span=3.5,
    )
    assert [c.timestamp for c in candidates] == [1.0, 5.5]
