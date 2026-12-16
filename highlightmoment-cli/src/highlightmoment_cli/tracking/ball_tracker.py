from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Iterable, Optional

from ..domain import BoundingBox, DetectedObject
from .kalman import BallKalmanFilter


@dataclass(frozen=True)
class BallTrackState:
    box: BoundingBox
    confidence: float
    track_id: int
    is_predicted: bool
    is_continuous: bool
    previous_observed_center: Optional[tuple[float, float]]
    previous_observed_timestamp: Optional[float]


@dataclass
class BallObservation:
    box: BoundingBox
    confidence: float

    @property
    def center(self) -> tuple[float, float]:
        return (self.box.center_x, self.box.center_y)

    @classmethod
    def from_detected(cls, detected: DetectedObject) -> "BallObservation":
        return cls(box=detected.bbox, confidence=detected.confidence)


@dataclass
class BallTrack:
    id: int
    filter: BallKalmanFilter
    last_box: BoundingBox
    last_confidence: float
    last_observed_center: tuple[float, float]
    last_observed_timestamp: float
    missed_frames: int = 0
    hits: int = 1
    matched_this_update: bool = False

    def predicted_box(self) -> BoundingBox:
        cx, cy = self.filter.center
        return BoundingBox(
            x=cx - self.last_box.width * 0.5,
            y=cy - self.last_box.height * 0.5,
            width=self.last_box.width,
            height=self.last_box.height,
        )

    def movement_gate(self, timestamp: float) -> float:
        vx, vy = self.filter.velocity
        speed = math.hypot(vx, vy)
        dt = max(0.01, timestamp - self.last_observed_timestamp)
        return min(0.18, max(0.10, speed * dt * 1.5 + 0.04))


@dataclass(frozen=True)
class _Candidate:
    track_id: int
    box: BoundingBox
    predicted_center: tuple[float, float]
    gate: float
    velocity: tuple[float, float]


def _greedy_match(
    detections: dict[int, BallObservation],
    candidates: list[_Candidate],
    min_iou: float,
    direction_bonus: float = 0.0,
) -> list[tuple[int, int]]:
    pairs: list[tuple[float, int, int]] = []
    ordered_candidates = sorted(candidates, key=lambda c: c.track_id)
    for det_index in sorted(detections):
        observation = detections[det_index]
        for candidate in ordered_candidates:
            iou = observation.box.iou(candidate.box)
            dx = observation.center[0] - candidate.predicted_center[0]
            dy = observation.center[1] - candidate.predicted_center[1]
            distance = math.hypot(dx, dy)
            if not (iou >= min_iou or distance <= candidate.gate):
                continue
            score = iou
            if direction_bonus > 0:
                speed = math.hypot(candidate.velocity[0], candidate.velocity[1])
                if speed > 1e-6:
                    norm = math.hypot(dx, dy)
                    if norm > 1e-6:
                        cosine = (
                            candidate.velocity[0] * dx + candidate.velocity[1] * dy
                        ) / (speed * norm)
                        score += direction_bonus * max(0.0, cosine)
            pairs.append((score, det_index, candidate.track_id))

    pairs.sort(key=lambda item: (-item[0], item[1], item[2]))
    used_detections: set[int] = set()
    used_tracks: set[int] = set()
    matches: list[tuple[int, int]] = []
    for _, det_index, track_id in pairs:
        if det_index in used_detections or track_id in used_tracks:
            continue
        used_detections.add(det_index)
        used_tracks.add(track_id)
        matches.append((det_index, track_id))
    return matches


def _select_primary_state(
    states: dict[int, BallTrackState],
    observed_ids: set[int],
    rim_center: tuple[float, float],
) -> Optional[BallTrackState]:
    pool = sorted(observed_ids) if observed_ids else sorted(states)
    if not pool:
        return None

    def key(track_id: int) -> tuple[float, int]:
        box = states[track_id].box
        distance = math.hypot(box.center_x - rim_center[0], box.center_y - rim_center[1])
        return (distance, track_id)

    primary_id = min(pool, key=key)
    return states[primary_id]


class LegacyBallTracker:
    def __init__(self) -> None:
        self._last_center: Optional[tuple[float, float]] = None
        self._last_timestamp: float = -10.0

    def reset(self) -> None:
        self._last_center = None
        self._last_timestamp = -10.0

    def update(
        self,
        detections: list[DetectedObject],
        timestamp: float,
        rim_center: tuple[float, float],
    ) -> Optional[BallTrackState]:
        if not detections:
            return None
        if len(detections) == 1:
            primary = detections[0]
        else:
            primary = min(
                detections,
                key=lambda d: math.hypot(
                    d.bbox.center_x - rim_center[0],
                    d.bbox.center_y - rim_center[1],
                ),
            )
        center = (primary.bbox.center_x, primary.bbox.center_y)
        dt = timestamp - self._last_timestamp
        if self._last_center is None:
            jump_distance = 1.0
        else:
            jump_distance = math.hypot(
                center[0] - self._last_center[0],
                center[1] - self._last_center[1],
            )
        is_continuous = (
            self._last_center is not None
            and dt > 0
            and dt < 0.5
            and jump_distance < 0.18
        )
        state = BallTrackState(
            box=primary.bbox,
            confidence=primary.confidence,
            track_id=1,
            is_predicted=False,
            is_continuous=is_continuous,
            previous_observed_center=self._last_center,
            previous_observed_timestamp=(
                self._last_timestamp if self._last_center is not None else None
            ),
        )
        self._last_center = center
        self._last_timestamp = timestamp
        return state


class _MultiTrackBase:
    max_continuity_gap: float = 0.50
    max_lost_time: float = 0.60

    def __init__(self) -> None:
        self._tracks: dict[int, BallTrack] = {}
        self._next_id = 1

    def reset(self) -> None:
        self._tracks = {}
        self._next_id = 1

    def _prune_expired_tracks(self, timestamp: float) -> None:
        expired = [
            track_id
            for track_id, track in self._tracks.items()
            if timestamp - track.last_observed_timestamp > self.max_lost_time
        ]
        for track_id in expired:
            self._tracks.pop(track_id, None)

    def _predict_tracks(self, timestamp: float) -> None:
        for track in self._tracks.values():
            track.filter.predict(timestamp)

    def _candidates(self, timestamp: float) -> list[_Candidate]:
        return [
            _Candidate(
                track_id=track.id,
                box=track.predicted_box(),
                predicted_center=track.filter.center,
                gate=track.movement_gate(timestamp),
                velocity=track.filter.velocity,
            )
            for track in sorted(self._tracks.values(), key=lambda t: t.id)
        ]

    def _apply_observation(
        self,
        observation: BallObservation,
        track_id: int,
        timestamp: float,
        states: dict[int, BallTrackState],
        *,
        ocm_reacquire: bool,
    ) -> None:
        track = self._tracks[track_id]
        previous_center = track.last_observed_center
        previous_timestamp = track.last_observed_timestamp
        gap = timestamp - previous_timestamp
        was_lost = track.missed_frames > 0
        if ocm_reacquire and was_lost and gap > 0:
            observed_velocity = (
                (observation.center[0] - previous_center[0]) / gap,
                (observation.center[1] - previous_center[1]) / gap,
            )
            track.filter.reset(previous_center, previous_timestamp, observed_velocity)
            track.filter.predict(timestamp)
        track.filter.update(observation.center)
        track.last_box = observation.box
        track.last_confidence = observation.confidence
        track.last_observed_center = observation.center
        track.last_observed_timestamp = timestamp
        track.missed_frames = 0
        track.hits += 1
        track.matched_this_update = True
        is_continuous = gap > 0 and gap <= self.max_continuity_gap
        states[track_id] = BallTrackState(
            box=observation.box,
            confidence=observation.confidence,
            track_id=track_id,
            is_predicted=False,
            is_continuous=is_continuous,
            previous_observed_center=previous_center,
            previous_observed_timestamp=previous_timestamp,
        )

    def _create_track(
        self,
        observation: BallObservation,
        timestamp: float,
        states: dict[int, BallTrackState],
        matched_tracks: set[int],
        observed_ids: set[int],
    ) -> None:
        track_id = self._next_id
        self._next_id += 1
        self._tracks[track_id] = BallTrack(
            id=track_id,
            filter=BallKalmanFilter(center=observation.center, timestamp=timestamp),
            last_box=observation.box,
            last_confidence=observation.confidence,
            last_observed_center=observation.center,
            last_observed_timestamp=timestamp,
        )
        matched_tracks.add(track_id)
        observed_ids.add(track_id)
        states[track_id] = BallTrackState(
            box=observation.box,
            confidence=observation.confidence,
            track_id=track_id,
            is_predicted=False,
            is_continuous=False,
            previous_observed_center=None,
            previous_observed_timestamp=None,
        )

    def _mark_unmatched(
        self,
        timestamp: float,
        states: dict[int, BallTrackState],
        matched_tracks: set[int],
    ) -> None:
        for track_id in sorted(self._tracks):
            if track_id in matched_tracks:
                continue
            track = self._tracks[track_id]
            track.missed_frames += 1
            track.matched_this_update = False
            states[track_id] = BallTrackState(
                box=track.predicted_box(),
                confidence=track.last_confidence,
                track_id=track_id,
                is_predicted=True,
                is_continuous=False,
                previous_observed_center=track.last_observed_center,
                previous_observed_timestamp=track.last_observed_timestamp,
            )


class ByteTrackBallTracker(_MultiTrackBase):
    high_score_threshold = 0.30
    low_score_threshold = 0.10
    high_iou_threshold = 0.10
    low_iou_threshold = 0.05

    def update(
        self,
        detections: list[DetectedObject],
        timestamp: float,
        rim_center: tuple[float, float],
    ) -> Optional[BallTrackState]:
        self._prune_expired_tracks(timestamp)
        self._predict_tracks(timestamp)

        observations = {
            index: BallObservation.from_detected(detection)
            for index, detection in enumerate(detections)
        }
        candidates = self._candidates(timestamp)
        high_detections = {
            index: obs
            for index, obs in observations.items()
            if obs.confidence >= self.high_score_threshold
        }
        low_detections = {
            index: obs
            for index, obs in observations.items()
            if self.low_score_threshold <= obs.confidence < self.high_score_threshold
        }

        states: dict[int, BallTrackState] = {}
        observed_ids: set[int] = set()
        matched_detections: set[int] = set()
        matched_tracks: set[int] = set()

        first_matches = _greedy_match(
            high_detections,
            candidates,
            min_iou=self.high_iou_threshold,
        )
        for detection_index, track_id in first_matches:
            observation = observations[detection_index]
            matched_detections.add(detection_index)
            matched_tracks.add(track_id)
            self._apply_observation(
                observation,
                track_id,
                timestamp,
                states,
                ocm_reacquire=False,
            )
            observed_ids.add(track_id)

        remaining_candidates = [
            c for c in candidates if c.track_id not in matched_tracks
        ]
        remaining_low_detections = {
            index: obs
            for index, obs in low_detections.items()
            if index not in matched_detections
        }
        second_matches = _greedy_match(
            remaining_low_detections,
            remaining_candidates,
            min_iou=self.low_iou_threshold,
        )
        for detection_index, track_id in second_matches:
            observation = observations[detection_index]
            matched_detections.add(detection_index)
            matched_tracks.add(track_id)
            self._apply_observation(
                observation,
                track_id,
                timestamp,
                states,
                ocm_reacquire=False,
            )
            observed_ids.add(track_id)

        for detection_index in sorted(high_detections):
            if detection_index in matched_detections:
                continue
            self._create_track(
                high_detections[detection_index],
                timestamp,
                states,
                matched_tracks,
                observed_ids,
            )

        self._mark_unmatched(timestamp, states, matched_tracks)
        return _select_primary_state(states, observed_ids, rim_center)


class OCSortBallTracker(_MultiTrackBase):
    min_iou_threshold = 0.05
    direction_bonus = 0.20

    def update(
        self,
        detections: list[DetectedObject],
        timestamp: float,
        rim_center: tuple[float, float],
    ) -> Optional[BallTrackState]:
        self._prune_expired_tracks(timestamp)
        self._predict_tracks(timestamp)

        observations = {
            index: BallObservation.from_detected(detection)
            for index, detection in enumerate(detections)
        }
        candidates = self._candidates(timestamp)
        matches = _greedy_match(
            observations,
            candidates,
            min_iou=self.min_iou_threshold,
            direction_bonus=self.direction_bonus,
        )

        states: dict[int, BallTrackState] = {}
        observed_ids: set[int] = set()
        matched_detections: set[int] = set()
        matched_tracks: set[int] = set()

        for detection_index, track_id in matches:
            observation = observations[detection_index]
            matched_detections.add(detection_index)
            matched_tracks.add(track_id)
            self._apply_observation(
                observation,
                track_id,
                timestamp,
                states,
                ocm_reacquire=True,
            )
            observed_ids.add(track_id)

        for detection_index in sorted(observations):
            if detection_index in matched_detections:
                continue
            self._create_track(
                observations[detection_index],
                timestamp,
                states,
                matched_tracks,
                observed_ids,
            )

        self._mark_unmatched(timestamp, states, matched_tracks)
        return _select_primary_state(states, observed_ids, rim_center)


def make_tracker(kind: str):
    if kind == "legacy":
        return LegacyBallTracker()
    if kind == "byteTrack":
        return ByteTrackBallTracker()
    if kind == "ocSort":
        return OCSortBallTracker()
    raise ValueError(f"unknown ball tracker: {kind}")
