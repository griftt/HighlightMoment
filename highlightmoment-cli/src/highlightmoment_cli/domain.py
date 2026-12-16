from __future__ import annotations

from dataclasses import dataclass
from enum import Enum
from typing import Optional


@dataclass(frozen=True)
class BoundingBox:
    x: float
    y: float
    width: float
    height: float

    @property
    def center_x(self) -> float:
        return self.x + self.width / 2.0

    @property
    def center_y(self) -> float:
        return self.y + self.height / 2.0

    @property
    def min_x(self) -> float:
        return self.x

    @property
    def min_y(self) -> float:
        return self.y

    @property
    def max_x(self) -> float:
        return self.x + self.width

    @property
    def max_y(self) -> float:
        return self.y + self.height

    def contains(self, px: float, py: float) -> bool:
        return self.min_x <= px <= self.max_x and self.min_y <= py <= self.max_y

    def iou(self, other: "BoundingBox") -> float:
        ix0 = max(self.min_x, other.min_x)
        iy0 = max(self.min_y, other.min_y)
        ix1 = min(self.max_x, other.max_x)
        iy1 = min(self.max_y, other.max_y)
        if ix1 <= ix0 or iy1 <= iy0:
            return 0.0
        inter = (ix1 - ix0) * (iy1 - iy0)
        union = self.width * self.height + other.width * other.height - inter
        return inter / union if union > 0 else 0.0


@dataclass(frozen=True)
class DetectedObject:
    label: str
    confidence: float
    bbox: BoundingBox


class GoalVerdict(str, Enum):
    MADE = "made"
    AMBIGUOUS = "ambiguous"
    MISSED = "missed"


class GoalStage2Outcome(str, Enum):
    BALL_LOST = "ballLost"
    INSUFFICIENT_FRAMES = "insufficientFrames"
    INSUFFICIENT_DROP = "insufficientDrop"
    TRACK_BROKEN = "trackBroken"
    REBOUND = "rebound"
    LATERAL_EXIT = "lateralExit"
    DRIFT_EXCEEDED = "driftExceeded"
    CONFIRMED = "confirmed"


@dataclass(frozen=True)
class GoalEvidence:
    stage1_passed: bool
    entry_offset: Optional[float]
    stage2_outcome: GoalStage2Outcome
    below_zone_frames: Optional[int]
    drop_distance: Optional[float]
    horizontal_drift: Optional[float]
    net_motion_score: Optional[float] = None


@dataclass(frozen=True)
class CalibratingEvent:
    current: int
    target: int


@dataclass(frozen=True)
class CalibratedEvent:
    box: BoundingBox


@dataclass(frozen=True)
class DetectedEvent:
    timestamp: float
    verdict: GoalVerdict
    evidence: Optional[GoalEvidence]
    confidence: float = 0.0


AnalysisEvent = CalibratingEvent | CalibratedEvent | DetectedEvent
