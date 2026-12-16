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
REBOUND_DY = -0.008
LATERAL_EXIT_HALF_WIDTH_FACTOR = 0.9
DRIFT_EXIT_HALF_WIDTH_FACTOR = 1.5
MAX_PASS_THROUGH_WINDOW_CAP = 1.10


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
            obj for obj in objects if obj.label.lower() in self.config.object_labels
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
