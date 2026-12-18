import pytest

from highlightmoment_cli.config import (
    AnalysisConfig,
    ClipConfig,
    InferenceConfig,
    sensitivity_params,
)


def test_default_values():
    cfg = AnalysisConfig()
    assert cfg.inference_config.confidence_threshold == pytest.approx(0.15)
    assert cfg.inference_config.nms_threshold == pytest.approx(0.45)
    assert cfg.inference_config.max_detections == 100
    assert cfg.frame_skip == 3
    assert cfg.calibration_frames == 30
    assert cfg.event_window == pytest.approx(2.5)
    assert cfg.event_cooldown == pytest.approx(2.5)
    assert cfg.sensitivity == "highRecall"
    assert cfg.ball_tracker == "ocSort"
    assert cfg.periodic_recalibration_interval == pytest.approx(60.0)
    assert cfg.rotate180 is False
    assert cfg.emit_ambiguous_goals is False
    assert cfg.enable_locked_rim_roi is False
    assert cfg.net_motion_verification is False
    assert cfg.net_motion_threshold == pytest.approx(0.012)
    assert cfg.net_motion_confirm_threshold == pytest.approx(0.02)
    assert cfg.target_zone_height == pytest.approx(0.06)
    assert cfg.target_zone_below_height == pytest.approx(0.08)
    assert "rim" in cfg.target_labels
    assert "basketball" in cfg.object_labels
    clip = ClipConfig()
    assert clip.lead_time == pytest.approx(4.0)
    assert clip.trail_time == pytest.approx(2.0)
    assert clip.max_concurrent_exports == 2
    assert clip.export_timeout == pytest.approx(120.0)
    assert clip.include_timestamp_in_filename is True


def test_sensitivity_params_match_swift():
    strict = sensitivity_params("strict")
    assert strict.entry_inset_ratio == pytest.approx(0.10)
    assert strict.max_core_u == pytest.approx(0.28)
    assert strict.max_drift_factor == pytest.approx(0.38)
    assert strict.max_drift_ratio == pytest.approx(1.45)
    assert strict.min_drop_factor == pytest.approx(0.65)
    assert strict.min_drop_floor == pytest.approx(0.016)
    assert strict.enable_net_only_fallback is False
    assert strict.entry_proximity_factor == pytest.approx(0.30)

    balanced = sensitivity_params("balanced")
    assert balanced.entry_inset_ratio == pytest.approx(0.05)
    assert balanced.max_core_u == pytest.approx(0.34)
    assert balanced.max_drift_factor == pytest.approx(0.48)
    assert balanced.max_drift_ratio == pytest.approx(1.75)
    assert balanced.min_drop_factor == pytest.approx(0.55)
    assert balanced.min_drop_floor == pytest.approx(0.014)
    assert balanced.entry_proximity_factor == pytest.approx(0.50)

    high = sensitivity_params("highRecall")
    assert high.entry_inset_ratio == pytest.approx(-0.04)
    assert high.max_core_u == pytest.approx(0.45)
    assert high.max_drift_factor == pytest.approx(0.68)
    assert high.max_drift_ratio == pytest.approx(2.30)
    assert high.min_drop_factor == pytest.approx(0.40)
    assert high.min_drop_floor == pytest.approx(0.010)
    assert high.enable_net_only_fallback is True
    assert high.entry_proximity_factor == pytest.approx(0.80)
