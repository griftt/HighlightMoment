from __future__ import annotations

import math
from typing import Callable, Optional

from ..config import AnalysisConfig, sensitivity_params
from ..domain import (
    AnalysisEvent,
    BoundingBox,
    CalibratedEvent,
    CalibratingEvent,
    DetectedEvent,
    DetectedObject,
    GoalEvidence,
)
from ..tracking.ball_tracker import make_tracker


def _median(values: list[float]) -> float:
    ordered = sorted(values)
    mid = len(ordered) // 2
    if len(ordered) % 2 == 0:
        return (ordered[mid - 1] + ordered[mid]) / 2.0
    return ordered[mid]


class AnalysisLogicService:
    def __init__(
        self,
        config: AnalysisConfig,
        log_callback: Optional[Callable[[str], None]] = None,
    ) -> None:
        self.config = config
        self._log_callback = log_callback
        self.ball_tracker = make_tracker(config.ball_tracker)

        self.is_calibrated = False
        self._calibration_buffer: list[BoundingBox] = []
        self._target_box: Optional[BoundingBox] = None
        self._target_zone: Optional[BoundingBox] = None
        self._proximity_zone: Optional[BoundingBox] = None
        self._below_target_zone: Optional[BoundingBox] = None
        self._pending_recalibration_box: Optional[BoundingBox] = None
        self.needs_followup_rim_check = False

        self._dense_sampling_until = -10.0
        self._current_timestamp = 0.0
        self._last_rim_entry_time = -10.0
        self._last_rim_entry_pos: Optional[tuple[float, float]] = None
        self._highest_rim_entry_y: Optional[float] = None
        self._min_rim_entry_normalized_offset = 1.0
        self._last_event_time = -10.0
        self._net_plunge_streak = 0
        self._net_plunge_start_y = 0.0
        self._pending_goal = None
        self.last_missed_evidence: Optional[GoalEvidence] = None
        self.last_missed_at: Optional[float] = None

        preset = config.initial_calibrated_box
        if preset is not None and preset.width > 0.005 and preset.height > 0.005:
            self._update_zones(preset)
            self.is_calibrated = True
            self.needs_followup_rim_check = True

    @property
    def locked_rim_box(self) -> Optional[BoundingBox]:
        return self._target_box

    @property
    def should_use_dense_sampling(self) -> bool:
        return self._current_timestamp <= self._dense_sampling_until

    def _log(self, message: str) -> None:
        if self.config.debug_mode and self._log_callback is not None:
            self._log_callback(message)

    def process_frame(
        self,
        objects: list[DetectedObject],
        timestamp: float,
    ) -> Optional[AnalysisEvent]:
        self._current_timestamp = timestamp
        if not self.is_calibrated:
            return self._process_calibration(objects)
        return self._process_event_detection(objects, timestamp)

    def _process_calibration(self, objects: list[DetectedObject]) -> Optional[AnalysisEvent]:
        targets = [
            obj for obj in objects if obj.label.lower() in self.config.target_labels
        ]
        if targets:
            best = max(targets, key=lambda obj: obj.confidence)
            self._calibration_buffer.append(best.bbox)
            if len(self._calibration_buffer) < self.config.calibration_frames:
                return CalibratingEvent(
                    current=len(self._calibration_buffer),
                    target=self.config.calibration_frames,
                )
        if len(self._calibration_buffer) >= self.config.calibration_frames:
            self._finalize_calibration()
            return CalibratedEvent(box=self._target_box or BoundingBox(0.0, 0.0, 0.0, 0.0))
        return None

    def _finalize_calibration(self) -> None:
        boxes = self._calibration_buffer
        locked = BoundingBox(
            x=_median([b.x for b in boxes]),
            y=_median([b.y for b in boxes]),
            width=_median([b.width for b in boxes]),
            height=_median([b.height for b in boxes]),
        )
        self._update_zones(locked)
        self.is_calibrated = True
        self._calibration_buffer.clear()

    def _update_zones(self, locked_box: BoundingBox) -> None:
        params = sensitivity_params(self.config.sensitivity)
        self._target_box = locked_box
        entry_horizontal_inset = locked_box.width * params.entry_inset_ratio
        entry_above_height = max(self.config.target_zone_height, locked_box.height * 2.0)
        self._target_zone = BoundingBox(
            x=locked_box.min_x + entry_horizontal_inset,
            y=locked_box.min_y - entry_above_height,
            width=max(
                locked_box.width - entry_horizontal_inset * 2.0,
                locked_box.width * 0.5,
            ),
            height=entry_above_height + locked_box.height * 1.06,
        )
        proximity_margin = locked_box.width * params.entry_proximity_factor
        self._proximity_zone = BoundingBox(
            x=locked_box.min_x - proximity_margin,
            y=locked_box.min_y - entry_above_height,
            width=locked_box.width + proximity_margin * 2.0,
            height=entry_above_height + locked_box.height * 2.0,
        )
        net_horizontal_margin = locked_box.width * 0.28
        net_height = max(self.config.target_zone_below_height, locked_box.height * 3.5)
        self._below_target_zone = BoundingBox(
            x=locked_box.min_x - net_horizontal_margin,
            y=locked_box.max_y + locked_box.height * 0.10,
            width=locked_box.width + net_horizontal_margin * 2.0,
            height=net_height,
        )

    def check_periodic_rim_recalibration(
        self,
        objects: list[DetectedObject],
        timestamp: float,
    ) -> None:
        if not self.is_calibrated or self._target_box is None:
            return
        current_rim = self._target_box
        min_conf = max(self.config.inference_config.confidence_threshold, 0.40)
        targets = [
            obj
            for obj in objects
            if obj.label.lower() in self.config.target_labels
            and obj.confidence >= min_conf
        ]
        if not targets:
            self._pending_recalibration_box = None
            self.needs_followup_rim_check = False
            return
        best = max(targets, key=lambda obj: obj.confidence)
        candidate = best.bbox
        shift = math.hypot(
            candidate.center_x - current_rim.center_x,
            candidate.center_y - current_rim.center_y,
        )
        if not (0.008 <= shift <= 0.20):
            self._pending_recalibration_box = None
            self.needs_followup_rim_check = False
            return
        pending = self._pending_recalibration_box
        if pending is not None:
            diff_from_pending = math.hypot(
                candidate.center_x - pending.center_x,
                candidate.center_y - pending.center_y,
            )
            if diff_from_pending <= 0.015:
                smoothed = BoundingBox(
                    x=current_rim.x * 0.25 + candidate.x * 0.75,
                    y=current_rim.y * 0.25 + candidate.y * 0.75,
                    width=current_rim.width * 0.25 + candidate.width * 0.75,
                    height=current_rim.height * 0.25 + candidate.height * 0.75,
                )
                self._update_zones(smoothed)
                self._pending_recalibration_box = None
                self.needs_followup_rim_check = False
                self._log(
                    f"检测到机位轻微偏移，已自动微调篮筐位置 -> "
                    f"({smoothed.center_x:.3f}, {smoothed.center_y:.3f})"
                )
            else:
                self._pending_recalibration_box = candidate
                self.needs_followup_rim_check = True
        else:
            self._pending_recalibration_box = candidate
            self.needs_followup_rim_check = True

    def _process_event_detection(
        self,
        objects: list[DetectedObject],
        timestamp: float,
    ) -> Optional[AnalysisEvent]:
        return None

    def flush_pending_goal(self, timestamp: float) -> Optional[DetectedEvent]:
        return None
