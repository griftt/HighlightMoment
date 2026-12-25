from __future__ import annotations

from dataclasses import dataclass
from typing import Optional

from .clips import CLIP_HEIGHT, DEFAULT_POST_SECONDS, DEFAULT_PRE_SECONDS
from .gemini import DEFAULT_DECISION_MODEL, DEFAULT_RESOLUTION
from .scanner import (
    DEFAULT_CLUSTER_GAP,
    DEFAULT_CROP_MARGIN_X,
    DEFAULT_CROP_MARGIN_Y,
    DEFAULT_MAX_CLUSTER_SPAN,
    DEFAULT_SAMPLE_FPS,
    DEFAULT_TRIGGER_MARGIN_X,
    DEFAULT_TRIGGER_MARGIN_Y,
)

DEFAULT_CONFIRM_THRESHOLD = 0.85
DEFAULT_REVIEW_THRESHOLD = 0.45
DEFAULT_CONCURRENCY = 4
DEFAULT_MAX_CANDIDATES = 1000
DEFAULT_CLIP_WORKERS = 4


@dataclass(frozen=True)
class DecisionConfig:
    model: str = DEFAULT_DECISION_MODEL
    resolution: str = DEFAULT_RESOLUTION
    sample_fps: float = DEFAULT_SAMPLE_FPS
    trigger_margin_x: float = DEFAULT_TRIGGER_MARGIN_X
    trigger_margin_y: float = DEFAULT_TRIGGER_MARGIN_Y
    crop_margin_x: float = DEFAULT_CROP_MARGIN_X
    crop_margin_y: float = DEFAULT_CROP_MARGIN_Y
    cluster_gap: float = DEFAULT_CLUSTER_GAP
    max_cluster_span: float = DEFAULT_MAX_CLUSTER_SPAN
    pre_seconds: float = DEFAULT_PRE_SECONDS
    post_seconds: float = DEFAULT_POST_SECONDS
    clip_height: int = CLIP_HEIGHT
    confirm_threshold: float = DEFAULT_CONFIRM_THRESHOLD
    review_threshold: float = DEFAULT_REVIEW_THRESHOLD
    concurrency: int = DEFAULT_CONCURRENCY
    clip_workers: int = DEFAULT_CLIP_WORKERS
    max_candidates: int = DEFAULT_MAX_CANDIDATES
    api_timeout: float = 180.0
    max_attempts: int = 3
    cache_dir: Optional[str] = None
    api_key_file: Optional[str] = None


MADE_OUTCOMES = frozenset(
    {"made_goal", "made_swish_or_clean", "made_bank_or_bounce"}
)


def classify(
    probability: Optional[float],
    outcome: Optional[str],
    confirm_threshold: float,
    review_threshold: float,
) -> str:
    """Map a Decision 2 answer to confirmed / review / rejected.

    Only explicit made-goal outcomes confirm at or above confirm_threshold;
    any other candidate at or above review_threshold is routed to review.
    """
    if probability is None:
        return "error"
    if probability >= confirm_threshold and outcome in MADE_OUTCOMES:
        return "confirmed"
    if probability >= review_threshold:
        return "review"
    return "rejected"
