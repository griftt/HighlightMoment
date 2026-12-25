from __future__ import annotations

import math
from dataclasses import dataclass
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
    GoalStage2Outcome,
    GoalVerdict,
)
from ..tracking.ball_tracker import BallTrackState, make_tracker

AMBIGUOUS_BALL_LOSS_GRACE = 1.35
STRONG_EVIDENCE_FRAMES = 3
MIN_CONFIRMED_BELOW_ZONE_FRAMES = 2
MIN_NET_TO_RIM_BALL_WIDTH_RATIO = 0.5
RIM_AS_BALL_IOU = 0.5
REBOUND_DY = -0.008
LATERAL_EXIT_HALF_WIDTH_FACTOR = 0.9
DRIFT_EXIT_HALF_WIDTH_FACTOR = 1.5
MAX_PASS_THROUGH_WINDOW_CAP = 1.10

RIM_FALLBACK_MISS_THRESHOLD = 3
DYNAMIC_SNAP_AFTER_MISSES = 4
DYNAMIC_JUMP_THRESHOLD = 0.12
DYNAMIC_JUMP_CONFIRM_RADIUS = 0.06
DYNAMIC_JUMP_PENDING_EXPIRY = 0.60
DYNAMIC_HOOP_EMA_ALPHA = 0.35
DYNAMIC_RIM_EMA_ALPHA = 0.30


def estimate_rim_box(hoop_box: BoundingBox) -> BoundingBox:
    """Estimate iron rim box from a 4-class hoop (rim + net) box.

    Matches VideoAnalysisSDK AnalysisLogicService.estimateRimBox(fromHoop:):
    rim_w/hoop_w=1.000, rim_h/hoop_h p50=0.360, top offset=0.021.
    """
    return BoundingBox(
        x=hoop_box.x,
        y=hoop_box.y + hoop_box.height * 0.02,
        width=hoop_box.width,
        height=max(0.005, hoop_box.height * 0.36),
    )


@dataclass
class PendingGoal:
    entry_time: float
    entry_position: tuple[float, float]
    highest_y: float
    min_core_u: float
    last_ball_time: float
    last_above_rim_time: float
    below_zone_frames: int = 0
    moving_up_streak: int = 0
    lateral_exit_streak: int = 0
    drift_streak: int = 0
    max_drop: float = 0.0
    max_drift: float = 0.0
    max_rim_ball_width_ratio: float = 0.0
    max_net_ball_width_ratio: float = 0.0
    last_confidence: float = 0.0


def _rim_plane_crossing_x(
    from_pt: tuple[float, float],
    to_pt: tuple[float, float],
    rim_y: float,
    min_x: float,
    max_x: float,
) -> Optional[float]:
    if not (from_pt[1] <= rim_y and to_pt[1] > rim_y):
        return None
    dy = to_pt[1] - from_pt[1]
    if dy <= 1e-5:
        return None
    ratio = (rim_y - from_pt[1]) / dy
    cross_x = from_pt[0] + (to_pt[0] - from_pt[0]) * ratio
    if min_x <= cross_x <= max_x:
        return cross_x
    return None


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
        self._calibration_hoop_buffer: list[BoundingBox] = []
        self._target_box: Optional[BoundingBox] = None
        self._target_zone: Optional[BoundingBox] = None
        self._proximity_zone: Optional[BoundingBox] = None
        self._below_target_zone: Optional[BoundingBox] = None
        self._pending_recalibration_box: Optional[BoundingBox] = None
        self._pending_recalibration_hoop_box: Optional[BoundingBox] = None
        self.needs_followup_rim_check = False

        self._target_labels = {label.lower() for label in config.target_labels}
        self._hoop_fallback_labels = {
            label.lower() for label in config.hoop_fallback_labels
        }
        self._object_labels = {label.lower() for label in config.object_labels}
        self._current_hoop_box: Optional[BoundingBox] = None
        self._consecutive_hoop_misses = 0
        self._consecutive_total_misses = 0
        self._pending_jump_box: Optional[BoundingBox] = None
        self._pending_jump_timestamp = -10.0
        self.last_rim_source: str = "none"
        self.did_snap_dynamic_rim: bool = False

        self._dense_sampling_until = -10.0
        self._current_timestamp = 0.0
        self._last_rim_entry_time = -10.0
        self._last_rim_entry_pos: Optional[tuple[float, float]] = None
        self._highest_rim_entry_y: Optional[float] = None
        self._min_rim_entry_normalized_offset = 1.0
        self._last_event_time = -10.0
        self._net_plunge_streak = 0
        self._net_plunge_start_y = 0.0
        self._pending_goal: Optional[PendingGoal] = None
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
    def current_below_target_zone(self) -> Optional[BoundingBox]:
        return self._below_target_zone

    @staticmethod
    def estimate_rim_box(hoop_box: BoundingBox) -> BoundingBox:
        return estimate_rim_box(hoop_box)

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
        required_samples = (
            min(self.config.calibration_frames, 3)
            if self.config.camera_mode == "dynamic"
            else self.config.calibration_frames
        )
        hoop_min_conf = max(self.config.inference_config.confidence_threshold, 0.25)
        rim_min_conf = max(
            self.config.inference_config.confidence_threshold,
            0.20 if self.config.camera_mode == "dynamic" else 0.0,
        )

        hoops = [
            obj
            for obj in objects
            if obj.label.lower() in self._hoop_fallback_labels
            and obj.confidence >= hoop_min_conf
        ]
        if hoops:
            best_hoop = max(hoops, key=lambda obj: obj.confidence)
            self._calibration_hoop_buffer.append(best_hoop.bbox)
            self._calibration_buffer.append(estimate_rim_box(best_hoop.bbox))
            self.last_rim_source = "hoop"
        else:
            rims = [
                obj
                for obj in objects
                if obj.label.lower() in self._target_labels
                and obj.confidence >= rim_min_conf
            ]
            if not rims:
                return None
            best_rim = max(rims, key=lambda obj: obj.confidence)
            self._calibration_buffer.append(best_rim.bbox)
            self.last_rim_source = "rimFallback"

        if len(self._calibration_buffer) < required_samples:
            return CalibratingEvent(
                current=len(self._calibration_buffer),
                target=required_samples,
            )
        self._finalize_calibration()
        return CalibratedEvent(box=self._target_box or BoundingBox(0.0, 0.0, 0.0, 0.0))

    def _finalize_calibration(self) -> None:
        if (
            self._calibration_hoop_buffer
            and len(self._calibration_hoop_buffer) * 2 >= len(self._calibration_buffer)
        ):
            hoops = self._calibration_hoop_buffer
            med_hoop = BoundingBox(
                x=_median([b.x for b in hoops]),
                y=_median([b.y for b in hoops]),
                width=_median([b.width for b in hoops]),
                height=_median([b.height for b in hoops]),
            )
            self._update_zones_for_hoop(med_hoop)
            self.last_rim_source = "hoop"
        else:
            boxes = self._calibration_buffer
            locked = BoundingBox(
                x=_median([b.x for b in boxes]),
                y=_median([b.y for b in boxes]),
                width=_median([b.width for b in boxes]),
                height=_median([b.height for b in boxes]),
            )
            self._update_zones(locked)
            self.last_rim_source = "rimFallback"
        self.is_calibrated = True
        self._calibration_buffer.clear()
        self._calibration_hoop_buffer.clear()

    def _update_zones(self, locked_box: BoundingBox) -> None:
        self._current_hoop_box = None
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

    def _update_zones_for_hoop(self, hoop_box: BoundingBox) -> None:
        self._current_hoop_box = hoop_box
        rim_box = estimate_rim_box(hoop_box)
        params = sensitivity_params(self.config.sensitivity)
        self._target_box = rim_box
        entry_horizontal_inset = rim_box.width * params.entry_inset_ratio
        entry_above_height = max(self.config.target_zone_height, rim_box.height * 2.0)
        self._target_zone = BoundingBox(
            x=rim_box.min_x + entry_horizontal_inset,
            y=rim_box.min_y - entry_above_height,
            width=max(
                rim_box.width - entry_horizontal_inset * 2.0,
                rim_box.width * 0.5,
            ),
            height=entry_above_height + rim_box.height * 1.06,
        )
        proximity_margin = rim_box.width * params.entry_proximity_factor
        self._proximity_zone = BoundingBox(
            x=rim_box.min_x - proximity_margin,
            y=rim_box.min_y - entry_above_height,
            width=rim_box.width + proximity_margin * 2.0,
            height=entry_above_height + rim_box.height * 2.0,
        )
        net_horizontal_margin = hoop_box.width * 0.28
        net_top = rim_box.max_y + rim_box.height * 0.05
        net_bottom = hoop_box.max_y + hoop_box.height * 0.35
        net_height = max(self.config.target_zone_below_height, net_bottom - net_top)
        self._below_target_zone = BoundingBox(
            x=hoop_box.min_x - net_horizontal_margin,
            y=net_top,
            width=hoop_box.width + net_horizontal_margin * 2.0,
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
        hoops = [
            obj
            for obj in objects
            if obj.label.lower() in self._hoop_fallback_labels
            and obj.confidence >= min_conf
        ]
        candidate_hoop: Optional[BoundingBox] = None
        if hoops:
            best_hoop = max(hoops, key=lambda obj: obj.confidence)
            candidate_hoop = best_hoop.bbox
            candidate = estimate_rim_box(best_hoop.bbox)
        else:
            targets = [
                obj
                for obj in objects
                if obj.label.lower() in self._target_labels
                and obj.confidence >= min_conf
            ]
            if not targets:
                self._pending_recalibration_box = None
                self._pending_recalibration_hoop_box = None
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
            self._pending_recalibration_hoop_box = None
            self.needs_followup_rim_check = False
            return
        pending = self._pending_recalibration_box
        if pending is not None:
            diff_from_pending = math.hypot(
                candidate.center_x - pending.center_x,
                candidate.center_y - pending.center_y,
            )
            if diff_from_pending <= 0.015:
                new_hoop = candidate_hoop or self._pending_recalibration_hoop_box
                if new_hoop is not None:
                    base_hoop = self._current_hoop_box or new_hoop
                    smoothed_hoop = BoundingBox(
                        x=base_hoop.x * 0.25 + new_hoop.x * 0.75,
                        y=base_hoop.y * 0.25 + new_hoop.y * 0.75,
                        width=base_hoop.width * 0.25 + new_hoop.width * 0.75,
                        height=base_hoop.height * 0.25 + new_hoop.height * 0.75,
                    )
                    self._update_zones_for_hoop(smoothed_hoop)
                    self.last_rim_source = "hoop"
                    self._log(
                        f"检测到机位轻微偏移(hoop)，已自动微调篮筐位置 -> "
                        f"({self._target_box.center_x:.3f}, {self._target_box.center_y:.3f})"
                    )
                else:
                    smoothed = BoundingBox(
                        x=current_rim.x * 0.25 + candidate.x * 0.75,
                        y=current_rim.y * 0.25 + candidate.y * 0.75,
                        width=current_rim.width * 0.25 + candidate.width * 0.75,
                        height=current_rim.height * 0.25 + candidate.height * 0.75,
                    )
                    self._update_zones(smoothed)
                    self.last_rim_source = "rimFallback"
                    self._log(
                        f"检测到机位轻微偏移(rim兜底)，已自动微调篮筐位置 -> "
                        f"({smoothed.center_x:.3f}, {smoothed.center_y:.3f})"
                    )
                self._pending_recalibration_box = None
                self._pending_recalibration_hoop_box = None
                self.needs_followup_rim_check = False
            else:
                self._pending_recalibration_box = candidate
                self._pending_recalibration_hoop_box = candidate_hoop
                self.needs_followup_rim_check = True
        else:
            self._pending_recalibration_box = candidate
            self._pending_recalibration_hoop_box = candidate_hoop
            self.needs_followup_rim_check = True

    def _update_dynamic_rim(
        self,
        objects: list[DetectedObject],
        timestamp: float,
    ) -> None:
        self.did_snap_dynamic_rim = False
        if not self.is_calibrated or self._target_box is None:
            return
        current_rim = self._target_box

        if (
            self._pending_jump_box is not None
            and timestamp - self._pending_jump_timestamp > DYNAMIC_JUMP_PENDING_EXPIRY
        ):
            self._pending_jump_box = None

        hoop_min_conf = max(self.config.inference_config.confidence_threshold, 0.25)
        hoops = [
            obj
            for obj in objects
            if obj.label.lower() in self._hoop_fallback_labels
            and obj.confidence >= hoop_min_conf
        ]
        best_hoop = self._select_best_dynamic_candidate(
            hoops, current_rim, estimate_rim_box
        )
        if best_hoop is not None:
            was_lost_long = self._consecutive_total_misses >= DYNAMIC_SNAP_AFTER_MISSES
            self._consecutive_hoop_misses = 0
            self._consecutive_total_misses = 0
            self._apply_dynamic_hoop_candidate(
                best_hoop.bbox, timestamp=timestamp, was_lost_long=was_lost_long
            )
            return

        self._consecutive_hoop_misses += 1

        if self._consecutive_hoop_misses >= RIM_FALLBACK_MISS_THRESHOLD:
            rim_min_conf = max(self.config.inference_config.confidence_threshold, 0.20)
            rims = [
                obj
                for obj in objects
                if obj.label.lower() in self._target_labels
                and obj.confidence >= rim_min_conf
            ]
            best_rim = self._select_best_dynamic_candidate(
                rims, current_rim, lambda box: box
            )
            if best_rim is not None:
                was_lost_long = (
                    self._consecutive_total_misses >= DYNAMIC_SNAP_AFTER_MISSES
                )
                self._consecutive_total_misses = 0
                self._apply_dynamic_rim_fallback_candidate(
                    best_rim.bbox, timestamp=timestamp, was_lost_long=was_lost_long
                )
                return

        self._consecutive_total_misses += 1
        self._pending_jump_box = None

    def _select_best_dynamic_candidate(
        self,
        candidates: list[DetectedObject],
        current_rim: BoundingBox,
        box_transform: Callable[[BoundingBox], BoundingBox],
    ) -> Optional[DetectedObject]:
        if not candidates:
            return None
        if len(candidates) == 1:
            return candidates[0]
        near = [
            obj
            for obj in candidates
            if math.hypot(
                box_transform(obj.bbox).center_x - current_rim.center_x,
                box_transform(obj.bbox).center_y - current_rim.center_y,
            )
            < DYNAMIC_JUMP_THRESHOLD
        ]
        best_overall = max(candidates, key=lambda obj: obj.confidence)
        if near:
            best_near = max(near, key=lambda obj: obj.confidence)
            if best_overall.confidence > best_near.confidence + 0.18:
                return best_overall
            return best_near
        return best_overall

    def _apply_dynamic_hoop_candidate(
        self,
        hoop_candidate: BoundingBox,
        *,
        timestamp: float,
        was_lost_long: bool,
    ) -> None:
        if self._target_box is None:
            return
        current_rim = self._target_box
        estimated_rim = estimate_rim_box(hoop_candidate)
        shift = math.hypot(
            estimated_rim.center_x - current_rim.center_x,
            estimated_rim.center_y - current_rim.center_y,
        )
        if shift < DYNAMIC_JUMP_THRESHOLD:
            alpha = DYNAMIC_HOOP_EMA_ALPHA
            base_hoop = self._current_hoop_box or hoop_candidate
            smoothed_hoop = BoundingBox(
                x=base_hoop.x * (1.0 - alpha) + hoop_candidate.x * alpha,
                y=base_hoop.y * (1.0 - alpha) + hoop_candidate.y * alpha,
                width=base_hoop.width * (1.0 - alpha) + hoop_candidate.width * alpha,
                height=base_hoop.height * (1.0 - alpha) + hoop_candidate.height * alpha,
            )
            self._update_zones_for_hoop(smoothed_hoop)
            self._pending_jump_box = None
            self.last_rim_source = "hoop"
            return

        if self._confirm_large_jump(
            estimated_rim, timestamp=timestamp, was_lost_long=was_lost_long
        ):
            self._update_zones_for_hoop(hoop_candidate)
            self.last_rim_source = "hoop"
            self._finalize_dynamic_snap(
                estimated_rim, source_label="hoop", timestamp=timestamp
            )

    def _apply_dynamic_rim_fallback_candidate(
        self,
        rim_candidate: BoundingBox,
        *,
        timestamp: float,
        was_lost_long: bool,
    ) -> None:
        if self._target_box is None:
            return
        current_rim = self._target_box
        shift = math.hypot(
            rim_candidate.center_x - current_rim.center_x,
            rim_candidate.center_y - current_rim.center_y,
        )
        if shift < DYNAMIC_JUMP_THRESHOLD:
            alpha = DYNAMIC_RIM_EMA_ALPHA
            smoothed = BoundingBox(
                x=current_rim.x * (1.0 - alpha) + rim_candidate.x * alpha,
                y=current_rim.y * (1.0 - alpha) + rim_candidate.y * alpha,
                width=current_rim.width * (1.0 - alpha) + rim_candidate.width * alpha,
                height=current_rim.height * (1.0 - alpha) + rim_candidate.height * alpha,
            )
            self._update_zones(smoothed)
            self._pending_jump_box = None
            self.last_rim_source = "rimFallback"
            return

        if self._confirm_large_jump(
            rim_candidate, timestamp=timestamp, was_lost_long=was_lost_long
        ):
            self._update_zones(rim_candidate)
            self.last_rim_source = "rimFallback"
            self._finalize_dynamic_snap(
                rim_candidate, source_label="rim兜底", timestamp=timestamp
            )

    def _confirm_large_jump(
        self,
        rim_anchor: BoundingBox,
        *,
        timestamp: float,
        was_lost_long: bool,
    ) -> bool:
        if was_lost_long:
            return True
        pending = self._pending_jump_box
        if (
            pending is not None
            and timestamp - self._pending_jump_timestamp <= DYNAMIC_JUMP_PENDING_EXPIRY
            and math.hypot(
                rim_anchor.center_x - pending.center_x,
                rim_anchor.center_y - pending.center_y,
            )
            <= DYNAMIC_JUMP_CONFIRM_RADIUS
        ):
            return True
        self._pending_jump_box = rim_anchor
        self._pending_jump_timestamp = timestamp
        return False

    def _finalize_dynamic_snap(
        self,
        rim_box: BoundingBox,
        *,
        source_label: str,
        timestamp: float,
    ) -> None:
        self._pending_jump_box = None
        self.did_snap_dynamic_rim = True
        self._reset_stage_two_state()
        self.ball_tracker.reset()
        self._log(
            f"动态机位检测到篮筐大幅移动({source_label})，已切换 -> "
            f"({rim_box.center_x:.3f}, {rim_box.center_y:.3f})"
        )

    def update_dynamic_rim_for_external_scan(
        self,
        objects: list[DetectedObject],
        timestamp: float,
    ) -> Optional[BoundingBox]:
        self._current_timestamp = timestamp
        if not self.is_calibrated:
            self._process_calibration(objects)
            return self._target_box
        self._update_dynamic_rim(objects, timestamp)
        return self._target_box

    def _process_event_detection(
        self,
        objects: list[DetectedObject],
        timestamp: float,
    ) -> Optional[AnalysisEvent]:
        if self.config.camera_mode == "dynamic":
            self._update_dynamic_rim(objects, timestamp)
        rim = self._target_box
        target_zone = self._target_zone
        proximity_zone = self._proximity_zone
        net_exit_zone = self._below_target_zone
        if (
            rim is None
            or target_zone is None
            or proximity_zone is None
            or net_exit_zone is None
        ):
            return None

        max_pass_through_window = min(self.config.event_window, MAX_PASS_THROUGH_WINDOW_CAP)

        pending = self._pending_goal
        if (
            pending is not None
            and timestamp - pending.last_ball_time >= AMBIGUOUS_BALL_LOSS_GRACE
        ):
            return self._finish_pending(pending, GoalStage2Outcome.BALL_LOST, timestamp)

        if timestamp - self._last_event_time < self.config.event_cooldown:
            return None

        detected_balls = [
            obj
            for obj in objects
            if obj.label.lower() in self.config.object_labels
            and obj.bbox.iou(rim) <= RIM_AS_BALL_IOU
        ]
        rim_center = (rim.center_x, rim.center_y)
        track_state = self.ball_tracker.update(detected_balls, timestamp, rim_center)
        if track_state is None or track_state.is_predicted:
            pending = self._pending_goal
            if (
                pending is not None
                and timestamp - pending.entry_time > max_pass_through_window
            ):
                outcome = (
                    GoalStage2Outcome.INSUFFICIENT_FRAMES
                    if pending.below_zone_frames < STRONG_EVIDENCE_FRAMES
                    else GoalStage2Outcome.INSUFFICIENT_DROP
                )
                return self._finish_pending(pending, outcome, timestamp)
            return None

        center = (track_state.box.center_x, track_state.box.center_y)
        in_net_zone = net_exit_zone.contains(center[0], center[1])
        dist_to_rim = math.hypot(center[0] - rim.center_x, center[1] - rim.center_y)
        previous_center = track_state.previous_observed_center
        is_continuous = track_state.is_continuous and previous_center is not None
        dy = center[1] - previous_center[1] if is_continuous and previous_center else 0.0
        current_u = abs(center[0] - rim.center_x) / max(rim.width, 1e-4)

        if dist_to_rim < 0.30 or (center[1] < 0.38 and dy < -0.02):
            self._dense_sampling_until = max(
                self._dense_sampling_until, timestamp + 1.5
            )

        params = sensitivity_params(self.config.sensitivity)
        entered_rim_zone = target_zone.contains(center[0], center[1])
        if track_state.previous_observed_timestamp is not None:
            observation_gap = timestamp - track_state.previous_observed_timestamp
        else:
            observation_gap = float("inf")
        gap_cross_allowed = (
            not is_continuous
            and previous_center is not None
            and 0 < observation_gap <= 1.2
        )
        under_rim_opening = target_zone.min_x <= center[0] <= target_zone.max_x
        below_rim_descending = center[1] > rim.max_y and dy > 0
        pending = self._pending_goal
        in_proximity_zone = (
            proximity_zone.contains(center[0], center[1])
            and (center[1] <= rim.max_y or not under_rim_opening)
            and not (pending is not None and below_rim_descending)
        )
        rim_cross_x: Optional[float] = None
        if (
            (is_continuous or gap_cross_allowed)
            and previous_center is not None
            and center[1] <= net_exit_zone.max_y
        ):
            rim_cross_x = _rim_plane_crossing_x(
                previous_center,
                center,
                rim.center_y,
                target_zone.min_x,
                target_zone.max_x,
            )
        crossed_rim_plane = rim_cross_x is not None
        rising_into_underside = (
            is_continuous
            and previous_center is not None
            and under_rim_opening
            and previous_center[1] > rim.center_y
            and center[1] > rim.center_y
            and dy < REBOUND_DY
        )

        if (
            entered_rim_zone or crossed_rim_plane or in_proximity_zone
        ) and not rising_into_underside:
            if entered_rim_zone:
                stage1_u = current_u
            elif rim_cross_x is not None:
                stage1_u = abs(rim_cross_x - rim.center_x) / max(rim.width, 1e-4)
            else:
                stage1_u = current_u
            is_new_pending = (
                timestamp - self._last_rim_entry_time > max_pass_through_window
                or self._pending_goal is None
            )
            if is_new_pending:
                self._min_rim_entry_normalized_offset = stage1_u
                self._highest_rim_entry_y = center[1]
                self._pending_goal = PendingGoal(
                    entry_time=timestamp,
                    entry_position=center,
                    highest_y=center[1],
                    min_core_u=stage1_u,
                    last_ball_time=timestamp,
                    last_above_rim_time=timestamp,
                    last_confidence=track_state.confidence,
                )
            else:
                self._min_rim_entry_normalized_offset = min(
                    self._min_rim_entry_normalized_offset, stage1_u
                )
                self._highest_rim_entry_y = min(
                    self._highest_rim_entry_y
                    if self._highest_rim_entry_y is not None
                    else center[1],
                    center[1],
                )
                pending = self._pending_goal
                if pending is not None:
                    pending.min_core_u = min(pending.min_core_u, stage1_u)
                    pending.highest_y = min(pending.highest_y, center[1])
                    pending.last_ball_time = timestamp
                    if center[1] <= rim.max_y + rim.height * 0.5:
                        pending.last_above_rim_time = timestamp
            if is_new_pending or center[1] <= rim.max_y + rim.height * 0.5:
                self._last_rim_entry_time = timestamp
                self._last_rim_entry_pos = center
            self._dense_sampling_until = max(self._dense_sampling_until, timestamp + 1.2)

        pending = self._pending_goal
        if (
            pending is not None
            and not in_net_zone
            and timestamp - pending.entry_time > max_pass_through_window
        ):
            outcome = (
                GoalStage2Outcome.INSUFFICIENT_FRAMES
                if pending.below_zone_frames < STRONG_EVIDENCE_FRAMES
                else GoalStage2Outcome.INSUFFICIENT_DROP
            )
            return self._finish_pending(pending, outcome, timestamp)

        if pending is not None:
            pending.last_ball_time = timestamp
            near_rim_area = (
                entered_rim_zone or in_proximity_zone or crossed_rim_plane
            )
            if (
                near_rim_area
                and center[1] <= rim.max_y + rim.height * 0.5
            ):
                pending.last_above_rim_time = timestamp
            moved_up_from_previous = (
                previous_center is not None
                and 0 < observation_gap < 0.5
                and (center[1] - previous_center[1]) < -0.003
            )
            not_moving_up_in_net = (
                not is_continuous or dy >= -0.003
            ) and not moved_up_from_previous
            if in_net_zone and not_moving_up_in_net:
                pending.below_zone_frames += 1
            ball_width_ratio = track_state.box.width / max(rim.width, 1e-4)
            if center[1] <= rim.max_y:
                pending.max_rim_ball_width_ratio = max(
                    pending.max_rim_ball_width_ratio, ball_width_ratio
                )
            if in_net_zone:
                pending.max_net_ball_width_ratio = max(
                    pending.max_net_ball_width_ratio, ball_width_ratio
                )
            if (
                is_continuous
                and dy < REBOUND_DY
                and abs(center[0] - rim.center_x) <= rim.width * 1.5
            ):
                pending.moving_up_streak += 1
            else:
                pending.moving_up_streak = 0
            if (
                abs(center[0] - rim.center_x)
                > rim.width * LATERAL_EXIT_HALF_WIDTH_FACTOR
            ):
                pending.lateral_exit_streak += 1
            else:
                pending.lateral_exit_streak = 0
            drift = abs(center[0] - pending.entry_position[0])
            if (
                drift > rim.width * params.max_drift_factor
                and abs(center[0] - rim.center_x)
                > rim.width * DRIFT_EXIT_HALF_WIDTH_FACTOR
            ):
                pending.drift_streak += 1
            else:
                pending.drift_streak = 0
            pending.max_drift = max(pending.max_drift, drift)
            pending.max_drop = max(pending.max_drop, center[1] - pending.highest_y)
            pending.last_confidence = track_state.confidence
            if pending.moving_up_streak >= STRONG_EVIDENCE_FRAMES:
                self._record_miss(pending, GoalStage2Outcome.REBOUND, timestamp)
                self._reset_stage_two_state()
                return None
            if pending.lateral_exit_streak >= STRONG_EVIDENCE_FRAMES:
                self._record_miss(pending, GoalStage2Outcome.LATERAL_EXIT, timestamp)
                self._reset_stage_two_state()
                return None
            if pending.drift_streak >= STRONG_EVIDENCE_FRAMES:
                self._record_miss(pending, GoalStage2Outcome.DRIFT_EXCEEDED, timestamp)
                self._reset_stage_two_state()
                return None

        goal_triggered = self._stage_two_confirm(
            track_state, center, rim, in_net_zone, dy, is_continuous, params,
            max_pass_through_window, timestamp,
        )
        if not goal_triggered and params.enable_net_only_fallback:
            goal_triggered = self._high_recall_fallback(
                center, rim, current_u, dy, is_continuous, previous_center
            )
        if goal_triggered:
            self._last_event_time = timestamp
            pending = self._pending_goal
            evidence = GoalEvidence(
                stage1_passed=pending is not None,
                entry_offset=(
                    self._min_rim_entry_normalized_offset
                    if pending is not None
                    else None
                ),
                stage2_outcome=GoalStage2Outcome.CONFIRMED,
                below_zone_frames=(
                    pending.below_zone_frames if pending is not None else None
                ),
                drop_distance=pending.max_drop if pending is not None else None,
                horizontal_drift=pending.max_drift if pending is not None else None,
            )
            self._reset_stage_two_state()
            return DetectedEvent(
                timestamp=timestamp,
                verdict=GoalVerdict.MADE,
                evidence=evidence,
                confidence=track_state.confidence,
            )
        return None

    def _stage_two_confirm(
        self,
        track_state: BallTrackState,
        center: tuple[float, float],
        rim: BoundingBox,
        in_net_zone: bool,
        dy: float,
        is_continuous: bool,
        params,
        max_pass_through_window: float,
        timestamp: float,
    ) -> bool:
        entry_pos = self._last_rim_entry_pos
        if not (
            in_net_zone
            and entry_pos is not None
            and 0.02 <= timestamp - self._last_rim_entry_time <= max_pass_through_window
        ):
            return False
        top_entry_y = (
            self._highest_rim_entry_y
            if self._highest_rim_entry_y is not None
            else entry_pos[1]
        )
        net_drop_y = center[1] - top_entry_y
        horizontal_drift = abs(center[0] - entry_pos[0])
        step_drop_y = max(center[1] - entry_pos[1], net_drop_y * 0.5, 1e-4)
        drift_ratio = horizontal_drift / step_drop_y
        min_required_drop = max(
            rim.height * params.min_drop_factor, params.min_drop_floor
        )
        max_allowed_drift = rim.width * params.max_drift_factor
        min_core_u = self._min_rim_entry_normalized_offset
        valid_drop = net_drop_y >= min_required_drop
        valid_drift = horizontal_drift <= max_allowed_drift
        valid_drift_ratio = drift_ratio <= params.max_drift_ratio
        passed_through_core = min_core_u <= params.max_core_u
        not_moving_up = (not is_continuous) or dy >= -0.003
        pending = self._pending_goal
        has_enough_net_frames = (
            pending is not None
            and pending.below_zone_frames >= MIN_CONFIRMED_BELOW_ZONE_FRAMES
        )
        rim_ball_width_ratio = (
            pending.max_rim_ball_width_ratio if pending is not None else 0.0
        )
        net_ball_width_ratio = (
            pending.max_net_ball_width_ratio if pending is not None else 0.0
        )
        has_rim_scale_ball = (
            rim_ball_width_ratio <= 0
            or net_ball_width_ratio
            >= rim_ball_width_ratio * MIN_NET_TO_RIM_BALL_WIDTH_RATIO
        )
        centered_in_opening = abs(center[0] - rim.center_x) <= rim.width * 0.5
        return all(
            (
                valid_drop,
                valid_drift,
                valid_drift_ratio,
                passed_through_core,
                not_moving_up,
                has_enough_net_frames,
                has_rim_scale_ball,
                centered_in_opening,
            )
        )

    def _high_recall_fallback(
        self,
        center: tuple[float, float],
        rim: BoundingBox,
        current_u: float,
        dy: float,
        is_continuous: bool,
        previous_center: Optional[tuple[float, float]],
    ) -> bool:
        if (
            current_u <= 0.26
            and rim.max_y <= center[1] <= rim.max_y + rim.height * 2.8
            and is_continuous
            and dy >= 0.006
            and previous_center is not None
        ):
            if self._net_plunge_streak == 0:
                self._net_plunge_start_y = previous_center[1]
                self._net_plunge_streak = 1
            else:
                self._net_plunge_streak += 1
            if (
                self._net_plunge_streak >= STRONG_EVIDENCE_FRAMES
                and center[1] - self._net_plunge_start_y >= rim.height * 1.3
            ):
                return True
        else:
            self._net_plunge_streak = 0
        return False

    def _finish_pending(
        self,
        pending: PendingGoal,
        outcome: GoalStage2Outcome,
        now: float,
    ) -> Optional[DetectedEvent]:
        self._reset_stage_two_state()
        allowed = {
            GoalStage2Outcome.INSUFFICIENT_FRAMES,
            GoalStage2Outcome.BALL_LOST,
            GoalStage2Outcome.INSUFFICIENT_DROP,
            GoalStage2Outcome.TRACK_BROKEN,
        }
        if outcome not in allowed:
            return None
        if not (
            self.config.emit_ambiguous_goals or self.config.net_motion_verification
        ):
            self._record_miss(pending, outcome, now)
            return None
        self._last_event_time = now
        evidence = GoalEvidence(
            stage1_passed=True,
            entry_offset=pending.min_core_u,
            stage2_outcome=outcome,
            below_zone_frames=pending.below_zone_frames,
            drop_distance=pending.max_drop,
            horizontal_drift=pending.max_drift,
        )
        return DetectedEvent(
            timestamp=max(pending.entry_time, pending.last_above_rim_time),
            verdict=GoalVerdict.AMBIGUOUS,
            evidence=evidence,
            confidence=pending.last_confidence,
        )

    def _record_miss(
        self,
        pending: PendingGoal,
        outcome: GoalStage2Outcome,
        at: float,
    ) -> None:
        self.last_missed_evidence = GoalEvidence(
            stage1_passed=True,
            entry_offset=pending.min_core_u,
            stage2_outcome=outcome,
            below_zone_frames=pending.below_zone_frames,
            drop_distance=pending.max_drop,
            horizontal_drift=pending.max_drift,
        )
        self.last_missed_at = at

    def _reset_stage_two_state(self) -> None:
        self._pending_goal = None
        self._last_rim_entry_time = -10.0
        self._last_rim_entry_pos = None
        self._highest_rim_entry_y = None
        self._min_rim_entry_normalized_offset = 1.0
        self._net_plunge_streak = 0

    def flush_pending_goal(self, timestamp: float) -> Optional[DetectedEvent]:
        pending = self._pending_goal
        if pending is None:
            return None
        outcome = (
            GoalStage2Outcome.INSUFFICIENT_FRAMES
            if pending.below_zone_frames < STRONG_EVIDENCE_FRAMES
            else GoalStage2Outcome.INSUFFICIENT_DROP
        )
        return self._finish_pending(pending, outcome, timestamp)
