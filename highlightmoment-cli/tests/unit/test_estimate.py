import pytest

from highlightmoment_cli.estimate import estimate_analysis_time, format_estimate_range
from highlightmoment_cli.errors import ErrorCode, HMError


def test_estimate_decision_mode_two_hours():
    result = estimate_analysis_time(
        7200.0,
        mode="decision",
        sample_fps=8.0,
        concurrency=4,
        clip_workers=4,
    )
    estimate = result["estimate"]
    assert 47.0 <= estimate["lowMinutes"] <= 50.0
    assert 82.0 <= estimate["expectedMinutes"] <= 84.0
    assert 125.0 <= estimate["highMinutes"] <= 131.0
    assert estimate["text"].startswith("约 ")
    assert estimate["text"].endswith("分钟")
    breakdown = result["breakdown"]
    candidates = breakdown["candidates"]
    assert candidates["low"] == 460
    assert candidates["expected"] == 740
    assert candidates["high"] == 1028
    assert breakdown["scanSeconds"] > 0
    assert breakdown["reviewClipSeconds"] > 0
    assert breakdown["finalClipSeconds"] > 0
    assert breakdown["apiSeconds"] > 0
    assert breakdown["clipSeconds"] == pytest.approx(
        breakdown["reviewClipSeconds"] + breakdown["finalClipSeconds"], abs=0.2
    )
    expected_total = (
        breakdown["overheadSeconds"]
        + breakdown["scanSeconds"]
        + breakdown["clipSeconds"]
        + breakdown["apiSeconds"]
    )
    assert estimate["expectedSeconds"] == pytest.approx(expected_total, abs=0.3)


def test_estimate_decision_mode_short_clip_uses_seconds():
    result = estimate_analysis_time(
        28.0,
        mode="decision",
        sample_fps=8.0,
        concurrency=4,
        clip_workers=4,
    )
    estimate = result["estimate"]
    assert 35.0 <= estimate["lowSeconds"] <= 39.0
    assert 53.0 <= estimate["highSeconds"] <= 57.0
    assert "秒" in estimate["text"]
    assert "分钟" not in estimate["text"]


def test_estimate_local_mode_two_hours():
    result = estimate_analysis_time(7200.0, mode="local", frame_skip=3)
    estimate = result["estimate"]
    assert 17.0 <= estimate["lowMinutes"] <= 19.0
    assert 26.0 <= estimate["highMinutes"] <= 29.0
    assert result["breakdown"]["candidates"] is None
    assert result["breakdown"]["apiSeconds"] == 0.0
    assert result["breakdown"]["reviewClipSeconds"] == 0.0
    assert result["breakdown"]["finalClipSeconds"] == 0.0


def test_estimate_decision_mode_accounts_for_4k_source():
    hd = estimate_analysis_time(7200.0, mode="decision", width=1920, height=1080)
    uhd = estimate_analysis_time(7200.0, mode="decision", width=3840, height=2160)
    assert uhd["breakdown"]["scanSeconds"] > hd["breakdown"]["scanSeconds"]
    assert uhd["breakdown"]["reviewClipSeconds"] > hd["breakdown"]["reviewClipSeconds"]
    assert uhd["breakdown"]["finalClipSeconds"] > hd["breakdown"]["finalClipSeconds"]
    assert uhd["estimate"]["expectedSeconds"] > hd["estimate"]["expectedSeconds"]
    assert "3840×2160" in uhd["assumptions"][0]


def test_estimate_decision_mode_scales_with_workers_and_concurrency():
    slow = estimate_analysis_time(
        7200.0,
        mode="decision",
        concurrency=2,
        clip_workers=2,
    )
    fast = estimate_analysis_time(
        7200.0,
        mode="decision",
        concurrency=8,
        clip_workers=8,
    )
    assert fast["estimate"]["expectedSeconds"] < slow["estimate"]["expectedSeconds"]


def test_estimate_rejects_invalid_values():
    with pytest.raises(HMError) as exc_info:
        estimate_analysis_time(0.0, mode="decision")
    assert exc_info.value.code is ErrorCode.INVALID_TIME_RANGE
    with pytest.raises(HMError) as exc_info:
        estimate_analysis_time(60.0, mode="unknown")
    assert exc_info.value.code is ErrorCode.INVALID_ARGUMENT
    with pytest.raises(HMError) as exc_info:
        estimate_analysis_time(60.0, mode="decision", concurrency=0)
    assert exc_info.value.code is ErrorCode.INVALID_ARGUMENT


def test_format_estimate_range_mixes_units():
    assert format_estimate_range(50.0, 75.0) == "约 50 秒–1.2 分钟"
    assert format_estimate_range(90.0, 150.0) == "约 1.5–2.5 分钟"
    assert format_estimate_range(411.9, 606.9) == "约 7–10 分钟"
    assert format_estimate_range(3.1, 3.2) == "约 3 秒"
