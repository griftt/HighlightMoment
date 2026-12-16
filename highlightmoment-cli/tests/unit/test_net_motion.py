import numpy as np
import pytest

from highlightmoment_cli.domain import BoundingBox
from highlightmoment_cli.logic.net_motion import (
    BallSighting,
    NetMotionDecision,
    NetMotionGate,
    NetMotionSample,
    NetMotionSampler,
)


def sample(t: float, active: float) -> NetMotionSample:
    return NetMotionSample(t, active, active * 100)


def test_passes_when_residual_motion_is_high():
    samples = [sample(4.35 + i * 0.05, 0.05) for i in range(10)]
    assert NetMotionGate.decide(4.0, samples, 0.012) is NetMotionDecision.PASS


def test_rejects_when_residual_motion_is_low():
    samples = [sample(4.35 + i * 0.05, 0.005) for i in range(10)]
    assert NetMotionGate.decide(4.0, samples, 0.012) is NetMotionDecision.REJECT


def test_insufficient_data():
    samples = [sample(4.35 + i * 0.05, 0.0) for i in range(3)]
    assert NetMotionGate.decide(4.0, samples, 0.012) is NetMotionDecision.INSUFFICIENT_DATA


def test_average_activity_and_window_filtering():
    samples = [
        sample(4.35, 0.02), sample(4.40, 0.04), sample(4.45, 0.03),
        sample(4.50, 0.03), sample(4.55, 0.03), sample(4.10, 0.5),
    ]
    mean, count = NetMotionGate.average_activity(4.0, samples)
    assert count == 5
    assert mean == pytest.approx(0.03)


def test_transient_peak():
    samples = [
        sample(3.90, 0.001), sample(3.95, 0.16), sample(4.00, 0.02),
        sample(4.10, 0.05), sample(4.35, 0.004), sample(4.60, 0.50),
    ]
    assert NetMotionGate.transient_peak(4.0, samples) == pytest.approx(0.16)


RIM = BoundingBox(0.40, 0.10, 0.20, 0.05)


def sight(t: float, x: float, y: float) -> BallSighting:
    return BallSighting(t, (x, y))


def test_ball_reappears_below_rim():
    assert NetMotionGate.ball_reappears_below_rim(4.0, RIM, [sight(5.2, 0.50, 0.17)]) is True
    assert NetMotionGate.ball_reappears_below_rim(4.0, RIM, [sight(4.02, 0.50, 0.17)]) is False
    assert NetMotionGate.ball_reappears_below_rim(4.0, RIM, [sight(5.7, 0.50, 0.17)]) is False
    assert NetMotionGate.ball_reappears_below_rim(4.0, RIM, [sight(5.2, 0.72, 0.17)]) is False
    assert NetMotionGate.ball_reappears_below_rim(4.0, RIM, [sight(5.2, 0.50, 0.12)]) is False


def test_ball_crosses_rim_downward():
    sightings = [
        sight(3.70, 0.48, 0.11), sight(3.85, 0.49, 0.12),
        sight(4.00, 0.50, 0.13), sight(5.20, 0.50, 0.18),
    ]
    assert NetMotionGate.ball_crosses_rim_downward(4.0, RIM, sightings) is True
    outside = [sight(4.00, 0.85, 0.13), sight(5.20, 0.50, 0.18)]
    assert NetMotionGate.ball_crosses_rim_downward(4.0, RIM, outside) is False
    static = [sight(3.60 + i * 0.10, 0.50, 0.13) for i in range(8)] + [sight(5.20, 0.50, 0.18)]
    assert NetMotionGate.ball_crosses_rim_downward(4.0, RIM, static) is False
    edge = BoundingBox(0.40, -0.001, 0.20, 0.05)
    assert NetMotionGate.ball_crosses_rim_downward(4.0, edge, [sight(5.20, 0.50, 0.08)]) is True


def test_ball_descends_before_anchor():
    descending = [sight(3.60, 0.50, 0.10), sight(3.80, 0.50, 0.12), sight(4.00, 0.50, 0.15)]
    rising = [sight(3.60, 0.50, 0.22), sight(3.80, 0.50, 0.18), sight(4.00, 0.50, 0.14)]
    assert NetMotionGate.ball_descends_before_anchor(4.0, descending) is True
    assert NetMotionGate.ball_descends_before_anchor(4.0, rising) is False
    assert NetMotionGate.ball_descends_before_anchor(4.0, [sight(4.0, 0.5, 0.15)]) is True


def test_sampler_detects_frame_difference_and_masks_ball():
    sampler = NetMotionSampler()
    rim = BoundingBox(0.40, 0.10, 0.20, 0.05)
    base = np.full((240, 320), 50, dtype=np.uint8)
    first = sampler.sample(base, 0.0, rim, [])
    assert first is None
    moved = base.copy()
    moved[60:110, 140:190] = 200
    second = sampler.sample(moved, 0.033, rim, [])
    assert second is not None
    assert second.active_fraction > 0.0
    assert second.mean_difference > 0.0
    # 同一运动被球框完全遮住时 activity 应为 0
    sampler.reset()
    sampler.sample(base, 0.0, rim, [BoundingBox(0.0, 0.0, 1.0, 1.0)])
    masked = sampler.sample(moved, 0.033, rim, [BoundingBox(0.0, 0.0, 1.0, 1.0)])
    assert masked is None  # 可计像素比例 < 0.25
