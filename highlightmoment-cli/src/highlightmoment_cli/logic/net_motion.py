from __future__ import annotations

import math
from dataclasses import dataclass
from enum import Enum
from typing import Optional

import numpy as np

from ..domain import BoundingBox


@dataclass(frozen=True)
class NetMotionSample:
    timestamp: float
    active_fraction: float
    mean_difference: float


class NetMotionDecision(str, Enum):
    PASS = "pass"
    REJECT = "reject"
    INSUFFICIENT_DATA = "insufficientData"


@dataclass(frozen=True)
class BallSighting:
    timestamp: float
    center: tuple[float, float]


class NetMotionGate:
    POST_WINDOW_START = 0.30
    POST_WINDOW_END = 0.90
    MINIMUM_SAMPLES = 5
    TRANSIENT_WINDOW_START = -0.10
    TRANSIENT_WINDOW_END = 0.35
    TRANSIENT_PEAK_THRESHOLD = 0.12
    PROMOTION_REAPPEAR_START = 0.05
    PROMOTION_REAPPEAR_END = 1.60
    PROMOTION_REAPPEAR_BELOW_FACTOR = 0.30
    PROMOTION_REAPPEAR_HALF_WIDTH_FACTOR = 1.0
    PROMOTION_CROSSING_HALF_WIDTH_FACTOR = 1.50
    STATIC_SIGHTING_RADIUS = 0.004
    STATIC_SIGHTING_SPAN = 0.50

    @staticmethod
    def ball_reappears_below_rim(
        anchor: float,
        rim_box: BoundingBox,
        sightings: list[BallSighting],
    ) -> bool:
        below_y = rim_box.max_y + rim_box.height * NetMotionGate.PROMOTION_REAPPEAR_BELOW_FACTOR
        half_width = rim_box.width * NetMotionGate.PROMOTION_REAPPEAR_HALF_WIDTH_FACTOR
        return any(
            sighting.timestamp > anchor + NetMotionGate.PROMOTION_REAPPEAR_START
            and sighting.timestamp <= anchor + NetMotionGate.PROMOTION_REAPPEAR_END
            and sighting.center[1] >= below_y
            and abs(sighting.center[0] - rim_box.center_x) <= half_width
            for sighting in sightings
        )

    @staticmethod
    def ball_crosses_rim_downward(
        anchor: float,
        rim_box: BoundingBox,
        sightings: list[BallSighting],
    ) -> bool:
        if not (rim_box.min_y > 0.05 and rim_box.max_y < 0.95):
            return NetMotionGate.ball_reappears_below_rim(anchor, rim_box, sightings)
        moving = [
            sighting
            for sighting in sightings
            if not NetMotionGate.is_static(sighting, sightings)
        ]
        opening_half_width = (
            rim_box.width * NetMotionGate.PROMOTION_CROSSING_HALF_WIDTH_FACTOR
        )
        near_rim_candidates = [
            sighting
            for sighting in moving
            if sighting.timestamp >= anchor - 0.60
            and sighting.timestamp <= anchor + 0.25
            and sighting.center[1] <= rim_box.max_y + rim_box.height * 0.50
            and abs(sighting.center[0] - rim_box.center_x) <= opening_half_width
        ]
        if not near_rim_candidates:
            return False
        near_rim = min(
            near_rim_candidates,
            key=lambda sighting: abs(sighting.timestamp - anchor),
        )
        below_y = rim_box.max_y + rim_box.height * NetMotionGate.PROMOTION_REAPPEAR_BELOW_FACTOR
        below_half_width = (
            rim_box.width * NetMotionGate.PROMOTION_REAPPEAR_HALF_WIDTH_FACTOR
        )
        return any(
            sighting.timestamp > near_rim.timestamp + NetMotionGate.PROMOTION_REAPPEAR_START
            and sighting.timestamp <= near_rim.timestamp + NetMotionGate.PROMOTION_REAPPEAR_END
            and sighting.center[1] >= below_y
            and abs(sighting.center[0] - rim_box.center_x) <= below_half_width
            for sighting in moving
        )

    @staticmethod
    def is_static(
        sighting: BallSighting,
        among: list[BallSighting],
    ) -> bool:
        min_timestamp = sighting.timestamp
        max_timestamp = sighting.timestamp
        for other in among:
            if (
                math.hypot(
                    other.center[0] - sighting.center[0],
                    other.center[1] - sighting.center[1],
                )
                <= NetMotionGate.STATIC_SIGHTING_RADIUS
            ):
                min_timestamp = min(min_timestamp, other.timestamp)
                max_timestamp = max(max_timestamp, other.timestamp)
        return max_timestamp - min_timestamp >= NetMotionGate.STATIC_SIGHTING_SPAN

    @staticmethod
    def ball_descends_before_anchor(
        anchor: float,
        sightings: list[BallSighting],
    ) -> bool:
        window = sorted(
            (
                sighting
                for sighting in sightings
                if anchor - 0.45 <= sighting.timestamp <= anchor + 0.10
            ),
            key=lambda sighting: sighting.timestamp,
        )
        if len(window) < 2:
            return True
        first, last = window[0], window[-1]
        if last.timestamp - first.timestamp < 0.10:
            return True
        return last.center[1] >= first.center[1]

    @staticmethod
    def average_activity(
        event_timestamp: float,
        samples: list[NetMotionSample],
    ) -> Optional[tuple[float, int]]:
        window = [
            sample
            for sample in samples
            if event_timestamp + NetMotionGate.POST_WINDOW_START
            <= sample.timestamp
            <= event_timestamp + NetMotionGate.POST_WINDOW_END
        ]
        if len(window) < NetMotionGate.MINIMUM_SAMPLES:
            return None
        mean = sum(sample.active_fraction for sample in window) / len(window)
        return (mean, len(window))

    @staticmethod
    def transient_peak(
        event_timestamp: float,
        samples: list[NetMotionSample],
    ) -> Optional[float]:
        window = [
            sample
            for sample in samples
            if event_timestamp + NetMotionGate.TRANSIENT_WINDOW_START
            <= sample.timestamp
            <= event_timestamp + NetMotionGate.TRANSIENT_WINDOW_END
        ]
        if len(window) < NetMotionGate.MINIMUM_SAMPLES:
            return None
        return max(sample.active_fraction for sample in window)

    @staticmethod
    def decide(
        event_timestamp: float,
        samples: list[NetMotionSample],
        threshold: float,
    ) -> NetMotionDecision:
        activity = NetMotionGate.average_activity(event_timestamp, samples)
        if activity is None:
            return NetMotionDecision.INSUFFICIENT_DATA
        return (
            NetMotionDecision.PASS
            if activity[0] >= threshold
            else NetMotionDecision.REJECT
        )


class NetMotionSampler:
    OUTPUT_WIDTH = 80
    OUTPUT_HEIGHT = 60
    DIFF_THRESHOLD = 18
    MINIMUM_VISIBLE_RATIO = 0.25

    def __init__(self) -> None:
        self._previous_pixels: Optional[np.ndarray] = None
        self._previous_mask: Optional[np.ndarray] = None
        self._previous_timestamp: Optional[float] = None
        self._previous_rim_box: Optional[BoundingBox] = None

    def reset(self) -> None:
        self._previous_pixels = None
        self._previous_mask = None
        self._previous_timestamp = None
        self._previous_rim_box = None

    def sample(
        self,
        gray: np.ndarray,
        timestamp: float,
        rim_box: BoundingBox,
        ball_boxes: list[BoundingBox],
    ) -> Optional[NetMotionSample]:
        if rim_box.width <= 0.001 or rim_box.height <= 0.001:
            return None
        if gray.ndim != 2:
            return None
        height, width = gray.shape
        if width <= 0 or height <= 0:
            return None

        previous_rim = self._previous_rim_box
        if previous_rim is not None and (
            abs(previous_rim.min_x - rim_box.min_x) > 0.002
            or abs(previous_rim.min_y - rim_box.min_y) > 0.002
            or abs(previous_rim.width - rim_box.width) > 0.002
        ):
            self.reset()
        self._previous_rim_box = rim_box

        region = self._pixel_region(rim_box, width, height)
        if region is None:
            return None
        x0, y0, x1, y1 = region
        region_width = x1 - x0
        region_height = y1 - y0
        if region_width <= 0 or region_height <= 0:
            return None

        ox = np.arange(self.OUTPUT_WIDTH, dtype=np.float64)
        oy = np.arange(self.OUTPUT_HEIGHT, dtype=np.float64)
        source_xs = np.minimum(
            width - 1,
            x0 + ((ox + 0.5) * region_width / self.OUTPUT_WIDTH).astype(np.int64),
        )
        source_ys = np.minimum(
            height - 1,
            y0 + ((oy + 0.5) * region_height / self.OUTPUT_HEIGHT).astype(np.int64),
        )
        pixels = gray[np.ix_(source_ys, source_xs)].astype(np.uint8)
        normalized_x = (source_xs + 0.5) / float(width)
        normalized_y = (source_ys + 0.5) / float(height)
        mask = np.zeros((self.OUTPUT_HEIGHT, self.OUTPUT_WIDTH), dtype=bool)
        for box in ball_boxes:
            expanded_min_x = box.min_x - box.width * 0.2
            expanded_max_x = box.max_x + box.width * 0.2
            expanded_min_y = box.min_y - box.height * 0.2
            expanded_max_y = box.max_y + box.height * 0.2
            x_ok = (normalized_x >= expanded_min_x) & (normalized_x <= expanded_max_x)
            y_ok = (normalized_y >= expanded_min_y) & (normalized_y <= expanded_max_y)
            mask |= y_ok[:, None] & x_ok[None, :]

        previous_pixels = self._previous_pixels
        previous_mask = self._previous_mask
        previous_timestamp = self._previous_timestamp
        self._previous_pixels = pixels
        self._previous_mask = mask
        self._previous_timestamp = timestamp

        if (
            previous_pixels is None
            or previous_mask is None
            or previous_timestamp is None
            or timestamp <= previous_timestamp
            or timestamp - previous_timestamp > 0.2
        ):
            return None

        valid = ~mask & ~previous_mask
        counted = int(valid.sum())
        pixel_count = pixels.size
        if counted < pixel_count * self.MINIMUM_VISIBLE_RATIO:
            return None
        difference = np.abs(
            pixels.astype(np.int16) - previous_pixels.astype(np.int16)
        )[valid]
        active = int((difference > self.DIFF_THRESHOLD).sum())
        total_difference = int(difference.sum())
        return NetMotionSample(
            timestamp=timestamp,
            active_fraction=active / counted,
            mean_difference=total_difference / counted,
        )

    @staticmethod
    def _pixel_region(
        rim_box: BoundingBox,
        width: int,
        height: int,
    ) -> Optional[tuple[int, int, int, int]]:
        x0 = max(0, min(width - 1, math.floor(rim_box.min_x * width)))
        x1 = max(x0 + 1, min(width, math.ceil(rim_box.max_x * width)))
        y0 = max(0, min(height - 1, math.floor(rim_box.max_y * height)))
        region_height = max(0.04, rim_box.height * 2.5)
        y1 = max(
            y0 + 1,
            min(height, math.ceil((rim_box.max_y + region_height) * height)),
        )
        if x1 <= x0 or y1 <= y0:
            return None
        return (x0, y0, x1, y1)
