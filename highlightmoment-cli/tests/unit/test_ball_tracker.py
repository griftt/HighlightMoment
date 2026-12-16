from highlightmoment_cli.domain import BoundingBox, DetectedObject
from highlightmoment_cli.tracking.ball_tracker import (
    ByteTrackBallTracker,
    LegacyBallTracker,
    OCSortBallTracker,
    make_tracker,
)


def ball(cx: float, cy: float, confidence: float = 0.90, size: float = 0.02) -> DetectedObject:
    return DetectedObject(
        label="ball",
        confidence=confidence,
        bbox=BoundingBox(cx - size / 2, cy - size / 2, size, size),
    )


RIM = (0.5, 0.10)


def test_legacy_chooses_ball_nearest_rim():
    tracker = LegacyBallTracker()
    state = tracker.update([ball(0.10, 0.60), ball(0.50, 0.15)], 0.0, RIM)
    assert state is not None
    assert state.box.center_x == 0.50
    assert state.is_continuous is False


def test_legacy_rejects_continuity_after_long_gap():
    tracker = LegacyBallTracker()
    tracker.update([ball(0.50, 0.50)], 0.0, RIM)
    continuous = tracker.update([ball(0.50, 0.52)], 0.10, RIM)
    assert continuous is not None and continuous.is_continuous is True
    after_gap = tracker.update([ball(0.50, 0.54)], 1.00, RIM)
    assert after_gap is not None and after_gap.is_continuous is False


def test_bytetrack_bridges_single_missed_frame():
    tracker = ByteTrackBallTracker()
    first = tracker.update([ball(0.50, 0.90)], 0.0, RIM)
    assert first is not None
    track_id = first.track_id
    second = tracker.update([ball(0.50, 0.85)], 0.1, RIM)
    assert second is not None and second.is_continuous is True
    assert second.track_id == track_id
    missed = tracker.update([], 0.2, RIM)
    assert missed is not None and missed.is_predicted is True
    recovered = tracker.update([ball(0.50, 0.75)], 0.3, RIM)
    assert recovered is not None
    assert recovered.is_predicted is False
    assert recovered.is_continuous is True
    assert recovered.track_id == track_id
    assert recovered.previous_observed_center == (0.50, 0.85)


def test_bytetrack_low_score_detection_keeps_track():
    tracker = ByteTrackBallTracker()
    first = tracker.update([ball(0.50, 0.90, 0.90)], 0.0, RIM)
    low = tracker.update([ball(0.50, 0.88, 0.20)], 0.1, RIM)
    assert low is not None
    assert low.is_predicted is False
    assert low.track_id == first.track_id
    assert low.is_continuous is True


def test_bytetrack_keeps_primary_ball_near_rim_with_distractor():
    tracker = ByteTrackBallTracker()
    first = tracker.update([ball(0.10, 0.70), ball(0.50, 0.20)], 0.0, RIM)
    assert first.box.center_x == 0.50
    second = tracker.update([ball(0.10, 0.70), ball(0.50, 0.25)], 0.1, RIM)
    assert second.box.center_x == 0.50


def test_ocsort_reacquires_track_after_misses():
    tracker = OCSortBallTracker()
    first = tracker.update([ball(0.50, 0.90)], 0.0, RIM)
    tracker.update([ball(0.50, 0.85)], 0.1, RIM)
    missed1 = tracker.update([], 0.2, RIM)
    missed2 = tracker.update([], 0.3, RIM)
    assert missed1.is_predicted is True
    assert missed2.is_predicted is True
    recovered = tracker.update([ball(0.50, 0.70)], 0.4, RIM)
    assert recovered.is_predicted is False
    assert recovered.track_id == first.track_id
    assert recovered.is_continuous is True


def test_factory_kinds():
    assert isinstance(make_tracker("legacy"), LegacyBallTracker)
    assert isinstance(make_tracker("byteTrack"), ByteTrackBallTracker)
    assert isinstance(make_tracker("ocSort"), OCSortBallTracker)
