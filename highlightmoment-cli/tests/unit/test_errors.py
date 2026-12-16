import pytest

from highlightmoment_cli.errors import (
    ERROR_META,
    ErrorCode,
    HMError,
    WarningCode,
    exit_code_for,
)


def test_error_codes_are_frozen_enum_values():
    names = [c.name for c in ErrorCode]
    assert names == [
        "INVALID_ARGUMENT",
        "UNSUPPORTED_PLATFORM",
        "VIDEO_NOT_FOUND",
        "VIDEO_UNREADABLE",
        "INVALID_TIME_RANGE",
        "OUTPUT_DIR_NOT_WRITABLE",
        "MODEL_NOT_FOUND",
        "MODEL_DOWNLOAD_FAILED",
        "MODEL_CHECKSUM_MISMATCH",
        "MODEL_LOAD_FAILED",
        "MODEL_INFERENCE_FAILED",
        "PROVIDER_UNAVAILABLE",
        "PROVIDER_INIT_FAILED",
        "FFMPEG_NOT_FOUND",
        "FFMPEG_FAILED",
        "CLIP_EXPORT_FAILED",
        "OUTPUT_WRITE_FAILED",
        "JOB_NOT_FOUND",
        "JOB_CANCEL_FAILED",
        "INTERNAL_ERROR",
        "CANCELLED",
    ]
    assert set(ERROR_META) == set(ErrorCode)


def test_warning_codes_are_frozen_enum_values():
    assert [c.name for c in WarningCode] == [
        "PROVIDER_FALLBACK",
        "FRAME_INFERENCE_FAILED",
        "CALIBRATION_LOW_CONFIDENCE",
        "THUMBNAIL_FAILED",
        "CLIP_FAILED",
        "PARTIAL_DECODE",
    ]


def test_hm_error_to_dict_uses_default_hint():
    err = HMError(ErrorCode.VIDEO_NOT_FOUND, "missing /tmp/a.mp4")
    payload = err.to_dict()
    assert payload["code"] == "VIDEO_NOT_FOUND"
    assert payload["stage"] == "validate"
    assert payload["message"] == "missing /tmp/a.mp4"
    assert payload["hint"]
    assert err.exit_code == 2


def test_exit_codes_match_spec():
    assert exit_code_for(ErrorCode.INVALID_ARGUMENT) == 2
    assert exit_code_for(ErrorCode.MODEL_NOT_FOUND) == 3
    assert exit_code_for(ErrorCode.FFMPEG_FAILED) == 4
    assert exit_code_for(ErrorCode.CANCELLED) == 130
