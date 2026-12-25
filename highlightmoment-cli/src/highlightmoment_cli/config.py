from __future__ import annotations

from dataclasses import dataclass, field
from typing import Optional

from .domain import BoundingBox


@dataclass(frozen=True)
class SensitivityParams:
    entry_inset_ratio: float
    max_core_u: float
    max_drift_factor: float
    max_drift_ratio: float
    min_drop_factor: float
    min_drop_floor: float
    enable_net_only_fallback: bool
    entry_proximity_factor: float


_PARAMS = {
    "strict": SensitivityParams(0.10, 0.28, 0.38, 1.45, 0.65, 0.016, False, 0.30),
    "balanced": SensitivityParams(0.05, 0.34, 0.48, 1.75, 0.55, 0.014, False, 0.50),
    "highRecall": SensitivityParams(-0.04, 0.45, 0.68, 2.30, 0.40, 0.010, True, 0.80),
}


def sensitivity_params(mode: str) -> SensitivityParams:
    if mode not in _PARAMS:
        raise ValueError(f"unknown sensitivity: {mode}")
    return _PARAMS[mode]


@dataclass
class InferenceConfig:
    confidence_threshold: float = 0.15
    nms_threshold: float = 0.45
    max_detections: int = 100
    label_filter: Optional[set[str]] = None


@dataclass
class AnalysisConfig:
    inference_config: InferenceConfig = field(default_factory=InferenceConfig)
    frame_skip: int = 3
    calibration_frames: int = 30
    start_time: Optional[float] = None
    end_time: Optional[float] = None
    event_window: float = 2.5
    event_cooldown: float = 2.5
    target_zone_height: float = 0.06
    target_zone_below_height: float = 0.08
    camera_mode: str = "fixed"
    sensitivity: str = "highRecall"
    ball_tracker: str = "ocSort"
    periodic_recalibration_interval: Optional[float] = 60.0
    rotate180: bool = False
    initial_calibrated_box: Optional[BoundingBox] = None
    starting_event_index: int = 0
    emit_ambiguous_goals: bool = False
    enable_locked_rim_roi: bool = False
    net_motion_verification: bool = False
    net_motion_threshold: float = 0.012
    net_motion_confirm_threshold: float = 0.02
    target_labels: set[str] = field(
        default_factory=lambda: {"rim", "1", "basket", "class_1"}
    )
    hoop_fallback_labels: set[str] = field(
        default_factory=lambda: {"hoop", "3", "class_3"}
    )
    object_labels: set[str] = field(
        default_factory=lambda: {"ball", "0", "basketball", "sport ball", "class_0"}
    )
    debug_mode: bool = False


@dataclass(frozen=True)
class ClipConfig:
    lead_time: float = 4.0
    trail_time: float = 2.0
    max_concurrent_exports: int = 2
    export_timeout: float = 120.0
    include_timestamp_in_filename: bool = True
    rotate180: bool = False
