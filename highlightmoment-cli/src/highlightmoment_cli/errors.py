from __future__ import annotations

from enum import Enum
from typing import Optional


class ErrorCode(str, Enum):
    INVALID_ARGUMENT = "INVALID_ARGUMENT"
    UNSUPPORTED_PLATFORM = "UNSUPPORTED_PLATFORM"
    VIDEO_NOT_FOUND = "VIDEO_NOT_FOUND"
    VIDEO_UNREADABLE = "VIDEO_UNREADABLE"
    INVALID_TIME_RANGE = "INVALID_TIME_RANGE"
    OUTPUT_DIR_NOT_WRITABLE = "OUTPUT_DIR_NOT_WRITABLE"
    MODEL_NOT_FOUND = "MODEL_NOT_FOUND"
    MODEL_DOWNLOAD_FAILED = "MODEL_DOWNLOAD_FAILED"
    MODEL_CHECKSUM_MISMATCH = "MODEL_CHECKSUM_MISMATCH"
    MODEL_LOAD_FAILED = "MODEL_LOAD_FAILED"
    MODEL_INFERENCE_FAILED = "MODEL_INFERENCE_FAILED"
    PROVIDER_UNAVAILABLE = "PROVIDER_UNAVAILABLE"
    PROVIDER_INIT_FAILED = "PROVIDER_INIT_FAILED"
    FFMPEG_NOT_FOUND = "FFMPEG_NOT_FOUND"
    FFMPEG_FAILED = "FFMPEG_FAILED"
    CLIP_EXPORT_FAILED = "CLIP_EXPORT_FAILED"
    OUTPUT_WRITE_FAILED = "OUTPUT_WRITE_FAILED"
    JOB_NOT_FOUND = "JOB_NOT_FOUND"
    JOB_CANCEL_FAILED = "JOB_CANCEL_FAILED"
    INTERNAL_ERROR = "INTERNAL_ERROR"
    CANCELLED = "CANCELLED"


class WarningCode(str, Enum):
    PROVIDER_FALLBACK = "PROVIDER_FALLBACK"
    FRAME_INFERENCE_FAILED = "FRAME_INFERENCE_FAILED"
    CALIBRATION_LOW_CONFIDENCE = "CALIBRATION_LOW_CONFIDENCE"
    THUMBNAIL_FAILED = "THUMBNAIL_FAILED"
    CLIP_FAILED = "CLIP_FAILED"
    PARTIAL_DECODE = "PARTIAL_DECODE"


# code -> (stage, exit_code, default_hint)
ERROR_META: dict[ErrorCode, tuple[str, int, str]] = {
    ErrorCode.INVALID_ARGUMENT: ("validate", 2, "检查 --help 中该参数的可选值"),
    ErrorCode.UNSUPPORTED_PLATFORM: ("validate", 2, "仅支持 macOS 与 Windows"),
    ErrorCode.VIDEO_NOT_FOUND: ("validate", 2, "检查路径与引号写法"),
    ErrorCode.VIDEO_UNREADABLE: ("decode", 2, "确认文件未损坏、编码为 MP4/MOV"),
    ErrorCode.INVALID_TIME_RANGE: ("validate", 2, "调整 --start / --end"),
    ErrorCode.OUTPUT_DIR_NOT_WRITABLE: ("output", 4, "换一个可写目录"),
    ErrorCode.MODEL_NOT_FOUND: ("model", 3, "运行 hm.py models download"),
    ErrorCode.MODEL_DOWNLOAD_FAILED: ("model", 3, "检查网络后重试，或手动放置模型"),
    ErrorCode.MODEL_CHECKSUM_MISMATCH: ("model", 3, "删除缓存模型后重新下载"),
    ErrorCode.MODEL_LOAD_FAILED: ("model", 3, "重新下载或检查 --model 文件"),
    ErrorCode.MODEL_INFERENCE_FAILED: ("inference", 4, "查看日志，尝试 --provider cpu"),
    ErrorCode.PROVIDER_UNAVAILABLE: ("provider", 4, "运行 hm.py doctor 查看可用后端"),
    ErrorCode.PROVIDER_INIT_FAILED: ("provider", 4, "运行 hm.py doctor，检查运行时安装"),
    ErrorCode.FFMPEG_NOT_FOUND: ("clip", 4, "重新安装 imageio-ffmpeg"),
    ErrorCode.FFMPEG_FAILED: ("clip", 4, "查看日志中的 ffmpeg 输出"),
    ErrorCode.CLIP_EXPORT_FAILED: ("clip", 4, "检查磁盘空间与输出目录权限"),
    ErrorCode.OUTPUT_WRITE_FAILED: ("output", 4, "检查磁盘空间与权限"),
    ErrorCode.JOB_NOT_FOUND: ("job", 2, "检查 jobId 或任务是否已清理"),
    ErrorCode.JOB_CANCEL_FAILED: ("job", 4, "手动结束对应 pid"),
    ErrorCode.INTERNAL_ERROR: ("any", 4, "附带堆栈，请反馈日志文件"),
    ErrorCode.CANCELLED: ("any", 130, "任务已取消"),
}


def exit_code_for(code: ErrorCode) -> int:
    return ERROR_META[code][1]


class HMError(Exception):
    def __init__(
        self,
        code: ErrorCode,
        message: str,
        hint: Optional[str] = None,
        cause: Optional[BaseException] = None,
    ) -> None:
        super().__init__(message)
        self.code = code
        self.message = message
        self._hint = hint
        self.cause = cause
        stage, exit_code, default_hint = ERROR_META[code]
        self.stage = stage
        self.exit_code = exit_code
        self.hint = hint if hint is not None else default_hint

    def to_dict(self) -> dict:
        return {
            "code": self.code.value,
            "message": self.message,
            "stage": self.stage,
            "hint": self.hint,
        }
