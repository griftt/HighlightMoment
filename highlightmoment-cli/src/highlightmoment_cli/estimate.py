from __future__ import annotations

import math

from .errors import ErrorCode, HMError

# Empirical throughput on Apple Silicon (MPS, 1080p) measured during
# benchmark runs. CPU-only machines will be slower.
LOCAL_INFERENCE_FPS = 53.0
DECISION_CANDIDATES_PER_HOUR_LOW = 230.0
DECISION_CANDIDATES_PER_HOUR_EXPECTED = 370.0
DECISION_CANDIDATES_PER_HOUR_HIGH = 514.0

# Gemini Decision 2 pipeline measurements (2026-12-18/19, Apple Silicon):
# - candidate scan: 1080p ~28.8 sampled fps, 4K ~22.0 sampled fps
# - direct review clip cut (4s source -> 6s 1.5x 1080p, no audio):
#   ~1.3s CPU (1080p), ~10.7s CPU (4K), demonstrated at 4 workers
# - final 6s deliverable clip: ~1.9s CPU (1080p), ~16.3s CPU (4K)
# - sampled frames end up ~95% of duration * sample_fps
DECISION_SCAN_FPS_1080P = 28.8
DECISION_SCAN_FPS_4K = 22.0
DECISION_SAMPLE_COVERAGE = 0.95
DECISION_REVIEW_CLIP_SECONDS_1080P = 0.66
DECISION_REVIEW_CLIP_SECONDS_4K = 6.22
DECISION_FINAL_CLIP_SECONDS_1080P = 0.93
DECISION_FINAL_CLIP_SECONDS_4K = 9.1
DECISION_CLIP_BASELINE_WORKERS = 4.0
DECISION_CONFIRMED_FRACTION = 0.5
DECISION_API_LATENCY_LOW_SECONDS = 4.0
DECISION_API_LATENCY_EXPECTED_SECONDS = 12.0
DECISION_API_LATENCY_HIGH_SECONDS = 18.0
DECISION_OVERHEAD_SECONDS = 25.0
LOCAL_OVERHEAD_SECONDS = 3.0
LOCAL_RANGE_LOW = 0.8
LOCAL_RANGE_HIGH = 1.2

DEFAULT_WIDTH = 1920
DEFAULT_HEIGHT = 1080


def _format_duration(seconds: float) -> str:
    if seconds < 60.0:
        return f"{int(round(seconds))} 秒"
    if seconds < 600.0:
        return f"{seconds / 60.0:.1f} 分钟"
    return f"{int(round(seconds / 60.0))} 分钟"


def format_estimate_range(low_seconds: float, high_seconds: float) -> str:
    low = max(0.0, float(low_seconds))
    high = max(low, float(high_seconds))
    if low < 60.0 and high < 60.0:
        low_value = int(round(low))
        high_value = int(round(high))
        if low_value == high_value:
            return f"约 {low_value} 秒"
        return f"约 {low_value}–{high_value} 秒"
    if low < 60.0 <= high:
        return f"约 {_format_duration(low)}–{_format_duration(high)}"
    if high < 600.0:
        low_text = f"{low / 60.0:.1f}"
        high_text = f"{high / 60.0:.1f}"
        if low_text == high_text:
            return f"约 {low_text} 分钟"
        return f"约 {low_text}–{high_text} 分钟"
    low_value = int(round(low / 60.0))
    high_value = int(round(high / 60.0))
    if low_value == high_value:
        return f"约 {low_value} 分钟"
    return f"约 {low_value}–{high_value} 分钟"


def _validate_positive(name: str, value: float) -> None:
    if not math.isfinite(value) or value <= 0:
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            f"{name} must be > 0",
        )


def _resolve_dimensions(
    width: int | None, height: int | None
) -> tuple[int, int]:
    if (
        width is not None
        and height is not None
        and int(width) > 0
        and int(height) > 0
    ):
        return int(width), int(height)
    return DEFAULT_WIDTH, DEFAULT_HEIGHT


def _resolution_blend(width: int, height: int) -> float:
    """0.0 at 1080p, 1.0 at 4K, clamped for other resolutions."""
    pixels = float(width * height)
    full_hd = float(1920 * 1080)
    ratio = pixels / full_hd
    return max(0.0, min(1.0, (ratio - 1.0) / 3.0))


def _interpolate(low_res: float, high_res: float, blend: float) -> float:
    return low_res + (high_res - low_res) * blend


def estimate_analysis_time(
    duration: float,
    *,
    mode: str = "local",
    frame_skip: int = 3,
    sample_fps: float = 8.0,
    concurrency: int = 4,
    clip_workers: int = 4,
    width: int | None = None,
    height: int | None = None,
) -> dict:
    if not math.isfinite(duration) or duration <= 0:
        raise HMError(
            ErrorCode.INVALID_TIME_RANGE,
            f"video duration must be positive, got {duration!r}",
        )
    if mode not in {"local", "decision"}:
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            f"unknown estimate mode: {mode!r}",
        )
    _validate_positive("sample_fps", float(sample_fps))
    if int(concurrency) < 1:
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            "concurrency must be >= 1",
        )
    if int(clip_workers) < 1:
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            "clip_workers must be >= 1",
        )
    if int(frame_skip) < 1:
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            "frame_skip must be >= 1",
        )

    resolved_width, resolved_height = _resolve_dimensions(width, height)

    if mode == "decision":
        blend = _resolution_blend(resolved_width, resolved_height)
        scan_fps = _interpolate(
            DECISION_SCAN_FPS_1080P, DECISION_SCAN_FPS_4K, blend
        )
        scan_seconds = (
            duration
            * float(sample_fps)
            * DECISION_SAMPLE_COVERAGE
            / scan_fps
        )

        hours = duration / 3600.0
        candidates_low = int(round(hours * DECISION_CANDIDATES_PER_HOUR_LOW))
        candidates_expected = int(
            round(hours * DECISION_CANDIDATES_PER_HOUR_EXPECTED)
        )
        candidates_high = int(round(hours * DECISION_CANDIDATES_PER_HOUR_HIGH))

        worker_scale = math.sqrt(
            DECISION_CLIP_BASELINE_WORKERS / float(clip_workers)
        )
        review_clip_seconds = (
            _interpolate(
                DECISION_REVIEW_CLIP_SECONDS_1080P,
                DECISION_REVIEW_CLIP_SECONDS_4K,
                blend,
            )
            * worker_scale
        )
        final_clip_seconds = (
            _interpolate(
                DECISION_FINAL_CLIP_SECONDS_1080P,
                DECISION_FINAL_CLIP_SECONDS_4K,
                blend,
            )
            * worker_scale
        )
        clip_per_candidate = (
            review_clip_seconds
            + DECISION_CONFIRMED_FRACTION * final_clip_seconds
        )
        api_low_per_candidate = (
            DECISION_API_LATENCY_LOW_SECONDS / float(concurrency)
        )
        api_expected_per_candidate = (
            DECISION_API_LATENCY_EXPECTED_SECONDS / float(concurrency)
        )
        api_high_per_candidate = (
            DECISION_API_LATENCY_HIGH_SECONDS / float(concurrency)
        )
        overhead = DECISION_OVERHEAD_SECONDS

        low_seconds = (
            overhead
            + scan_seconds
            + candidates_low * clip_per_candidate
            + candidates_low * api_low_per_candidate
        )
        expected_seconds = (
            overhead
            + scan_seconds
            + candidates_expected * clip_per_candidate
            + candidates_expected * api_expected_per_candidate
        )
        high_seconds = (
            overhead
            + scan_seconds
            + candidates_high * clip_per_candidate
            + candidates_high * api_high_per_candidate
        )
        review_seconds = candidates_expected * review_clip_seconds
        final_seconds = (
            candidates_expected
            * DECISION_CONFIRMED_FRACTION
            * final_clip_seconds
        )
        api_seconds = candidates_expected * api_expected_per_candidate
        breakdown = {
            "scanSeconds": round(scan_seconds, 1),
            "clipSeconds": round(review_seconds + final_seconds, 1),
            "reviewClipSeconds": round(review_seconds, 1),
            "finalClipSeconds": round(final_seconds, 1),
            "apiSeconds": round(api_seconds, 1),
            "overheadSeconds": round(overhead, 1),
            "candidates": {
                "low": candidates_low,
                "expected": candidates_expected,
                "high": candidates_high,
            },
        }
        assumptions = [
            (
                f"按 {resolved_width}×{resolved_height} 源视频估算，"
                f"候选扫描约 {scan_fps:.1f} 帧/秒"
            ),
            (
                f"候选密度约 230–514 个/小时，确认率按约 "
                f"{int(DECISION_CONFIRMED_FRACTION * 100)}% 估算；"
                f"扫描、送审切片、确认片段切片和缩略图导出均已计入"
            ),
            (
                f"Gemini Decision 2 按每次约 {DECISION_API_LATENCY_LOW_SECONDS:g}–"
                f"{DECISION_API_LATENCY_HIGH_SECONDS:g} 秒"
                f"（预期 {DECISION_API_LATENCY_EXPECTED_SECONDS:g} 秒）、"
                f"并发 {concurrency} 估算；命中缓存可显著缩短"
            ),
            "实际耗时受硬件、分辨率、候选数量、确认率和网络波动影响",
        ]
    else:
        inference_fps = min(30.0, 30.0 / float(frame_skip))
        scan_seconds = duration * inference_fps / LOCAL_INFERENCE_FPS
        overhead = LOCAL_OVERHEAD_SECONDS
        low_seconds = overhead + scan_seconds * LOCAL_RANGE_LOW
        expected_seconds = overhead + scan_seconds
        high_seconds = overhead + scan_seconds * LOCAL_RANGE_HIGH
        breakdown = {
            "scanSeconds": round(scan_seconds, 1),
            "clipSeconds": 0.0,
            "reviewClipSeconds": 0.0,
            "finalClipSeconds": 0.0,
            "apiSeconds": 0.0,
            "overheadSeconds": round(overhead, 1),
            "candidates": None,
        }
        assumptions = [
            (
                f"本地模式按 MPS/1080p 实测推理吞吐约 "
                f"{LOCAL_INFERENCE_FPS:g} 帧/秒估算"
            ),
            "本地模式按 frame-skip 估算推理帧率",
            "实际耗时受硬件、分辨率、灵敏度与导出片段数量影响",
        ]

    return {
        "estimate": {
            "lowSeconds": round(low_seconds, 1),
            "expectedSeconds": round(expected_seconds, 1),
            "highSeconds": round(high_seconds, 1),
            "lowMinutes": round(low_seconds / 60.0, 1),
            "expectedMinutes": round(expected_seconds / 60.0, 1),
            "highMinutes": round(high_seconds / 60.0, 1),
            "text": format_estimate_range(low_seconds, high_seconds),
        },
        "breakdown": breakdown,
        "assumptions": assumptions,
    }
