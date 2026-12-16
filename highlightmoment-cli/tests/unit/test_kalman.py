import pytest

from highlightmoment_cli.tracking.kalman import BallKalmanFilter


def test_predict_moves_position_by_velocity():
    kf = BallKalmanFilter(center=(0.5, 0.5), timestamp=0.0)
    kf.predict(1.0)
    assert kf.center == pytest.approx((0.5, 0.5))


def test_update_pulls_center_towards_measurement():
    kf = BallKalmanFilter(center=(0.5, 0.5), timestamp=0.0)
    kf.update((0.6, 0.5))
    assert 0.5 < kf.center[0] < 0.6
    assert kf.center[1] == pytest.approx(0.5)


def test_reset_sets_velocity():
    kf = BallKalmanFilter(center=(0.5, 0.5), timestamp=0.0)
    kf.reset(center=(0.5, 0.5), timestamp=0.0, velocity=(0.0, 1.0))
    kf.predict(0.1)
    assert kf.center[1] == pytest.approx(0.6)
