import pytest

from highlightmoment_cli.config import AnalysisConfig
from highlightmoment_cli.domain import BoundingBox, CalibratedEvent, CalibratingEvent, DetectedObject
from highlightmoment_cli.logic.analysis_logic import AnalysisLogicService


def obj(label: str, box: BoundingBox, confidence: float = 0.9) -> DetectedObject:
    return DetectedObject(label=label, confidence=confidence, bbox=box)


def rim(x: float = 0.4, y: float = 0.1, w: float = 0.2, h: float = 0.05, confidence: float = 0.9):
    return obj("rim", BoundingBox(x, y, w, h), confidence)


def test_calibration_collects_median_after_required_frames():
    cfg = AnalysisConfig(calibration_frames=3, periodic_recalibration_interval=None)
    service = AnalysisLogicService(cfg)
    assert not service.is_calibrated
    assert isinstance(service.process_frame([rim(0.40, 0.10)], 0.0), CalibratingEvent)
    assert isinstance(service.process_frame([rim(0.42, 0.12)], 0.1), CalibratingEvent)
    event = service.process_frame([rim(0.44, 0.14)], 0.2)
    assert isinstance(event, CalibratedEvent)
    assert service.is_calibrated
    assert service.locked_rim_box.x == pytest.approx(0.42)
    assert service.locked_rim_box.y == pytest.approx(0.12)


def test_initial_calibrated_box_skips_calibration():
    box = BoundingBox(0.40, 0.10, 0.20, 0.05)
    cfg = AnalysisConfig(initial_calibrated_box=box, periodic_recalibration_interval=None)
    service = AnalysisLogicService(cfg)
    assert service.is_calibrated
    assert service.locked_rim_box == box
    assert service.needs_followup_rim_check is True


def test_zones_match_swift_geometry():
    box = BoundingBox(0.40, 0.10, 0.20, 0.05)
    cfg = AnalysisConfig(
        sensitivity="balanced",
        initial_calibrated_box=box,
        periodic_recalibration_interval=None,
    )
    service = AnalysisLogicService(cfg)
    # balanced: entryInsetRatio=0.05, entryProximityFactor=0.50, targetZoneHeight=0.06
    # entryAboveHeight = max(0.06, 0.05*2) = 0.10
    tz = service._target_zone
    assert tz.min_x == pytest.approx(0.41)
    assert tz.min_y == pytest.approx(0.0)
    assert tz.width == pytest.approx(0.18)
    assert tz.height == pytest.approx(0.10 + 0.05 * 1.06)
    # proximity: margin = 0.20 * 0.50 = 0.10
    pz = service._proximity_zone
    assert pz.min_x == pytest.approx(0.30)
    assert pz.width == pytest.approx(0.40)
    assert pz.height == pytest.approx(0.10 + 0.10)
    # below zone: margin = 0.20*0.28=0.056; y starts at maxY + h*0.10
    bz = service._below_target_zone
    assert bz.min_x == pytest.approx(0.344)
    assert bz.min_y == pytest.approx(0.155)
    assert bz.height == pytest.approx(max(0.08, 0.05 * 3.5))


def test_periodic_recalibration_smooths_after_two_consistent_frames():
    box = BoundingBox(0.40, 0.10, 0.20, 0.05)
    cfg = AnalysisConfig(
        initial_calibrated_box=box,
        periodic_recalibration_interval=None,
    )
    service = AnalysisLogicService(cfg)
    moved = rim(0.43, 0.10)
    service.check_periodic_rim_recalibration([moved], 1.0)
    assert service.locked_rim_box.x == pytest.approx(0.40)
    assert service.needs_followup_rim_check is True
    service.check_periodic_rim_recalibration([moved], 2.0)
    assert service.locked_rim_box.x == pytest.approx(0.40 * 0.25 + 0.43 * 0.75)
    assert service.needs_followup_rim_check is False


def test_periodic_recalibration_ignores_tiny_and_huge_shift():
    box = BoundingBox(0.40, 0.10, 0.20, 0.05)
    service = AnalysisLogicService(AnalysisConfig(initial_calibrated_box=box, periodic_recalibration_interval=None))
    service.check_periodic_rim_recalibration([rim(0.401, 0.10)], 1.0)
    assert service.needs_followup_rim_check is False
    service.check_periodic_rim_recalibration([rim(0.80, 0.10)], 2.0)
    assert service.needs_followup_rim_check is False


def hoop(x: float = 0.4, y: float = 0.1, w: float = 0.10, h: float = 0.10, confidence: float = 0.9):
    return obj("hoop", BoundingBox(x, y, w, h), confidence)


def test_hoop_first_calibration_and_native_net_zone():
    cfg = AnalysisConfig(calibration_frames=3, periodic_recalibration_interval=None)
    service = AnalysisLogicService(cfg)
    for i in range(3):
        event = service.process_frame([hoop(0.40, 0.10, 0.10, 0.10), rim(0.80, 0.80)], i * 0.1)
    assert isinstance(event, CalibratedEvent)
    assert service.last_rim_source == "hoop"
    assert service.locked_rim_box.x == pytest.approx(0.40)
    assert service.locked_rim_box.y == pytest.approx(0.102)
    assert service.locked_rim_box.height == pytest.approx(0.036)
    bz = service.current_below_target_zone
    assert bz is not None
    assert bz.min_y == pytest.approx(0.138 + 0.036 * 0.05)


def test_dynamic_camera_tracks_ema_fallback_and_snaps():
    cfg = AnalysisConfig(
        camera_mode="dynamic",
        calibration_frames=30,
        periodic_recalibration_interval=None,
    )
    service = AnalysisLogicService(cfg)
    # Dynamic mode calibrates in 3 frames.
    assert isinstance(service.process_frame([hoop(0.40, 0.20, 0.08, 0.10)], 0.0), CalibratingEvent)
    assert isinstance(service.process_frame([hoop(0.40, 0.20, 0.08, 0.10)], 0.1), CalibratingEvent)
    assert isinstance(service.process_frame([hoop(0.40, 0.20, 0.08, 0.10)], 0.2), CalibratedEvent)
    assert service.last_rim_source == "hoop"

    # Small shift smooths via EMA (alpha=0.35).
    service.process_frame([hoop(0.42, 0.20, 0.08, 0.10)], 0.3)
    assert service.locked_rim_box.x == pytest.approx(0.40 * 0.65 + 0.42 * 0.35)
    assert service.did_snap_dynamic_rim is False

    # 3 consecutive hoop misses trigger rim fallback.
    service.process_frame([rim(0.41, 0.202, 0.08, 0.036)], 0.4)
    assert service.last_rim_source == "hoop"
    service.process_frame([rim(0.41, 0.202, 0.08, 0.036)], 0.5)
    assert service.last_rim_source == "hoop"
    service.process_frame([rim(0.41, 0.202, 0.08, 0.036)], 0.6)
    assert service.last_rim_source == "rimFallback"

    # Large jump (>= 0.12) requires 2 consistent frames to snap.
    far_hoop = hoop(0.75, 0.25, 0.08, 0.10)
    service.process_frame([far_hoop], 0.7)
    assert service.did_snap_dynamic_rim is False
    service.process_frame([far_hoop], 0.8)
    assert service.did_snap_dynamic_rim is True
    assert service.locked_rim_box.x == pytest.approx(0.75)
