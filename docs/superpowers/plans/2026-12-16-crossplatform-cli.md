# HighlightMoment 跨平台 CLI Implementation Plan

> **⚠️ 历史归档**：本实施计划对应的旧版 Python `highlightmoment-cli/` 已从仓库移除，由免 Python 单文件 Rust CLI `cliphoop-cli` 取代（源码位于 `cross/crates/cliphoop-cli/`，AI Agent Skill 位于 `skills/cliphoop-cli/`）。保留本文档仅作历史记录。

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在仓库内新增自包含的 `highlightmoment-cli/` 目录，提供一套 Python CLI，在 Windows 和 macOS 上本地完成篮球录像的进球检测、剪辑和缩略图输出，并以 JSON + 固定错误码 + 日志文件的形式供 agent 调用。

**Architecture:** Python 3.10+ 单入口 `hm.py`，内部按 `config` / `tracking` / `logic` / `models` / `video` / `analyzer` / `cli` 分层。YOLO 模型以 ONNX 形式通过 ONNX Runtime 推理（自动选择本机最优 provider），OpenCV 读帧，`imageio-ffmpeg` 附带静态 ffmpeg 负责切片和抽帧。识别逻辑从 `VideoAnalysisSDK` 的 Swift 源码逐行移植：双阶段穿框状态机、sensitivity 参数、Kalman/ByteTrack/OC-SORT 追踪、PTS 自适应采样、篮网运动验证。所有文件（代码、测试、文档、模型清单、导出脚本）只放在 `highlightmoment-cli/` 内。

**Tech Stack:** Python 3.10+、ONNX Runtime、NumPy、OpenCV（`opencv-python-headless`）、`imageio-ffmpeg`、pytest。

**Spec:** `docs/superpowers/specs/2026-12-16-crossplatform-cli-design.md`

## Global Constraints

- 所有 CLI 相关文件位于 `highlightmoment-cli/` 内；不修改仓库根目录的 `models/`、`VideoAnalysisSDK/`、`HighlightMoment/` 或其它现有文件。
- 入口固定为 `hm.py`：macOS 用 `python3 hm.py ...` / `.venv/bin/python hm.py ...`，Windows 用 `py -3 hm.py ...` / `.venv\Scripts\python.exe hm.py ...`。
- `hm.py` 启动时把 stdout/stderr 重配为 UTF-8。
- stdout 只输出最终 JSON；进度、日志写 stderr 和日志文件。
- 错误码只能使用 `errors.py` 的 `ErrorCode` 枚举；告警只能使用 `WarningCode` 枚举；禁止自由字符串错误码。
- 退出码：0 成功，2 输入错误，3 模型错误，4 运行错误，130 取消。
- 每次 `analyze` 在 `<out>/logs/analyze-<YYYYMMDD-HHMMSS>.log` 写日志，日志路径写入结果 JSON 的 `summary.log`。
- 推理 provider 自动探测：macOS `mps`（CoreML EP `MLComputeUnits=CPUAndGPU`，走 Metal GPU）→ `coreml`（默认 All）→ `CPU`；Windows `CUDA → DirectML → CPU`；`--provider` 强制指定不可用时直接报错。
- 模型文件 `models/yolo26s_3cls_mix_20261213.onnx` 不在 git 中；`models/manifest.json` 记录文件名、sha256、下载地址、大小。
- 识别结果与 Swift 版对齐即可：事件时间允许 ±1 秒或一个采样窗口的差异。
- 第一版不做：球员分组/ReID/pose、云端推理、GUI、pip 包/独立 exe。
- 运行依赖：`onnxruntime`、`numpy`、`opencv-python-headless`、`imageio-ffmpeg`；开发依赖（`requirements-dev.txt`）：`pytest`、`ultralytics`、`onnx`。

## Review Focus

1. 含中文、空格、特殊字符的视频路径和输出目录在 Windows 与 macOS 上都能正确解析、读写和写入 UTF-8 JSON（CLI 测试覆盖）。
2. 模型缺失、校验失败、离线（`--no-download`）时给出固定错误码与可执行 hint，而不是裸异常（registry 测试覆盖）。
3. 旋转元数据 / 显式 `--rotate180`、非常规帧率、`--start/--end` 越界、极短视频能正确处理或报 `INVALID_TIME_RANGE`（reader/analyzer 测试覆盖）。
4. 自动 provider 降级记录 `PROVIDER_FALLBACK` 告警；强制 provider 不可用报 `PROVIDER_UNAVAILABLE`；macOS 默认选 `mps`（CoreML GPU/Metal）失败降级 `coreml`→`cpu`（runtime/doctor 测试覆盖）。
5. 长任务日志按间隔限流，后台任务失败/取消时 `status`/`wait` 返回固定错误码并清理临时输出（logging/jobs 测试覆盖）。

---

### Task 1: 项目骨架、错误码枚举与 CLI 错误契约

**Files:**
- Create: `highlightmoment-cli/hm.py`
- Create: `highlightmoment-cli/src/highlightmoment_cli/__init__.py`
- Create: `highlightmoment-cli/src/highlightmoment_cli/errors.py`
- Create: `highlightmoment-cli/src/highlightmoment_cli/cli.py`
- Create: `highlightmoment-cli/requirements.txt`
- Create: `highlightmoment-cli/requirements-dev.txt`
- Create: `highlightmoment-cli/scripts/run_tests.py`
- Test: `highlightmoment-cli/tests/unit/test_errors.py`
- Test: `highlightmoment-cli/tests/unit/test_cli_contract.py`

**Interfaces:**
- Produces:
  - `errors.ErrorCode(str, Enum)`、`errors.WarningCode(str, Enum)`、`errors.ERROR_META: dict[ErrorCode, tuple[str, int, str]]`、`errors.HMError(code, message, hint=None, cause=None)`（属性 `code` / `message` / `stage` / `hint` / `exit_code`，方法 `to_dict() -> dict`）、`errors.exit_code_for(code) -> int`。
  - `cli.main(argv: list[str] | None = None) -> int`。
  - `hm.py` 作为脚本入口，把 `src/` 加入 `sys.path` 并强制 UTF-8 输出。

- [ ] **Step 1: 写失败测试 `tests/unit/test_errors.py`**

```python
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
```

- [ ] **Step 2: 运行测试确认失败**

Run: `cd highlightmoment-cli && python -m pytest tests/unit/test_errors.py -v`
Expected: FAIL，`ModuleNotFoundError: No module named 'highlightmoment_cli'`

- [ ] **Step 3: 写 `errors.py`**

```python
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
```

- [ ] **Step 4: 写 `hm.py`、`__init__.py`、`cli.py` 骨架**

`hm.py`:

```python
#!/usr/bin/env python3
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
SRC = ROOT / "src"
if str(SRC) not in sys.path:
    sys.path.insert(0, str(SRC))

for _stream in (sys.stdout, sys.stderr):
    if hasattr(_stream, "reconfigure"):
        _stream.reconfigure(encoding="utf-8", errors="replace")

from highlightmoment_cli.cli import main

if __name__ == "__main__":
    sys.exit(main())
```

`src/highlightmoment_cli/__init__.py`:

```python
__version__ = "0.1.0"
```

`src/highlightmoment_cli/cli.py`（本任务只实现 `version` 和统一错误出口，其余子命令在 Task 12 补齐）：

```python
from __future__ import annotations

import argparse
import json
import platform
import sys
from typing import Optional

from . import __version__
from .errors import HMError, ErrorCode


class _Parser(argparse.ArgumentParser):
    def error(self, message: str) -> None:  # type: ignore[override]
        raise HMError(ErrorCode.INVALID_ARGUMENT, message)


def _add_json(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--json", action="store_true", help="以 JSON 输出")


def build_parser() -> argparse.ArgumentParser:
    parser = _Parser(prog="hm.py", description="HighlightMoment cross-platform CLI")
    sub = parser.add_subparsers(dest="command", required=True)

    p_version = sub.add_parser("version", help="显示版本信息")
    _add_json(p_version)

    p_analyze = sub.add_parser("analyze", help="分析视频并剪辑进球")
    p_analyze.add_argument("video")
    _add_json(p_analyze)
    return parser


def _emit(payload: dict, json_mode: bool) -> None:
    if json_mode:
        print(json.dumps(payload, ensure_ascii=False))
    else:
        print(json.dumps(payload, ensure_ascii=False, indent=2))


def _run(args: argparse.Namespace) -> int:
    if args.command == "version":
        _emit(
            {
                "name": "highlightmoment-cli",
                "version": __version__,
                "python": platform.python_version(),
                "platform": sys.platform,
            },
            args.json,
        )
        return 0
    raise HMError(ErrorCode.INVALID_ARGUMENT, f"unknown command: {args.command}")


def main(argv: Optional[list[str]] = None) -> int:
    raw_argv = list(sys.argv[1:] if argv is None else argv)
    json_mode = "--json" in raw_argv
    try:
        args = build_parser().parse_args(raw_argv)
        json_mode = bool(getattr(args, "json", json_mode))
        return _run(args)
    except HMError as err:
        print(f"[{err.code.value}] {err.message}", file=sys.stderr)
        print(f"hint: {err.hint}", file=sys.stderr)
        if json_mode:
            print(json.dumps({"ok": False, "error": err.to_dict()}, ensure_ascii=False))
        return err.exit_code
    except KeyboardInterrupt:
        err = HMError(ErrorCode.CANCELLED, "cancelled by user")
        if json_mode:
            print(json.dumps({"ok": False, "error": err.to_dict()}, ensure_ascii=False))
        return 130
    except Exception as exc:  # noqa: BLE001
        err = HMError(ErrorCode.INTERNAL_ERROR, f"{type(exc).__name__}: {exc}", cause=exc)
        print(f"[{err.code.value}] {err.message}", file=sys.stderr)
        if json_mode:
            print(json.dumps({"ok": False, "error": err.to_dict()}, ensure_ascii=False))
        return err.exit_code
```

`requirements.txt`：

```text
onnxruntime>=1.17
numpy>=1.26
opencv-python-headless>=4.9
imageio-ffmpeg>=0.5
```

`requirements-dev.txt`：

```text
-r requirements.txt
pytest>=8.0
ultralytics>=8.0
onnx>=1.15
```

`scripts/run_tests.py`（Windows / macOS 通用的 Python 测试入口，不依赖 bash）：

```python
#!/usr/bin/env python3
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
raise SystemExit(
    subprocess.call([sys.executable, "-m", "pytest", "tests/unit", "-v", *sys.argv[1:]], cwd=ROOT)
)
```

- [ ] **Step 5: 写 CLI 契约测试 `tests/unit/test_cli_contract.py`**

```python
import json
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HM = ROOT / "hm.py"


def run_cli(*args: str):
    env = dict(os.environ)
    env["PYTHONPATH"] = str(ROOT / "src")
    return subprocess.run(
        [sys.executable, str(HM), *args],
        capture_output=True,
        text=True,
        encoding="utf-8",
        env=env,
    )


def test_version_json():
    proc = run_cli("version", "--json")
    assert proc.returncode == 0
    payload = json.loads(proc.stdout)
    assert payload["name"] == "highlightmoment-cli"
    assert payload["version"] == "0.1.0"


def test_invalid_argument_returns_code_2_with_json_error():
    proc = run_cli("analyze", "--not-a-flag", "--json")
    assert proc.returncode == 2
    payload = json.loads(proc.stdout)
    assert payload["ok"] is False
    assert payload["error"]["code"] == "INVALID_ARGUMENT"
    assert payload["error"]["stage"] == "validate"
    assert proc.stderr.strip()


def test_missing_command_returns_code_2():
    proc = run_cli("--json")
    assert proc.returncode == 2
    assert json.loads(proc.stdout)["error"]["code"] == "INVALID_ARGUMENT"
```

- [ ] **Step 6: 运行测试确认通过**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_errors.py tests/unit/test_cli_contract.py -v`
Expected: PASS

- [ ] **Step 7: 提交**

```bash
cd /Users/grifftwu/IdeaProjects/HighlightMoment
git add highlightmoment-cli
git commit -m "feat(cli): scaffold cross-platform CLI with fixed error enum"
```

---

### Task 2: 日志子系统

**Files:**
- Create: `highlightmoment-cli/src/highlightmoment_cli/logging_utils.py`
- Test: `highlightmoment-cli/tests/unit/test_logging_utils.py`

**Interfaces:**
- Produces:
  - `logging_utils.HMLogger(log_path: Path, level: str = "info", jsonl: bool = False, stream=None)`；属性 `log_path: Path`；方法 `debug/info/warn/error(module: str, message: str, **fields)`、`close()`。
  - `logging_utils.create_run_logger(out_dir: Path, level: str = "info", log_file: Path | None = None, jsonl: bool = False) -> HMLogger`。
  - `logging_utils.ProgressThrottle(min_interval: float = 5.0)`；方法 `should_log(timestamp: float) -> bool`。

- [ ] **Step 1: 写失败测试 `tests/unit/test_logging_utils.py`**

```python
import json
from pathlib import Path

from highlightmoment_cli.logging_utils import (
    HMLogger,
    ProgressThrottle,
    create_run_logger,
)


def test_creates_run_log_in_out_dir(tmp_path: Path):
    logger = create_run_logger(tmp_path)
    logger.info("analyzer", "started", frame_skip=3)
    logger.close()
    assert logger.log_path.parent == tmp_path / "logs"
    assert logger.log_path.name.startswith("analyze-")
    assert logger.log_path.suffix == ".log"
    text = logger.log_path.read_text(encoding="utf-8")
    assert "[INFO] [analyzer] started" in text
    assert "frame_skip=3" in text


def test_level_filter_and_error_stack(tmp_path: Path):
    log_file = tmp_path / "x.log"
    logger = HMLogger(log_file, level="warn")
    logger.info("m", "hidden")
    logger.warn("m", "shown")
    try:
        raise ValueError("boom")
    except ValueError as exc:
        logger.error("m", "failed", exc=exc)
    logger.close()
    text = log_file.read_text(encoding="utf-8")
    assert "hidden" not in text
    assert "shown" in text
    assert "Traceback" in text


def test_jsonl_format(tmp_path: Path):
    log_file = tmp_path / "x.jsonl"
    logger = HMLogger(log_file, jsonl=True)
    logger.info("analyzer", "progress", progress=0.5)
    logger.close()
    row = json.loads(log_file.read_text(encoding="utf-8").strip())
    assert row["level"] == "INFO"
    assert row["module"] == "analyzer"
    assert row["message"] == "progress"
    assert row["progress"] == 0.5
    assert "ts" in row


def test_progress_throttle():
    throttle = ProgressThrottle(min_interval=5.0)
    assert throttle.should_log(0.0) is True
    assert throttle.should_log(1.0) is False
    assert throttle.should_log(5.0) is True
    assert throttle.should_log(6.0) is False
```

- [ ] **Step 2: 运行测试确认失败**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_logging_utils.py -v`
Expected: FAIL，`ModuleNotFoundError`

- [ ] **Step 3: 实现 `logging_utils.py`**

```python
from __future__ import annotations

import json
import sys
import traceback
from datetime import datetime, timezone
from pathlib import Path
from typing import Optional

_LEVELS = {"debug": 10, "info": 20, "warn": 30, "error": 40}


class HMLogger:
    def __init__(
        self,
        log_path: Path,
        level: str = "info",
        jsonl: bool = False,
        stream=None,
    ) -> None:
        if level not in _LEVELS:
            raise ValueError(f"unknown log level: {level}")
        self.log_path = Path(log_path)
        self.log_path.parent.mkdir(parents=True, exist_ok=True)
        self._level = _LEVELS[level]
        self._jsonl = jsonl
        self._stream = stream if stream is not None else sys.stderr
        self._fp = self.log_path.open("a", encoding="utf-8")

    def close(self) -> None:
        if not self._fp.closed:
            self._fp.close()

    def _write(self, level_name: str, module: str, message: str, fields: dict) -> None:
        if _LEVELS[level_name] < self._level:
            return
        ts = datetime.now(timezone.utc).isoformat(timespec="milliseconds")
        if self._jsonl:
            row = {
                "ts": ts,
                "level": level_name.upper(),
                "module": module,
                "message": message,
                **fields,
            }
            line = json.dumps(row, ensure_ascii=False, default=str)
        else:
            extra = " ".join(f"{k}={v}" for k, v in fields.items())
            line = f"{ts} [{level_name.upper()}] [{module}] {message}"
            if extra:
                line += f" {extra}"
        self._fp.write(line + "\n")
        self._fp.flush()

    def debug(self, module: str, message: str, **fields) -> None:
        self._write("debug", module, message, fields)

    def info(self, module: str, message: str, **fields) -> None:
        self._write("info", module, message, fields)

    def warn(self, module: str, message: str, **fields) -> None:
        self._write("warn", module, message, fields)

    def error(self, module: str, message: str, exc: Optional[BaseException] = None, **fields) -> None:
        if exc is not None:
            fields = {**fields, "error": f"{type(exc).__name__}: {exc}"}
            message = f"{message}\n{traceback.format_exc()}"
        self._write("error", module, message, fields)


class ProgressThrottle:
    def __init__(self, min_interval: float = 5.0) -> None:
        self._min_interval = min_interval
        self._last: Optional[float] = None

    def should_log(self, timestamp: float) -> bool:
        if self._last is None or timestamp - self._last >= self._min_interval:
            self._last = timestamp
            return True
        return False


def create_run_logger(
    out_dir: Path,
    level: str = "info",
    log_file: Optional[Path] = None,
    jsonl: bool = False,
) -> HMLogger:
    if log_file is None:
        stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
        log_file = Path(out_dir) / "logs" / f"analyze-{stamp}.log"
    return HMLogger(Path(log_file), level=level, jsonl=jsonl)
```

- [ ] **Step 4: 运行测试确认通过**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_logging_utils.py -v`
Expected: PASS

- [ ] **Step 5: 提交**

```bash
git add highlightmoment-cli/src/highlightmoment_cli/logging_utils.py highlightmoment-cli/tests/unit/test_logging_utils.py
git commit -m "feat(cli): add structured logging with run log files"
```

---

### Task 3: 领域模型与配置

**Files:**
- Create: `highlightmoment-cli/src/highlightmoment_cli/domain.py`
- Create: `highlightmoment-cli/src/highlightmoment_cli/config.py`
- Test: `highlightmoment-cli/tests/unit/test_domain.py`
- Test: `highlightmoment-cli/tests/unit/test_config.py`

**Interfaces:**
- Produces:
  - `domain.BoundingBox(x, y, width, height)`（属性 `center_x`/`center_y`/`min_x`/`max_x`/`min_y`/`max_y`，方法 `iou(other)`、`contains(x, y)`）。
  - `domain.DetectedObject(label, confidence, bbox)`。
  - `domain.GoalVerdict(str, Enum)`：`MADE="made"`、`AMBIGUOUS="ambiguous"`、`MISSED="missed"`。
  - `domain.GoalStage2Outcome(str, Enum)`：`BALL_LOST="ballLost"`、`INSUFFICIENT_FRAMES="insufficientFrames"`、`INSUFFICIENT_DROP="insufficientDrop"`、`TRACK_BROKEN="trackBroken"`、`REBOUND="rebound"`、`LATERAL_EXIT="lateralExit"`、`DRIFT_EXCEEDED="driftExceeded"`、`CONFIRMED="confirmed"`。
  - `domain.GoalEvidence`、`domain.CalibratingEvent`、`domain.CalibratedEvent`、`domain.DetectedEvent`。
  - `config.SensitivityParams`、`config.sensitivity_params(mode: str) -> SensitivityParams`、`config.InferenceConfig`、`config.AnalysisConfig`、`config.ClipConfig`。

- [ ] **Step 1: 写失败测试 `tests/unit/test_domain.py`**

```python
import pytest

from highlightmoment_cli.domain import BoundingBox, DetectedObject


def test_bounding_box_geometry():
    box = BoundingBox(x=0.4, y=0.1, width=0.2, height=0.05)
    assert box.center_x == pytest.approx(0.5)
    assert box.center_y == pytest.approx(0.125)
    assert box.max_x == pytest.approx(0.6)
    assert box.max_y == pytest.approx(0.15)
    assert box.contains(0.5, 0.125) is True
    assert box.contains(0.1, 0.125) is False


def test_bounding_box_iou():
    a = BoundingBox(0.0, 0.0, 0.2, 0.2)
    b = BoundingBox(0.1, 0.0, 0.2, 0.2)
    assert a.iou(b) == pytest.approx(1 / 3)
    assert a.iou(BoundingBox(0.5, 0.5, 0.1, 0.1)) == 0.0


def test_detected_object_construction():
    obj = DetectedObject(label="ball", confidence=0.9, bbox=BoundingBox(0, 0, 0.1, 0.1))
    assert obj.label == "ball"
    assert obj.confidence == 0.9
```

- [ ] **Step 2: 写失败测试 `tests/unit/test_config.py`**

```python
import pytest

from highlightmoment_cli.config import (
    AnalysisConfig,
    ClipConfig,
    InferenceConfig,
    sensitivity_params,
)


def test_swift_default_values_match():
    cfg = AnalysisConfig()
    assert cfg.inference_config.confidence_threshold == pytest.approx(0.15)
    assert cfg.inference_config.nms_threshold == pytest.approx(0.45)
    assert cfg.inference_config.max_detections == 100
    assert cfg.frame_skip == 3
    assert cfg.calibration_frames == 30
    assert cfg.event_window == pytest.approx(2.5)
    assert cfg.event_cooldown == pytest.approx(2.5)
    assert cfg.sensitivity == "balanced"
    assert cfg.ball_tracker == "ocSort"
    assert cfg.periodic_recalibration_interval == pytest.approx(60.0)
    assert cfg.rotate180 is False
    assert cfg.emit_ambiguous_goals is False
    assert cfg.net_motion_verification is False
    assert cfg.net_motion_threshold == pytest.approx(0.012)
    assert cfg.net_motion_confirm_threshold == pytest.approx(0.02)
    assert cfg.target_zone_height == pytest.approx(0.06)
    assert cfg.target_zone_below_height == pytest.approx(0.08)
    assert "rim" in cfg.target_labels
    assert "basketball" in cfg.object_labels
    clip = ClipConfig()
    assert clip.lead_time == pytest.approx(4.0)
    assert clip.trail_time == pytest.approx(2.0)
    assert clip.max_concurrent_exports == 2
    assert clip.export_timeout == pytest.approx(120.0)
    assert clip.include_timestamp_in_filename is True


def test_sensitivity_params_match_swift():
    strict = sensitivity_params("strict")
    assert strict.entry_inset_ratio == pytest.approx(0.10)
    assert strict.max_core_u == pytest.approx(0.28)
    assert strict.max_drift_factor == pytest.approx(0.38)
    assert strict.max_drift_ratio == pytest.approx(1.45)
    assert strict.min_drop_factor == pytest.approx(0.65)
    assert strict.min_drop_floor == pytest.approx(0.016)
    assert strict.enable_net_only_fallback is False
    assert strict.entry_proximity_factor == pytest.approx(0.30)

    balanced = sensitivity_params("balanced")
    assert balanced.entry_inset_ratio == pytest.approx(0.05)
    assert balanced.max_core_u == pytest.approx(0.34)
    assert balanced.max_drift_factor == pytest.approx(0.48)
    assert balanced.max_drift_ratio == pytest.approx(1.75)
    assert balanced.min_drop_factor == pytest.approx(0.55)
    assert balanced.min_drop_floor == pytest.approx(0.014)
    assert balanced.entry_proximity_factor == pytest.approx(0.50)

    high = sensitivity_params("highRecall")
    assert high.entry_inset_ratio == pytest.approx(-0.04)
    assert high.max_core_u == pytest.approx(0.45)
    assert high.max_drift_factor == pytest.approx(0.68)
    assert high.max_drift_ratio == pytest.approx(2.30)
    assert high.min_drop_factor == pytest.approx(0.40)
    assert high.min_drop_floor == pytest.approx(0.010)
    assert high.enable_net_only_fallback is True
    assert high.entry_proximity_factor == pytest.approx(0.80)
```

- [ ] **Step 3: 运行测试确认失败**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_domain.py tests/unit/test_config.py -v`
Expected: FAIL，`ModuleNotFoundError`

- [ ] **Step 4: 实现 `domain.py`**

```python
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
```

- [ ] **Step 5: 实现 `config.py`**

```python
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Optional

from .domain import BoundingBox


@dataclass(frozen=True)
class SensitivityParams:
    entry_inset_ratio: float
    max_core_u: float
    max_drift_factor: float
    max_drift_ratio: float
    min_drop_factor: float
    min_drop_floor: float
    enable_net_only_fallback: bool
    entry_proximity_factor: float


_PARAMS = {
    "strict": SensitivityParams(0.10, 0.28, 0.38, 1.45, 0.65, 0.016, False, 0.30),
    "balanced": SensitivityParams(0.05, 0.34, 0.48, 1.75, 0.55, 0.014, False, 0.50),
    "highRecall": SensitivityParams(-0.04, 0.45, 0.68, 2.30, 0.40, 0.010, True, 0.80),
}


def sensitivity_params(mode: str) -> SensitivityParams:
    if mode not in _PARAMS:
        raise ValueError(f"unknown sensitivity: {mode}")
    return _PARAMS[mode]


@dataclass
class InferenceConfig:
    confidence_threshold: float = 0.15
    nms_threshold: float = 0.45
    max_detections: int = 100
    label_filter: Optional[set[str]] = None


@dataclass
class AnalysisConfig:
    inference_config: InferenceConfig = field(default_factory=InferenceConfig)
    frame_skip: int = 3
    calibration_frames: int = 30
    start_time: Optional[float] = None
    end_time: Optional[float] = None
    event_window: float = 2.5
    event_cooldown: float = 2.5
    target_zone_height: float = 0.06
    target_zone_below_height: float = 0.08
    sensitivity: str = "balanced"
    ball_tracker: str = "ocSort"
    periodic_recalibration_interval: Optional[float] = 60.0
    rotate180: bool = False
    initial_calibrated_box: Optional[BoundingBox] = None
    starting_event_index: int = 0
    emit_ambiguous_goals: bool = False
    net_motion_verification: bool = False
    net_motion_threshold: float = 0.012
    net_motion_confirm_threshold: float = 0.02
    target_labels: set[str] = field(
        default_factory=lambda: {"rim", "1", "hoop", "basket", "class_1"}
    )
    object_labels: set[str] = field(
        default_factory=lambda: {"ball", "0", "basketball", "sport ball", "class_0"}
    )
    debug_mode: bool = False


@dataclass(frozen=True)
class ClipConfig:
    lead_time: float = 4.0
    trail_time: float = 2.0
    max_concurrent_exports: int = 2
    export_timeout: float = 120.0
    include_timestamp_in_filename: bool = True
    rotate180: bool = False
```

- [ ] **Step 6: 运行测试确认通过**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_domain.py tests/unit/test_config.py -v`
Expected: PASS

- [ ] **Step 7: 提交**

```bash
git add highlightmoment-cli/src/highlightmoment_cli/domain.py highlightmoment-cli/src/highlightmoment_cli/config.py highlightmoment-cli/tests/unit/test_domain.py highlightmoment-cli/tests/unit/test_config.py
git commit -m "feat(cli): add domain models and Swift-aligned config"
```

---

### Task 4: 卡尔曼滤波与球追踪器

**Files:**
- Create: `highlightmoment-cli/src/highlightmoment_cli/tracking/__init__.py`
- Create: `highlightmoment-cli/src/highlightmoment_cli/tracking/kalman.py`
- Create: `highlightmoment-cli/src/highlightmoment_cli/tracking/ball_tracker.py`
- Test: `highlightmoment-cli/tests/unit/test_kalman.py`
- Test: `highlightmoment-cli/tests/unit/test_ball_tracker.py`

**Interfaces:**
- Produces:
  - `kalman.BallAxisKalman(position, velocity=0.0)`；`predict(dt, process_noise)`、`update(measurement, measurement_noise)`；属性 `position`/`velocity`/`acceleration`/`covariance`。
  - `kalman.BallKalmanFilter(center, timestamp, process_noise=6.0, measurement_noise=0.0009)`；`predict(to)`、`update(center)`、`reset(center, timestamp, velocity)`；属性 `center`/`velocity`/`timestamp`。
  - `ball_tracker.BallTrackState(box, confidence, track_id, is_predicted, is_continuous, previous_observed_center, previous_observed_timestamp)`。
  - `ball_tracker.LegacyBallTracker` / `ByteTrackBallTracker` / `OCSortBallTracker` / `make_tracker(kind: str)`，方法 `reset()`、`update(detections: list[DetectedObject], timestamp: float, rim_center: tuple[float, float]) -> BallTrackState | None`。

- [ ] **Step 1: 写失败测试 `tests/unit/test_kalman.py`**

```python
import pytest

from highlightmoment_cli.tracking.kalman import BallKalmanFilter


def test_predict_moves_position_by_velocity():
    kf = BallKalmanFilter(center=(0.5, 0.5), timestamp=0.0)
    kf.predict(1.0)
    assert kf.center == pytest.approx((0.5, 0.5))


def test_update_pulls_center_towards_measurement():
    kf = BallKalmanFilter(center=(0.5, 0.5), timestamp=0.0)
    kf.update((0.6, 0.5))
    assert 0.5 < kf.center[0] < 0.6
    assert kf.center[1] == pytest.approx(0.5)


def test_reset_sets_velocity():
    kf = BallKalmanFilter(center=(0.5, 0.5), timestamp=0.0)
    kf.reset(center=(0.5, 0.5), timestamp=0.0, velocity=(0.0, 1.0))
    kf.predict(0.1)
    assert kf.center[1] == pytest.approx(0.6)
```

- [ ] **Step 2: 写失败测试 `tests/unit/test_ball_tracker.py`**

```python
from highlightmoment_cli.domain import BoundingBox, DetectedObject
from highlightmoment_cli.tracking.ball_tracker import (
    ByteTrackBallTracker,
    LegacyBallTracker,
    OCSortBallTracker,
    make_tracker,
)


def ball(cx: float, cy: float, confidence: float = 0.90, size: float = 0.02) -> DetectedObject:
    return DetectedObject(
        label="ball",
        confidence=confidence,
        bbox=BoundingBox(cx - size / 2, cy - size / 2, size, size),
    )


RIM = (0.5, 0.10)


def test_legacy_chooses_ball_nearest_rim():
    tracker = LegacyBallTracker()
    state = tracker.update([ball(0.10, 0.60), ball(0.50, 0.15)], 0.0, RIM)
    assert state is not None
    assert state.box.center_x == 0.50
    assert state.is_continuous is False


def test_legacy_rejects_continuity_after_long_gap():
    tracker = LegacyBallTracker()
    tracker.update([ball(0.50, 0.50)], 0.0, RIM)
    continuous = tracker.update([ball(0.50, 0.52)], 0.10, RIM)
    assert continuous is not None and continuous.is_continuous is True
    after_gap = tracker.update([ball(0.50, 0.54)], 1.00, RIM)
    assert after_gap is not None and after_gap.is_continuous is False


def test_bytetrack_bridges_single_missed_frame():
    tracker = ByteTrackBallTracker()
    first = tracker.update([ball(0.50, 0.90)], 0.0, RIM)
    assert first is not None
    track_id = first.track_id
    second = tracker.update([ball(0.50, 0.85)], 0.1, RIM)
    assert second is not None and second.is_continuous is True
    assert second.track_id == track_id
    missed = tracker.update([], 0.2, RIM)
    assert missed is not None and missed.is_predicted is True
    recovered = tracker.update([ball(0.50, 0.75)], 0.3, RIM)
    assert recovered is not None
    assert recovered.is_predicted is False
    assert recovered.is_continuous is True
    assert recovered.track_id == track_id
    assert recovered.previous_observed_center == (0.50, 0.85)


def test_bytetrack_low_score_detection_keeps_track():
    tracker = ByteTrackBallTracker()
    first = tracker.update([ball(0.50, 0.90, 0.90)], 0.0, RIM)
    low = tracker.update([ball(0.50, 0.88, 0.20)], 0.1, RIM)
    assert low is not None
    assert low.is_predicted is False
    assert low.track_id == first.track_id
    assert low.is_continuous is True


def test_bytetrack_keeps_primary_ball_near_rim_with_distractor():
    tracker = ByteTrackBallTracker()
    first = tracker.update([ball(0.10, 0.70), ball(0.50, 0.20)], 0.0, RIM)
    assert first.box.center_x == 0.50
    second = tracker.update([ball(0.10, 0.70), ball(0.50, 0.25)], 0.1, RIM)
    assert second.box.center_x == 0.50


def test_ocsort_reacquires_track_after_misses():
    tracker = OCSortBallTracker()
    first = tracker.update([ball(0.50, 0.90)], 0.0, RIM)
    tracker.update([ball(0.50, 0.85)], 0.1, RIM)
    missed1 = tracker.update([], 0.2, RIM)
    missed2 = tracker.update([], 0.3, RIM)
    assert missed1.is_predicted is True
    assert missed2.is_predicted is True
    recovered = tracker.update([ball(0.50, 0.70)], 0.4, RIM)
    assert recovered.is_predicted is False
    assert recovered.track_id == first.track_id
    assert recovered.is_continuous is True


def test_factory_kinds():
    assert isinstance(make_tracker("legacy"), LegacyBallTracker)
    assert isinstance(make_tracker("byteTrack"), ByteTrackBallTracker)
    assert isinstance(make_tracker("ocSort"), OCSortBallTracker)
```

- [ ] **Step 3: 运行测试确认失败**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_kalman.py tests/unit/test_ball_tracker.py -v`
Expected: FAIL，`ModuleNotFoundError`

- [ ] **Step 4: 实现 `tracking/kalman.py`（逐行移植 `BallKalmanFilter.swift`）**

```python
from __future__ import annotations

from typing import Sequence


def _matmul(a: list[list[float]], b: list[list[float]]) -> list[list[float]]:
    return [
        [sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)]
        for i in range(3)
    ]


def _transpose(a: list[list[float]]) -> list[list[float]]:
    return [[a[j][i] for j in range(3)] for i in range(3)]


class BallAxisKalman:
    def __init__(self, position: float, velocity: float = 0.0) -> None:
        self.position = position
        self.velocity = velocity
        self.acceleration = 0.0
        self.covariance = [
            [1e-4, 0.0, 0.0],
            [0.0, 0.25, 0.0],
            [0.0, 0.0, 4.0],
        ]

    def predict(self, dt: float, process_noise: float) -> None:
        if dt <= 0:
            return
        dt2 = dt * dt
        dt3 = dt2 * dt
        dt4 = dt3 * dt
        dt5 = dt4 * dt
        self.position += self.velocity * dt + 0.5 * self.acceleration * dt2
        self.velocity += self.acceleration * dt
        transition = [
            [1.0, dt, 0.5 * dt2],
            [0.0, 1.0, dt],
            [0.0, 0.0, 1.0],
        ]
        self.covariance = _matmul(_matmul(transition, self.covariance), _transpose(transition))
        noise = [
            [dt5 / 20, dt4 / 8, dt3 / 6],
            [dt4 / 8, dt3 / 3, dt2 / 2],
            [dt3 / 6, dt2 / 2, dt],
        ]
        for i in range(3):
            for j in range(3):
                self.covariance[i][j] += process_noise * noise[i][j]
        self._symmetrize()

    def update(self, measurement: float, measurement_noise: float) -> None:
        innovation = self.covariance[0][0] + measurement_noise
        if innovation <= 1e-12:
            return
        k0 = self.covariance[0][0] / innovation
        k1 = self.covariance[1][0] / innovation
        k2 = self.covariance[2][0] / innovation
        residual = measurement - self.position
        self.position += k0 * residual
        self.velocity += k1 * residual
        self.acceleration += k2 * residual
        first_row = list(self.covariance[0])
        for j in range(3):
            self.covariance[0][j] -= k0 * first_row[j]
            self.covariance[1][j] -= k1 * first_row[j]
            self.covariance[2][j] -= k2 * first_row[j]
        self._symmetrize()

    def _symmetrize(self) -> None:
        for i in range(3):
            for j in range(i + 1, 3):
                value = (self.covariance[i][j] + self.covariance[j][i]) * 0.5
                self.covariance[i][j] = value
                self.covariance[j][i] = value


class BallKalmanFilter:
    def __init__(
        self,
        center: tuple[float, float],
        timestamp: float,
        process_noise: float = 6.0,
        measurement_noise: float = 0.0009,
    ) -> None:
        self._x = BallAxisKalman(center[0])
        self._y = BallAxisKalman(center[1])
        self.timestamp = timestamp
        self._process_noise = process_noise
        self._measurement_noise = measurement_noise

    def predict(self, to: float) -> None:
        dt = to - self.timestamp
        if dt <= 0:
            return
        self._x.predict(dt, self._process_noise)
        self._y.predict(dt, self._process_noise)
        self.timestamp = to

    def update(self, center: tuple[float, float]) -> None:
        self._x.update(center[0], self._measurement_noise)
        self._y.update(center[1], self._measurement_noise)

    @property
    def center(self) -> tuple[float, float]:
        return (self._x.position, self._y.position)

    @property
    def velocity(self) -> tuple[float, float]:
        return (self._x.velocity, self._y.velocity)

    def reset(self, center: tuple[float, float], timestamp: float, velocity: tuple[float, float]) -> None:
        self._x = BallAxisKalman(center[0], velocity[0])
        self._y = BallAxisKalman(center[1], velocity[1])
        self.timestamp = timestamp
```

- [ ] **Step 5: 实现 `tracking/ball_tracker.py`（逐行移植 `BallTracker.swift`、`LegacyBallTracker.swift`、`ByteTrackBallTracker.swift`、`OCSortBallTracker.swift`）**

关键要求（与 Swift 完全一致）：
- `BallTrackState` 用 dataclass，`box: BoundingBox`；`previous_observed_center: tuple[float, float] | None`、`previous_observed_timestamp: float | None`。
- `BallTrack.predicted_box()`：用滤波中心 + `last_box` 尺寸还原；`movement_gate(ts)`：`min(0.18, max(0.10, speed * dt * 1.5 + 0.04))`，`dt = max(0.01, ts - last_observed_timestamp)`。
- `BallAssociation.greedy`：对每个检测与候选计算 IoU 与预测中心距离，`iou >= min_iou or distance <= gate` 才入候选；分数 `iou + direction_bonus * max(0, cosine)`；按分数降序贪心一对一匹配。IoU 用 `BoundingBox.iou`。检测按键升序遍历，候选按 `track_id` 升序传入，保证 tie 顺序稳定。
- `LegacyBallTracker`：无检测返回 `None`；多个检测取离 `rim_center` 最近者；`is_continuous = last_center is not None and 0 < dt < 0.5 and jump_distance < 0.18`；`track_id=1`；`previous_observed_center=last_center`，`previous_observed_timestamp=last_timestamp if last_center is not None else None`。
- `ByteTrackBallTracker`：常量 `high_score_threshold=0.30`、`low_score_threshold=0.10`、`high_iou_threshold=0.10`、`low_iou_threshold=0.05`、`max_lost_time=0.60`、`max_continuity_gap=0.50`。先 prune（`timestamp - last_observed_timestamp > max_lost_time`），再 predict 全部轨迹；高分检测关联全部轨迹，低分检测只补给未匹配轨迹，未匹配高分检测建新轨迹（新轨迹状态 `previous_observed_center=None`、`previous_observed_timestamp=None`），其余轨迹 `missed_frames += 1` 并输出 `is_predicted=True` 状态（`previous_observed_center=last_observed_center`、`previous_observed_timestamp=last_observed_timestamp`）；匹配成功时状态里的 previous 字段取更新前的观测值；最后 `select_primary_state` 优先从 `observed_ids` 里选离篮筐最近者（若 `observed_ids` 为空则从全部 states 选）。
- `OCSortBallTracker`：常量 `min_iou_threshold=0.05`、`direction_bonus=0.20`、`max_lost_time=0.60`、`max_continuity_gap=0.50`。关联使用 `direction_bonus`；若轨迹 `missed_frames > 0`（丢失后重现）且 `gap > 0`，用 `(observation.center - previous_center) / gap` 作为速度调用 `filter.reset(previous_center, previous_timestamp, observed_velocity)` 再 `predict(timestamp)`，然后 `filter.update(observation.center)`。新轨迹/匹配/预测状态的 `previous_observed_*` 规则与 ByteTrack 相同。
- `make_tracker(kind)` 映射 `"legacy"` / `"byteTrack"` / `"ocSort"`，未知值抛 `ValueError`。

- [ ] **Step 6: 运行测试确认通过**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_kalman.py tests/unit/test_ball_tracker.py -v`
Expected: PASS

- [ ] **Step 7: 提交**

```bash
git add highlightmoment-cli/src/highlightmoment_cli/tracking highlightmoment-cli/tests/unit/test_kalman.py highlightmoment-cli/tests/unit/test_ball_tracker.py
git commit -m "feat(cli): port ball Kalman filter and trackers from Swift SDK"
```

---

### Task 5: 分析逻辑服务（校准与区域）

**Files:**
- Create: `highlightmoment-cli/src/highlightmoment_cli/logic/__init__.py`
- Create: `highlightmoment-cli/src/highlightmoment_cli/logic/analysis_logic.py`
- Test: `highlightmoment-cli/tests/unit/test_analysis_logic_calibration.py`

**Interfaces:**
- Consumes: `config.AnalysisConfig`、`config.sensitivity_params`、`domain.BoundingBox/DetectedObject/CalibratingEvent/CalibratedEvent`、`tracking.ball_tracker.make_tracker`。
- Produces: `analysis_logic.AnalysisLogicService(config: AnalysisConfig, log_callback=None)`；属性 `is_calibrated`、`locked_rim_box`、`needs_followup_rim_check`、`should_use_dense_sampling`、`last_missed_evidence`、`last_missed_at`；方法 `process_frame(objects, timestamp) -> AnalysisEvent | None`、`check_periodic_rim_recalibration(objects, timestamp)`、`flush_pending_goal(timestamp)`（Task 6 完成）。

- [ ] **Step 1: 写失败测试 `tests/unit/test_analysis_logic_calibration.py`**

```python
import pytest

from highlightmoment_cli.config import AnalysisConfig
from highlightmoment_cli.domain import BoundingBox, CalibratedEvent, CalibratingEvent, DetectedObject
from highlightmoment_cli.logic.analysis_logic import AnalysisLogicService


def obj(label: str, box: BoundingBox, confidence: float = 0.9) -> DetectedObject:
    return DetectedObject(label=label, confidence=confidence, bbox=box)


def rim(x: float = 0.4, y: float = 0.1, w: float = 0.2, h: float = 0.05, confidence: float = 0.9):
    return obj("rim", BoundingBox(x, y, w, h), confidence)


def test_calibration_collects_median_after_required_frames():
    cfg = AnalysisConfig(calibration_frames=3, periodic_recalibration_interval=None)
    service = AnalysisLogicService(cfg)
    assert not service.is_calibrated
    assert isinstance(service.process_frame([rim(0.40, 0.10)], 0.0), CalibratingEvent)
    assert isinstance(service.process_frame([rim(0.42, 0.12)], 0.1), CalibratingEvent)
    event = service.process_frame([rim(0.44, 0.14)], 0.2)
    assert isinstance(event, CalibratedEvent)
    assert service.is_calibrated
    assert service.locked_rim_box.x == pytest.approx(0.42)
    assert service.locked_rim_box.y == pytest.approx(0.12)


def test_initial_calibrated_box_skips_calibration():
    box = BoundingBox(0.40, 0.10, 0.20, 0.05)
    cfg = AnalysisConfig(initial_calibrated_box=box, periodic_recalibration_interval=None)
    service = AnalysisLogicService(cfg)
    assert service.is_calibrated
    assert service.locked_rim_box == box
    assert service.needs_followup_rim_check is True


def test_zones_match_swift_geometry():
    box = BoundingBox(0.40, 0.10, 0.20, 0.05)
    cfg = AnalysisConfig(
        sensitivity="balanced",
        initial_calibrated_box=box,
        periodic_recalibration_interval=None,
    )
    service = AnalysisLogicService(cfg)
    # balanced: entryInsetRatio=0.05, entryProximityFactor=0.50, targetZoneHeight=0.06
    # entryAboveHeight = max(0.06, 0.05*2) = 0.10
    tz = service._target_zone
    assert tz.min_x == pytest.approx(0.41)
    assert tz.min_y == pytest.approx(0.0)
    assert tz.width == pytest.approx(0.18)
    assert tz.height == pytest.approx(0.10 + 0.05 * 1.06)
    # proximity: margin = 0.20 * 0.50 = 0.10
    pz = service._proximity_zone
    assert pz.min_x == pytest.approx(0.30)
    assert pz.width == pytest.approx(0.40)
    assert pz.height == pytest.approx(0.10 + 0.10)
    # below zone: margin = 0.20*0.28=0.056; y starts at maxY + h*0.10
    bz = service._below_target_zone
    assert bz.min_x == pytest.approx(0.344)
    assert bz.min_y == pytest.approx(0.155)
    assert bz.height == pytest.approx(max(0.08, 0.05 * 3.5))


def test_periodic_recalibration_smooths_after_two_consistent_frames():
    box = BoundingBox(0.40, 0.10, 0.20, 0.05)
    cfg = AnalysisConfig(
        initial_calibrated_box=box,
        periodic_recalibration_interval=None,
    )
    service = AnalysisLogicService(cfg)
    moved = rim(0.43, 0.10)
    service.check_periodic_rim_recalibration([moved], 1.0)
    assert service.locked_rim_box.x == pytest.approx(0.40)
    assert service.needs_followup_rim_check is True
    service.check_periodic_rim_recalibration([moved], 2.0)
    assert service.locked_rim_box.x == pytest.approx(0.40 * 0.25 + 0.43 * 0.75)
    assert service.needs_followup_rim_check is False


def test_periodic_recalibration_ignores_tiny_and_huge_shift():
    box = BoundingBox(0.40, 0.10, 0.20, 0.05)
    service = AnalysisLogicService(AnalysisConfig(initial_calibrated_box=box, periodic_recalibration_interval=None))
    service.check_periodic_rim_recalibration([rim(0.401, 0.10)], 1.0)
    assert service.needs_followup_rim_check is False
    service.check_periodic_rim_recalibration([rim(0.80, 0.10)], 2.0)
    assert service.needs_followup_rim_check is False
```

- [ ] **Step 2: 运行测试确认失败**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_analysis_logic_calibration.py -v`
Expected: FAIL，`ModuleNotFoundError`

- [ ] **Step 3: 实现 `logic/analysis_logic.py` 的校准与区域部分**

逐行移植 `VideoAnalysisSDK/Sources/VideoAnalysisSDK/Core/Logic/AnalysisLogicService.swift` 第 50–321 行：
- 字段：`config`、`ball_tracker = make_tracker(config.ball_tracker)`、`is_calibrated`、`_calibration_buffer: list[BoundingBox]`、`_target_box`、`_target_zone`、`_proximity_zone`、`_below_target_zone`、`_pending_recalibration_box`、`needs_followup_rim_check`、`_dense_sampling_until = -10.0`、`_current_timestamp = 0.0`、`_last_rim_entry_time = -10.0`、`_last_rim_entry_pos`、`_highest_rim_entry_y`、`_min_rim_entry_normalized_offset = 1.0`、`_last_event_time = -10.0`、`_net_plunge_streak = 0`、`_net_plunge_start_y = 0.0`、`_pending_goal = None`、`last_missed_evidence = None`、`last_missed_at = None`。
- `locked_rim_box` 返回 `_target_box`；`should_use_dense_sampling` 返回 `_current_timestamp <= _dense_sampling_until`。
- 若 `config.initial_calibrated_box` 且宽高 `> 0.005`：`_update_zones(box)`、`is_calibrated = True`、`needs_followup_rim_check = True`。
- `process_frame`：设置 `_current_timestamp = timestamp`；未校准走 `_process_calibration`，否则走 `_process_event_detection`（Task 6）。
- `_process_calibration`：过滤 `label.lower() in config.target_labels`，取置信度最高者 append 到 buffer；若 `len(buffer) < config.calibration_frames` 返回 `CalibratingEvent(len(buffer), target)`；若 `>= calibration_frames` 调用 `_finalize_calibration()` 返回 `CalibratedEvent(target_box)`；否则 `None`。
- `_finalize_calibration`：对 x/y/width/height 分别求中位数（偶数取中间两数平均），生成 `BoundingBox`，`_update_zones`，`is_calibrated = True`，清空 buffer。
- `_update_zones(for locked_box)` 完全照 Swift 第 247–280 行公式，使用 `sensitivity_params(config.sensitivity)`；`entry_above_height = max(config.target_zone_height, locked_box.height * 2.0)`（`target_zone_height=0.06`、`target_zone_below_height=0.08` 已加入 Task 3 的 `AnalysisConfig`）。
- `check_periodic_rim_recalibration` 完全照 Swift 第 283–321 行：
  - 未校准或无 `target_box` 直接返回；
  - `min_conf = max(config.inference_config.confidence_threshold, 0.40)`；只取 `label.lower() in target_labels` 且 `confidence >= min_conf` 的最高置信框；
  - 无候选框 → `pending_recalibration_box = None`、`needs_followup_rim_check = False`、返回；
  - `shift = hypot(candidate.mid_x - current.mid_x, candidate.mid_y - current.mid_y)`；`shift < 0.008 or shift > 0.20` → 清空 pending、`needs_followup_rim_check = False`、返回；
  - 已有 pending 且 `hypot(candidate.mid - pending.mid) <= 0.015` → 用 `0.25 * current + 0.75 * candidate` 平滑 x/y/width/height 并 `_update_zones(smoothed)`、清空 pending、`needs_followup_rim_check = False`；已有 pending 但距离 `> 0.015` → `pending = candidate`、`needs_followup_rim_check = True`；无 pending → `pending = candidate`、`needs_followup_rim_check = True`。

- [ ] **Step 4: 运行测试确认通过**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_analysis_logic_calibration.py -v`
Expected: PASS

- [ ] **Step 5: 提交**

```bash
git add highlightmoment-cli/src/highlightmoment_cli/logic highlightmoment-cli/src/highlightmoment_cli/config.py highlightmoment-cli/tests/unit/test_analysis_logic_calibration.py
git commit -m "feat(cli): port calibration and rim zone logic"
```

---

### Task 6: 分析逻辑服务（双阶段穿框状态机）

**Files:**
- Modify: `highlightmoment-cli/src/highlightmoment_cli/logic/analysis_logic.py`
- Test: `highlightmoment-cli/tests/unit/test_analysis_logic_verdict.py`

**Interfaces:**
- Consumes: Task 4 的 `make_tracker`、Task 5 的 `AnalysisLogicService`。
- Produces: `process_frame` 的完整事件检测路径、`flush_pending_goal(timestamp) -> DetectedEvent | None`；`last_missed_evidence` / `last_missed_at`。

- [ ] **Step 1: 写失败测试 `tests/unit/test_analysis_logic_verdict.py`**

把 `VideoAnalysisSDK/Tests/VideoAnalysisSDKTests/AnalysisLogicServiceVerdictTests.swift` 的 11 个测试逐一翻译为 pytest（`ball(x, y, width=0.10)` 构造 `DetectedObject("ball", 0.95, BoundingBox(x-width/2, y-width/2, width, width))`；配置用 `AnalysisConfig(event_window=2.5, event_cooldown=0.0, sensitivity=..., periodic_recalibration_interval=None, initial_calibrated_box=BoundingBox(0.40, 0.10, 0.20, 0.05), emit_ambiguous_goals=...)`）：

```python
import pytest

from highlightmoment_cli.config import AnalysisConfig
from highlightmoment_cli.domain import BoundingBox, DetectedEvent, DetectedObject, GoalStage2Outcome, GoalVerdict
from highlightmoment_cli.logic.analysis_logic import AnalysisLogicService


def ball(x: float, y: float, width: float = 0.10) -> DetectedObject:
    return DetectedObject(
        label="ball",
        confidence=0.95,
        bbox=BoundingBox(x - width / 2, y - width / 2, width, width),
    )


def make_service(**overrides) -> AnalysisLogicService:
    params = dict(
        event_window=2.5,
        event_cooldown=0.0,
        sensitivity="balanced",
        periodic_recalibration_interval=None,
        initial_calibrated_box=BoundingBox(0.40, 0.10, 0.20, 0.05),
        emit_ambiguous_goals=True,
    )
    params.update(overrides)
    return AnalysisLogicService(AnalysisConfig(**params))


def test_made_after_stage_two():
    service = make_service()
    assert service.process_frame([ball(0.50, 0.125)], 0.00) is None
    event = None
    for t in (0.04, 0.08, 0.12):
        emitted = service.process_frame([ball(0.50, 0.32)], t)
        if emitted is not None:
            event = emitted
            break
    assert isinstance(event, DetectedEvent)
    assert event.verdict is GoalVerdict.MADE
    assert event.evidence.stage2_outcome is GoalStage2Outcome.CONFIRMED


def test_confirmation_waits_for_second_net_frame():
    service = make_service()
    assert service.process_frame([ball(0.50, 0.125)], 0.00) is None
    assert service.process_frame([ball(0.50, 0.17)], 0.08) is None
    event = service.process_frame([ball(0.50, 0.20)], 0.12)
    assert isinstance(event, DetectedEvent)
    assert event.verdict is GoalVerdict.MADE
    assert event.evidence.below_zone_frames == 2


def test_ambiguous_when_ball_disappears():
    service = make_service()
    service.process_frame([ball(0.50, 0.125)], 0.00)
    assert service.process_frame([], 0.10) is None
    event = service.process_frame([], 1.20)
    assert isinstance(event, DetectedEvent)
    assert event.verdict is GoalVerdict.AMBIGUOUS
    assert event.timestamp == pytest.approx(0.00)
    assert event.evidence.stage2_outcome is GoalStage2Outcome.INSUFFICIENT_FRAMES


def test_lateral_exit_is_missed():
    service = make_service()
    service.process_frame([ball(0.50, 0.125)], 0.00)
    for t in (0.04, 0.08, 0.12):
        assert service.process_frame([ball(0.76, 0.13)], t) is None
    assert service.last_missed_evidence.stage2_outcome is GoalStage2Outcome.LATERAL_EXIT
    assert service.process_frame([], 2.0) is None


def test_rebound_is_missed():
    service = make_service()
    service.process_frame([ball(0.50, 0.125)], 0.00)
    for i, y in enumerate((0.11, 0.09, 0.07)):
        assert service.process_frame([ball(0.50, y)], 0.04 * (i + 1)) is None
    assert service.last_missed_evidence.stage2_outcome is GoalStage2Outcome.REBOUND


def test_flush_at_video_end_returns_ambiguous():
    service = make_service()
    service.process_frame([ball(0.50, 0.125)], 0.00)
    event = service.flush_pending_goal(3.0)
    assert isinstance(event, DetectedEvent)
    assert event.verdict is GoalVerdict.AMBIGUOUS


def test_distant_ball_passing_beside_net_is_not_confirmed():
    service = make_service()
    assert service.process_frame([ball(0.50, 0.125, width=0.10)], 0.00) is None
    assert service.process_frame([ball(0.50, 0.17, width=0.04)], 0.08) is None
    assert service.process_frame([ball(0.50, 0.20, width=0.04)], 0.12) is None
    event = service.process_frame([], 1.20)
    assert isinstance(event, DetectedEvent)
    assert event.verdict is GoalVerdict.AMBIGUOUS


def test_ball_outside_rim_drifting_into_center_below_net_is_not_confirmed():
    service = make_service(sensitivity="highRecall", ball_tracker="legacy", emit_ambiguous_goals=False)
    assert service.process_frame([ball(0.35, 0.12)], 0.00) is None
    assert service.process_frame([ball(0.37, 0.145)], 0.04) is None
    assert service.process_frame([ball(0.41, 0.18)], 0.08) is None
    assert service.process_frame([ball(0.43, 0.22)], 0.12) is None
    assert service.process_frame([ball(0.45, 0.26)], 0.16) is None


def test_deep_jump_below_net_does_not_trigger_rim_crossing():
    service = make_service(sensitivity="highRecall", ball_tracker="legacy", emit_ambiguous_goals=False)
    assert service.process_frame([ball(0.50, 0.09)], 0.00) is None
    assert service.process_frame([ball(0.50, 0.45)], 0.30) is None
    assert service.process_frame([ball(0.50, 0.25)], 0.40) is None
    assert service.process_frame([ball(0.50, 0.27)], 0.44) is None


def test_dropped_without_event_when_emit_ambiguous_disabled():
    service = make_service(emit_ambiguous_goals=False)
    service.process_frame([ball(0.50, 0.125)], 0.00)
    assert service.process_frame([], 0.10) is None
    assert service.process_frame([], 1.20) is None
    assert service.last_missed_evidence.stage2_outcome is GoalStage2Outcome.INSUFFICIENT_FRAMES


def test_high_recall_fallback_made_without_stage_one():
    service = make_service(sensitivity="highRecall")
    assert service.process_frame([ball(0.50, 0.17)], 0.00) is None
    assert service.process_frame([ball(0.50, 0.19)], 0.04) is None
    assert service.process_frame([ball(0.50, 0.22)], 0.08) is None
    event = service.process_frame([ball(0.50, 0.25)], 0.12)
    assert isinstance(event, DetectedEvent)
    assert event.verdict is GoalVerdict.MADE
    assert event.evidence.stage1_passed is False
    assert event.evidence.entry_offset is None


def test_proximity_entry_catches_side_rising_ball():
    service = make_service(sensitivity="highRecall")
    assert service.process_frame([ball(0.30, 0.16)], 0.00) is None
    assert service.process_frame([ball(0.30, 0.145)], 0.04) is None
    assert service.process_frame([], 0.10) is None
    event = service.process_frame([], 1.20)
    assert isinstance(event, DetectedEvent)
    assert event.verdict is GoalVerdict.AMBIGUOUS
    assert event.timestamp == pytest.approx(0.04)


def test_rising_under_rim_underside_still_rejected():
    service = make_service(sensitivity="highRecall")
    assert service.process_frame([ball(0.50, 0.17)], 0.00) is None
    assert service.process_frame([ball(0.50, 0.145)], 0.04) is None
    assert service.process_frame([], 0.10) is None
    assert service.process_frame([], 0.65) is None


def test_ambiguous_when_window_expires_with_ball_still_visible():
    service = make_service()
    assert service.process_frame([ball(0.50, 0.125)], 0.00) is None
    event = None
    t = 0.04
    while t <= 1.20 + 1e-9:
        emitted = service.process_frame([ball(0.50, 0.125)], t)
        if emitted is not None:
            event = emitted
            break
        t = round(t + 0.04, 6)
    assert isinstance(event, DetectedEvent)
    assert event.verdict is GoalVerdict.AMBIGUOUS
    assert event.timestamp == pytest.approx(1.12)
    assert event.evidence.stage2_outcome is GoalStage2Outcome.INSUFFICIENT_FRAMES
```

- [ ] **Step 2: 运行测试确认失败**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_analysis_logic_verdict.py -v`
Expected: FAIL，事件检测返回 `None`

- [ ] **Step 3: 实现 `_process_event_detection`、`flush_pending_goal` 与辅助方法**

逐行移植 `AnalysisLogicService.swift` 第 88–129、323–738 行，保持所有常量与分支一致：
- 常量：`ambiguous_ball_loss_grace = 1.35`、`strong_evidence_frames = 3`、`min_confirmed_below_zone_frames = 2`、`min_net_to_rim_ball_width_ratio = 0.5`、`rebound_dy = -0.008`、`lateral_exit_half_width_factor = 0.9`、`drift_exit_half_width_factor = 1.5`、`max_pass_through_window = min(config.event_window, 1.10)`。
- `PendingGoal` dataclass：`entry_time`、`entry_position`、`highest_y`、`min_core_u`、`last_ball_time`、`last_above_rim_time`、`below_zone_frames=0`、`moving_up_streak=0`、`lateral_exit_streak=0`、`drift_streak=0`、`max_drop=0.0`、`max_drift=0.0`、`max_rim_ball_width_ratio=0.0`、`max_net_ball_width_ratio=0.0`、`last_confidence=0.0`。
- `_rim_plane_crossing_x(from_pt, to_pt, rim_y, min_x, max_x)` 照 Swift 第 723–737 行。
- **逐分支完整移植清单（对照 Swift 第 325–718 行，不得省略任何一项）**：
  - 入口：`pending` 超过 `ambiguous_ball_loss_grace=1.35s` 未见球 → `finish_pending(.ball_lost)`（在冷却判断之前执行）；`timestamp - last_event_time < event_cooldown` 直接返回 `None`；只取 `object_labels` 的检测；`ball_tracker.update(..., rim_center)` 返回 `None` 或 `is_predicted=True` 时不作为证据，但若 `timestamp - pending.entry_time > max_pass_through_window` 按 `below_zone_frames < strong_evidence_frames` 结算为 `INSUFFICIENT_FRAMES` 否则 `INSUFFICIENT_DROP`。
  - 轨迹量：`center`、`in_net_zone = below_target_zone.contains(center)`、`dist_to_rim`、`previous_center`、`is_continuous = track_state.is_continuous and previous_center is not None`、`dy = center.y - previous_center.y if is_continuous else 0`、`current_u = abs(center.x - rim.mid_x) / max(rim.width, 1e-4)`。
  - 自适应采样触发：`dist_to_rim < 0.30 or (center.y < 0.38 and dy < -0.02)` → `_dense_sampling_until = max(_dense_sampling_until, timestamp + 1.5)`；阶段 1 命中时再 `+1.2`。
  - 阶段 1：`entered_rim_zone = target_zone.contains(center)`；`observation_gap = timestamp - previous_observed_timestamp`（无则 `inf`）；`gap_cross_allowed = not is_continuous and previous_center is not None and 0 < observation_gap <= 1.2`；`under_rim_opening = target_zone.min_x <= center.x <= target_zone.max_x`；`below_rim_descending = center.y > rim.max_y and dy > 0`；`in_proximity_zone = proximity_zone.contains(center) and (center.y <= rim.max_y or not under_rim_opening) and not (pending_goal is not None and below_rim_descending)`；仅当 `(is_continuous or gap_cross_allowed) and previous_center is not None and center.y <= below_target_zone.max_y` 时用 `_rim_plane_crossing_x(previous_center, center, rim.mid_y, target_zone.min_x, target_zone.max_x)` 计算 `rim_cross_x`；`rising_into_underside = is_continuous and under_rim_opening and previous_center.y > rim.mid_y and center.y > rim.mid_y and dy < -0.008`。
  - 阶段 1 命中条件：`(entered_rim_zone or crossed_rim_plane or in_proximity_zone) and not rising_into_underside`。`stage1_u` 取值优先级：`entered_rim_zone` → `current_u`；否则 `rim_cross_x` → `abs(rim_cross_x - rim.mid_x)/max(rim.width, 1e-4)`；否则 `current_u`。`is_new_pending = timestamp - _last_rim_entry_time > max_pass_through_window or _pending_goal is None`：新建时初始化 `_min_rim_entry_normalized_offset=stage1_u`、`_highest_rim_entry_y=center.y`、`PendingGoal(entry_time=timestamp, entry_position=center, highest_y=center.y, min_core_u=stage1_u, last_ball_time=timestamp, last_above_rim_time=timestamp, last_confidence=track_state.confidence)`；否则同时更新全局 `_min_rim_entry_normalized_offset=min(_min_rim_entry_normalized_offset, stage1_u)`、`_highest_rim_entry_y=min(_highest_rim_entry_y if _highest_rim_entry_y is not None else center.y, center.y)`，以及 pending 的 `min_core_u=min(...)`、`highest_y=min(...)`、`last_ball_time=timestamp`，且 `center.y <= rim.max_y + rim.height*0.5` 时更新 `last_above_rim_time`。当 `is_new_pending or center.y <= rim.max_y + rim.height*0.5` 时更新 `_last_rim_entry_time=timestamp`、`_last_rim_entry_pos=center`（否则保留原筐口入筐时刻/位置）。
  - 穿网窗口到期：`pending is not None and not in_net_zone and timestamp - pending.entry_time > max_pass_through_window` → `finish_pending(INSUFFICIENT_FRAMES if below_zone_frames < strong_evidence_frames else INSUFFICIENT_DROP)`（在更新证据前执行）。
  - Pending 证据更新：`last_ball_time=timestamp`；`near_rim_area = entered_rim_zone or in_proximity_zone or crossed_rim_plane`，满足且 `center.y <= rim.max_y + rim.height*0.5` 时 `last_above_rim_time=timestamp`；`moved_up_from_previous = previous_center is not None and 0 < observation_gap < 0.5 and (center.y - previous_center.y) < -0.003`；`not_moving_up_in_net = (not is_continuous or dy >= -0.003) and not moved_up_from_previous`；`in_net_zone and not_moving_up_in_net` → `below_zone_frames += 1`；`ball_width_ratio = track_state.box.width / max(rim.width, 1e-4)`，`center.y <= rim.max_y` 时更新 `max_rim_ball_width_ratio`，`in_net_zone` 时更新 `max_net_ball_width_ratio`；`is_continuous and dy < -0.008 and abs(center.x - rim.mid_x) <= rim.width*1.5` → `moving_up_streak += 1` 否则归零；`abs(center.x - rim.mid_x) > rim.width*0.9` → `lateral_exit_streak += 1` 否则归零；`drift = abs(center.x - entry_position.x)`，`drift > rim.width*max_drift_factor and abs(center.x - rim.mid_x) > rim.width*1.5` → `drift_streak += 1` 否则归零；更新 `max_drift=max(..., drift)`、`max_drop=max(..., center.y - highest_y)`；三个 streak 任一 `>= 3` → `record_miss` 对应 `REBOUND`/`LATERAL_EXIT`/`DRIFT_EXCEEDED` + `reset_stage_two_state()` + 返回 `None`。
  - 阶段 2（仅当 `in_net_zone and _last_rim_entry_pos is not None and 0.02 <= since_entry <= max_pass_through_window`）：`top_entry_y = _highest_rim_entry_y if _highest_rim_entry_y is not None else entry_pos.y`（不要用 `or`，y 可能为 0.0）；`net_drop_y = center.y - top_entry_y`；`horizontal_drift = abs(center.x - entry_pos.x)`；`step_drop_y = max(center.y - entry_pos.y, net_drop_y*0.5, 1e-4)`；`drift_ratio = horizontal_drift/step_drop_y`；`min_required_drop = max(rim.height*min_drop_factor, min_drop_floor)`；`max_allowed_drift = rim.width*max_drift_factor`；`min_core_u = _min_rim_entry_normalized_offset`；`valid_drop = net_drop_y >= min_required_drop`；`valid_drift = horizontal_drift <= max_allowed_drift`；`valid_drift_ratio = drift_ratio <= max_drift_ratio`；`passed_through_core = min_core_u <= max_core_u`；`not_moving_up = not is_continuous or dy >= -0.003`；`has_enough_net_frames = below_zone_frames >= 2`；`has_rim_scale_ball = max_rim_ball_width_ratio <= 0 or max_net_ball_width_ratio >= max_rim_ball_width_ratio*0.5`；`centered_in_opening = abs(center.x - rim.mid_x) <= rim.width*0.5`；全部满足 → 生成 `MADE`，证据与 Swift 第 634–643 行一致：`stage1_passed = pending_goal is not None`、`entry_offset = _min_rim_entry_normalized_offset if pending_goal is not None else None`、`below_zone_frames/drop_distance/horizontal_drift` 取 pending 值或 `None`，然后 `last_event_time=timestamp`、`reset_stage_two_state()`。
  - 高召回兜底（仅 `enable_net_only_fallback`，在阶段 2 未触发时）：`current_u <= 0.26 and center.y >= rim.max_y and center.y <= rim.max_y + rim.height*2.8 and is_continuous and dy >= 0.006` 时维护 `net_plunge_streak`/`net_plunge_start_y`（首次用 `previous_center.y`）；`streak >= 3 and center.y - net_plunge_start_y >= rim.height*1.3` → `MADE`，证据 `stage1_passed = pending_goal is not None`、`entry_offset = min_core_u if pending_goal else None`、`below_zone_frames/drop_distance/horizontal_drift` 取 pending 值或 `None`。
  - `finish_pending(pending, outcome, now)`：先清空 pending 与阶段 2 状态；仅允许 `INSUFFICIENT_FRAMES` / `BALL_LOST` / `INSUFFICIENT_DROP` / `TRACK_BROKEN`；若 `not (emit_ambiguous_goals or net_motion_verification)` → `record_miss` 并返回 `None`；否则 `last_event_time=now`，返回 `AMBIGUOUS`，`timestamp = max(pending.entry_time, pending.last_above_rim_time)`，证据 `stage1_passed=True`、`entry_offset=pending.min_core_u`、`below_zone_frames`、`drop_distance=pending.max_drop`、`horizontal_drift=pending.max_drift`。
  - `record_miss` 只写 `last_missed_evidence` / `last_missed_at`；`reset_stage_two_state` 清空 `pending_goal`、`_last_rim_entry_time=-10.0`、`_last_rim_entry_pos=None`、`_highest_rim_entry_y=None`、`_min_rim_entry_normalized_offset=1.0`、`_net_plunge_streak=0`。
- `DetectedEvent.confidence` 取触发帧 `track_state.confidence`；`AMBIGUOUS` 取 `pending.last_confidence`（仅用于 CLI 输出，不参与判定）。
- 坐标统一用 `BoundingBox.center_x/center_y`，`contains` 用闭区间。

- [ ] **Step 4: 运行测试确认通过**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_analysis_logic_verdict.py -v`
Expected: PASS（全部 14 个测试）

- [ ] **Step 5: 提交**

```bash
git add highlightmoment-cli/src/highlightmoment_cli/logic/analysis_logic.py highlightmoment-cli/tests/unit/test_analysis_logic_verdict.py
git commit -m "feat(cli): port dual-stage rim state machine"
```

---

### Task 7: 篮网运动验证

**Files:**
- Create: `highlightmoment-cli/src/highlightmoment_cli/logic/net_motion.py`
- Test: `highlightmoment-cli/tests/unit/test_net_motion.py`

**Interfaces:**
- Produces:
  - `net_motion.NetMotionSample(timestamp, active_fraction, mean_difference)`。
  - `net_motion.NetMotionDecision(str, Enum)`：`PASS`/`REJECT`/`INSUFFICIENT_DATA`。
  - `net_motion.BallSighting(timestamp, center)`。
  - `net_motion.NetMotionGate`：常量与静态方法 `ball_reappears_below_rim`、`ball_crosses_rim_downward`、`is_static`、`ball_descends_before_anchor`、`average_activity`、`transient_peak`、`decide`。
  - `net_motion.NetMotionSampler`：`reset()`、`sample(gray: np.ndarray, timestamp: float, rim_box: BoundingBox, ball_boxes: list[BoundingBox]) -> NetMotionSample | None`。

- [ ] **Step 1: 写失败测试 `tests/unit/test_net_motion.py`**

翻译 `VideoAnalysisSDK/Tests/VideoAnalysisSDKTests/NetMotionVerificationTests.swift` 的测试并补充 sampler 测试：

```python
import numpy as np
import pytest

from highlightmoment_cli.domain import BoundingBox
from highlightmoment_cli.logic.net_motion import (
    BallSighting,
    NetMotionDecision,
    NetMotionGate,
    NetMotionSample,
    NetMotionSampler,
)


def sample(t: float, active: float) -> NetMotionSample:
    return NetMotionSample(t, active, active * 100)


def test_passes_when_residual_motion_is_high():
    samples = [sample(4.35 + i * 0.05, 0.05) for i in range(10)]
    assert NetMotionGate.decide(4.0, samples, 0.012) is NetMotionDecision.PASS


def test_rejects_when_residual_motion_is_low():
    samples = [sample(4.35 + i * 0.05, 0.005) for i in range(10)]
    assert NetMotionGate.decide(4.0, samples, 0.012) is NetMotionDecision.REJECT


def test_insufficient_data():
    samples = [sample(4.35 + i * 0.05, 0.0) for i in range(3)]
    assert NetMotionGate.decide(4.0, samples, 0.012) is NetMotionDecision.INSUFFICIENT_DATA


def test_average_activity_and_window_filtering():
    samples = [
        sample(4.35, 0.02), sample(4.40, 0.04), sample(4.45, 0.03),
        sample(4.50, 0.03), sample(4.55, 0.03), sample(4.10, 0.5),
    ]
    mean, count = NetMotionGate.average_activity(4.0, samples)
    assert count == 5
    assert mean == pytest.approx(0.03)


def test_transient_peak():
    samples = [
        sample(3.90, 0.001), sample(3.95, 0.16), sample(4.00, 0.02),
        sample(4.10, 0.05), sample(4.35, 0.004), sample(4.60, 0.50),
    ]
    assert NetMotionGate.transient_peak(4.0, samples) == pytest.approx(0.16)


RIM = BoundingBox(0.40, 0.10, 0.20, 0.05)


def sight(t: float, x: float, y: float) -> BallSighting:
    return BallSighting(t, (x, y))


def test_ball_reappears_below_rim():
    assert NetMotionGate.ball_reappears_below_rim(4.0, RIM, [sight(5.2, 0.50, 0.17)]) is True
    assert NetMotionGate.ball_reappears_below_rim(4.0, RIM, [sight(4.02, 0.50, 0.17)]) is False
    assert NetMotionGate.ball_reappears_below_rim(4.0, RIM, [sight(5.7, 0.50, 0.17)]) is False
    assert NetMotionGate.ball_reappears_below_rim(4.0, RIM, [sight(5.2, 0.72, 0.17)]) is False
    assert NetMotionGate.ball_reappears_below_rim(4.0, RIM, [sight(5.2, 0.50, 0.12)]) is False


def test_ball_crosses_rim_downward():
    sightings = [
        sight(3.70, 0.48, 0.11), sight(3.85, 0.49, 0.12),
        sight(4.00, 0.50, 0.13), sight(5.20, 0.50, 0.18),
    ]
    assert NetMotionGate.ball_crosses_rim_downward(4.0, RIM, sightings) is True
    outside = [sight(4.00, 0.85, 0.13), sight(5.20, 0.50, 0.18)]
    assert NetMotionGate.ball_crosses_rim_downward(4.0, RIM, outside) is False
    static = [sight(3.60 + i * 0.10, 0.50, 0.13) for i in range(8)] + [sight(5.20, 0.50, 0.18)]
    assert NetMotionGate.ball_crosses_rim_downward(4.0, RIM, static) is False
    edge = BoundingBox(0.40, -0.001, 0.20, 0.05)
    assert NetMotionGate.ball_crosses_rim_downward(4.0, edge, [sight(5.20, 0.50, 0.08)]) is True


def test_ball_descends_before_anchor():
    descending = [sight(3.60, 0.50, 0.10), sight(3.80, 0.50, 0.12), sight(4.00, 0.50, 0.15)]
    rising = [sight(3.60, 0.50, 0.22), sight(3.80, 0.50, 0.18), sight(4.00, 0.50, 0.14)]
    assert NetMotionGate.ball_descends_before_anchor(4.0, descending) is True
    assert NetMotionGate.ball_descends_before_anchor(4.0, rising) is False
    assert NetMotionGate.ball_descends_before_anchor(4.0, [sight(4.0, 0.5, 0.15)]) is True


def test_sampler_detects_frame_difference_and_masks_ball():
    sampler = NetMotionSampler()
    rim = BoundingBox(0.40, 0.10, 0.20, 0.05)
    base = np.full((240, 320), 50, dtype=np.uint8)
    first = sampler.sample(base, 0.0, rim, [])
    assert first is None
    moved = base.copy()
    moved[60:110, 140:190] = 200
    second = sampler.sample(moved, 0.033, rim, [])
    assert second is not None
    assert second.active_fraction > 0.0
    assert second.mean_difference > 0.0
    # 同一运动被球框完全遮住时 activity 应为 0
    sampler.reset()
    sampler.sample(base, 0.0, rim, [BoundingBox(0.0, 0.0, 1.0, 1.0)])
    masked = sampler.sample(moved, 0.033, rim, [BoundingBox(0.0, 0.0, 1.0, 1.0)])
    assert masked is None  # 可计像素比例 < 0.25
```

- [ ] **Step 2: 运行测试确认失败**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_net_motion.py -v`
Expected: FAIL，`ModuleNotFoundError`

- [ ] **Step 3: 实现 `logic/net_motion.py`**

逐行移植 `NetMotionVerification.swift` 第 1–319 行：
- `NetMotionGate` 常量：`POST_WINDOW_START=0.30`、`POST_WINDOW_END=0.90`、`MINIMUM_SAMPLES=5`、`TRANSIENT_WINDOW_START=-0.10`、`TRANSIENT_WINDOW_END=0.35`、`TRANSIENT_PEAK_THRESHOLD=0.12`、`PROMOTION_REAPPEAR_START=0.05`、`PROMOTION_REAPPEAR_END=1.60`、`PROMOTION_REAPPEAR_BELOW_FACTOR=0.30`、`PROMOTION_REAPPEAR_HALF_WIDTH_FACTOR=1.0`、`PROMOTION_CROSSING_HALF_WIDTH_FACTOR=1.50`、`STATIC_SIGHTING_RADIUS=0.004`、`STATIC_SIGHTING_SPAN=0.50`。
- 各 gate 方法逻辑照 Swift（注意闭区间/开区间与 Swift 一致：`timestamp > anchor + 0.05 and timestamp <= anchor + 1.60` 等）。
- `NetMotionSampler`：输出网格 `80×60`，`diff_threshold=18`、`minimum_visible_ratio=0.25`。`sample(gray, timestamp, rim_box, ball_boxes)`：
  - `gray` 为已按显示方向旋转（含 rotate180）的 2D `uint8` 帧，形状 `(H, W)`；`rim_box` 与 `ball_boxes` 使用归一化左上角坐标。
  - 计算像素区域：`x0=max(0, min(W-1, floor(rim.min_x*W)))`、`x1=max(x0+1, min(W, ceil(rim.max_x*W)))`、`y0=max(0, min(H-1, floor(rim.max_y*H)))`、`region_height=max(0.04, rim.height*2.5)`、`y1=max(y0+1, min(H, ceil((rim.max_y+region_height)*H)))`。
  - 对 80×60 每个输出像素，取 `source_x = min(W-1, x0 + int((ox+0.5)*(x1-x0)/80))`、`source_y` 同理；mask 为 `ball_box` 外扩 20%（`x - w*0.2`, `width*1.4`）后包含归一化点。
  - **顺序与 Swift 一致**：先若 `previous_rim_box` 存在且 `min_x/min_y/width` 任一差 `> 0.002` 则 `reset()`；再 `previous_rim_box = rim`；再计算当前 pixels/mask；再取出 `previous_pixels/previous_mask/previous_timestamp` 并把当前值写回 `self.previous_*`；最后判断 `previous` 存在、`timestamp > prev_timestamp` 且 `timestamp - prev_timestamp <= 0.2` 才计算差分。
  - 在双方均未遮挡像素上计算差分：`active = count(diff > 18)`、`total_diff`、`counted`；若 `counted < 0.25 * 像素总数` 返回 `None`；返回 `NetMotionSample(timestamp, active/counted, total_diff/counted)`。
  - 边界：`rim_box.width <= 0.001 or rim_box.height <= 0.001` 直接返回 `None`；mask 用球的 `BoundingBox` 向外扩 `width*0.2`/`height*0.2` 后的闭区间；`pixelRegion` 结果保证 `x1 > x0`、`y1 > y0`。
  - 是否跳过采样由编排层按 Swift `recordNetMotion` 的 `!swapsAxes` 判断：`swapsAxes` 指视频旋转元数据为 90°/270°（`left/right`，即需要交换宽高），**不是**简单的 `height > width`；`rotate180` 不改变 `swapsAxes`。竖屏但元数据为 `.up` 且未交换轴的素材仍正常采样。

- [ ] **Step 4: 运行测试确认通过**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_net_motion.py -v`
Expected: PASS

- [ ] **Step 5: 提交**

```bash
git add highlightmoment-cli/src/highlightmoment_cli/logic/net_motion.py highlightmoment-cli/tests/unit/test_net_motion.py
git commit -m "feat(cli): port net motion verification and sampler"
```

---

### Task 8: 平台/算力探测与模型注册表

**Files:**
- Create: `highlightmoment-cli/src/highlightmoment_cli/runtime.py`
- Create: `highlightmoment-cli/src/highlightmoment_cli/models/__init__.py`
- Create: `highlightmoment-cli/src/highlightmoment_cli/models/registry.py`
- Test: `highlightmoment-cli/tests/unit/test_runtime.py`
- Test: `highlightmoment-cli/tests/unit/test_registry.py`

**Interfaces:**
- Produces:
  - `runtime.current_platform() -> str`（`"macos"` / `"windows"` / `"other"`）。
  - `runtime.cache_dir() -> Path`；`runtime.models_cache_dir() -> Path`；`runtime.jobs_dir() -> Path`。
  - `runtime.ProviderCandidate(name: str, ort_name: str, options: dict[str, str])`（frozen dataclass）。
  - `runtime.provider_chain(platform_name: str) -> list[ProviderCandidate]`：macOS 为 `mps`（`CoreMLExecutionProvider` + `{"MLComputeUnits": "CPUAndGPU"}`）、`coreml`（`CoreMLExecutionProvider` + `{}`）、`cpu`；Windows 为 `cuda`、`dml`、`cpu`。
  - `runtime.resolve_provider(requested: str, available: list[str], warmup: Callable[[ProviderCandidate], None], warnings: list[dict] | None = None, logger=None, platform_name=None) -> str`。
  - `models.registry.ModelEntry(name, filename, sha256, url, size_bytes)`、`load_manifest(cli_root: Path) -> list[ModelEntry]`、`ensure_model(cli_root: Path, name: str | None = None, allow_download: bool = True, model_override: str | None = None, logger=None, warnings: list[dict] | None = None) -> tuple[Path, ModelEntry]`、`sha256_file(path: Path) -> str`。

- [ ] **Step 1: 写失败测试 `tests/unit/test_runtime.py`**

```python
import pytest

from highlightmoment_cli.errors import HMError, WarningCode
from highlightmoment_cli.runtime import provider_chain, resolve_provider


def test_provider_chain_macos():
    macos = provider_chain("macos")
    assert [c.name for c in macos] == ["mps", "coreml", "cpu"]
    assert macos[0].ort_name == "CoreMLExecutionProvider"
    assert macos[0].options == {"MLComputeUnits": "CPUAndGPU"}
    assert macos[1].ort_name == "CoreMLExecutionProvider"
    assert macos[1].options == {}
    assert macos[2].ort_name == "CPUExecutionProvider"
    assert [c.name for c in provider_chain("windows")] == ["cuda", "dml", "cpu"]


def test_resolve_provider_auto_picks_mps_gpu_on_macos():
    warnings = []
    seen = []
    chosen = resolve_provider(
        "auto",
        available=["CoreMLExecutionProvider", "CPUExecutionProvider"],
        warmup=lambda c: seen.append((c.name, c.options)),
        warnings=warnings,
        platform_name="macos",
    )
    assert chosen == "mps"
    assert seen == [("mps", {"MLComputeUnits": "CPUAndGPU"})]
    assert warnings == []


def test_resolve_provider_auto_falls_back_and_warns():
    warnings = []

    def warmup(candidate):
        if candidate.name == "mps":
            raise RuntimeError("gpu broken")

    chosen = resolve_provider(
        "auto",
        available=["CoreMLExecutionProvider", "CPUExecutionProvider"],
        warmup=warmup,
        warnings=warnings,
        platform_name="macos",
    )
    assert chosen == "coreml"
    assert warnings[0]["code"] == WarningCode.PROVIDER_FALLBACK.value


def test_resolve_provider_auto_picks_first_available():
    warnings = []
    calls = []
    chosen = resolve_provider(
        "auto",
        available=["CPUExecutionProvider"],
        warmup=lambda c: calls.append(c.ort_name),
        warnings=warnings,
    )
    assert chosen == "cpu"
    assert calls == ["CPUExecutionProvider"]
    assert warnings == []


def test_resolve_provider_forced_missing_raises():
    with pytest.raises(HMError) as exc:
        resolve_provider("cuda", ["CPUExecutionProvider"], lambda c: None, platform_name="windows")
    assert exc.value.code.value == "PROVIDER_UNAVAILABLE"


def test_resolve_provider_all_failed_raises():
    def warmup(candidate):
        raise RuntimeError("boom")

    with pytest.raises(HMError) as exc:
        resolve_provider("auto", ["CPUExecutionProvider"], warmup, platform_name="macos")
    assert exc.value.code.value == "PROVIDER_INIT_FAILED"
```

- [ ] **Step 2: 写失败测试 `tests/unit/test_registry.py`**

```python
import hashlib
import json
from pathlib import Path

import pytest

from highlightmoment_cli.errors import HMError
from highlightmoment_cli.models import registry


def make_cli_root(tmp_path: Path, content: bytes = b"fake-onnx") -> tuple[Path, str]:
    root = tmp_path / "cli"
    (root / "models").mkdir(parents=True)
    sha = hashlib.sha256(content).hexdigest()
    manifest = {
        "models": [
            {
                "name": "yolo26s_3cls_mix_20261213",
                "filename": "yolo26s_3cls_mix_20261213.onnx",
                "sha256": sha,
                "url": "https://example.invalid/model.onnx",
                "size_bytes": len(content),
            }
        ]
    }
    (root / "models" / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
    return root, sha


def test_load_manifest(tmp_path: Path):
    root, sha = make_cli_root(tmp_path)
    entries = registry.load_manifest(root)
    assert len(entries) == 1
    assert entries[0].name == "yolo26s_3cls_mix_20261213"
    assert entries[0].sha256 == sha


def test_ensure_model_uses_local_override_and_verifies(tmp_path: Path):
    root, sha = make_cli_root(tmp_path)
    local = tmp_path / "local.onnx"
    local.write_bytes(b"fake-onnx")
    path, entry = registry.ensure_model(root, model_override=str(local), allow_download=False)
    assert path == local
    assert entry.sha256 == sha


def test_ensure_model_checksum_mismatch_raises(tmp_path: Path):
    root, _ = make_cli_root(tmp_path)
    bad = tmp_path / "bad.onnx"
    bad.write_bytes(b"corrupt")
    with pytest.raises(HMError) as exc:
        registry.ensure_model(root, model_override=str(bad), allow_download=False)
    assert exc.value.code.value == "MODEL_CHECKSUM_MISMATCH"


def test_ensure_model_missing_without_download_raises(tmp_path: Path, monkeypatch):
    root, _ = make_cli_root(tmp_path)
    monkeypatch.setattr(registry, "models_cache_dir", lambda: tmp_path / "cache")
    with pytest.raises(HMError) as exc:
        registry.ensure_model(root, allow_download=False)
    assert exc.value.code.value == "MODEL_NOT_FOUND"


def test_ensure_model_downloads_into_cache(tmp_path: Path, monkeypatch):
    root, _ = make_cli_root(tmp_path)
    cache = tmp_path / "cache"
    monkeypatch.setattr(registry, "models_cache_dir", lambda: cache)

    def fake_download(entry, dest: Path):
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(b"fake-onnx")

    monkeypatch.setattr(registry, "_download_file", fake_download)
    path, entry = registry.ensure_model(root, allow_download=True)
    assert path == cache / entry.filename
    assert path.read_bytes() == b"fake-onnx"
```

- [ ] **Step 3: 运行测试确认失败**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_runtime.py tests/unit/test_registry.py -v`
Expected: FAIL，`ModuleNotFoundError`

- [ ] **Step 4: 实现 `runtime.py`**

```python
from __future__ import annotations

import os
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Optional

from .errors import HMError, ErrorCode, WarningCode


def current_platform() -> str:
    if sys.platform == "darwin":
        return "macos"
    if sys.platform.startswith("win"):
        return "windows"
    return "other"


def cache_dir() -> Path:
    plat = current_platform()
    if plat == "macos":
        return Path.home() / "Library" / "Caches" / "highlightmoment"
    if plat == "windows":
        base = os.environ.get("LOCALAPPDATA")
        return (Path(base) if base else Path.home() / "AppData" / "Local") / "highlightmoment"
    return Path.home() / ".cache" / "highlightmoment"


def models_cache_dir() -> Path:
    return cache_dir() / "models"


def jobs_dir() -> Path:
    return cache_dir() / "jobs"


@dataclass(frozen=True)
class ProviderCandidate:
    name: str
    ort_name: str
    options: dict[str, str] = field(default_factory=dict)


def provider_chain(platform_name: Optional[str] = None) -> list[ProviderCandidate]:
    plat = platform_name or current_platform()
    if plat == "macos":
        return [
            # Metal GPU（MPS 同类路径）：CoreML EP 限制只用 CPU + GPU，不落回 ANE
            ProviderCandidate("mps", "CoreMLExecutionProvider", {"MLComputeUnits": "CPUAndGPU"}),
            # CoreML 默认策略（All，可用 Neural Engine）
            ProviderCandidate("coreml", "CoreMLExecutionProvider"),
            ProviderCandidate("cpu", "CPUExecutionProvider"),
        ]
    if plat == "windows":
        return [
            ProviderCandidate("cuda", "CUDAExecutionProvider"),
            ProviderCandidate("dml", "DmlExecutionProvider"),
            ProviderCandidate("cpu", "CPUExecutionProvider"),
        ]
    return [ProviderCandidate("cpu", "CPUExecutionProvider")]


def resolve_provider(
    requested: str,
    available: list[str],
    warmup: Callable[[ProviderCandidate], None],
    warnings: Optional[list[dict]] = None,
    logger=None,
    platform_name: Optional[str] = None,
) -> str:
    plat = platform_name or current_platform()
    chain = provider_chain(plat)
    available_set = set(available)

    if requested != "auto":
        matches = [item for item in chain if item.name == requested]
        if not matches:
            raise HMError(ErrorCode.PROVIDER_UNAVAILABLE, f"unknown provider: {requested}")
        candidate = matches[0]
        if candidate.ort_name not in available_set:
            raise HMError(
                ErrorCode.PROVIDER_UNAVAILABLE,
                f"provider {candidate.name} is not available (installed: {sorted(available_set)})",
            )
        try:
            warmup(candidate)
        except Exception as exc:  # noqa: BLE001
            raise HMError(
                ErrorCode.PROVIDER_INIT_FAILED,
                f"provider {candidate.name} warmup failed: {exc}",
                cause=exc,
            ) from exc
        return candidate.name

    errors: list[str] = []
    for candidate in chain:
        if candidate.ort_name not in available_set:
            continue
        try:
            warmup(candidate)
        except Exception as exc:  # noqa: BLE001
            errors.append(f"{candidate.name}: {exc}")
            continue
        if candidate.name != chain[0].name or errors:
            msg = f"provider fallback to {candidate.name}"
            if logger is not None:
                logger.warn("runtime", msg)
            if warnings is not None:
                warnings.append(
                    {
                        "code": WarningCode.PROVIDER_FALLBACK.value,
                        "message": msg,
                        "detail": "; ".join(errors),
                    }
                )
        return candidate.name
    raise HMError(
        ErrorCode.PROVIDER_INIT_FAILED,
        "all available providers failed warmup: " + "; ".join(errors or ["none available"]),
    )
```

- [ ] **Step 5: 实现 `models/registry.py`**

```python
from __future__ import annotations

import hashlib
import json
import urllib.request
from dataclasses import dataclass
from pathlib import Path
from typing import Optional

from ..errors import HMError, ErrorCode
from ..runtime import models_cache_dir


@dataclass(frozen=True)
class ModelEntry:
    name: str
    filename: str
    sha256: str
    url: str
    size_bytes: int


def load_manifest(cli_root: Path) -> list[ModelEntry]:
    path = Path(cli_root) / "models" / "manifest.json"
    if not path.exists():
        raise HMError(ErrorCode.MODEL_NOT_FOUND, f"manifest not found: {path}")
    data = json.loads(path.read_text(encoding="utf-8"))
    return [ModelEntry(**item) for item in data["models"]]


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as fp:
        for chunk in iter(lambda: fp.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _download_file(entry: ModelEntry, dest: Path) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(dest.suffix + ".part")
    try:
        urllib.request.urlretrieve(entry.url, tmp)
        tmp.replace(dest)
    except Exception as exc:  # noqa: BLE001
        tmp.unlink(missing_ok=True)
        raise HMError(
            ErrorCode.MODEL_DOWNLOAD_FAILED,
            f"failed to download {entry.filename}: {exc}",
            cause=exc,
        ) from exc


def ensure_model(
    cli_root: Path,
    name: Optional[str] = None,
    allow_download: bool = True,
    model_override: Optional[str] = None,
    logger=None,
    warnings: Optional[list[dict]] = None,
) -> tuple[Path, ModelEntry]:
    entries = load_manifest(cli_root)
    if name is not None:
        entries = [e for e in entries if e.name == name]
        if not entries:
            raise HMError(ErrorCode.MODEL_NOT_FOUND, f"model not in manifest: {name}")
    entry = entries[0]

    if model_override:
        path = Path(model_override)
        if not path.exists():
            raise HMError(ErrorCode.MODEL_NOT_FOUND, f"model file not found: {path}")
        actual = sha256_file(path)
        if actual != entry.sha256:
            raise HMError(
                ErrorCode.MODEL_CHECKSUM_MISMATCH,
                f"sha256 mismatch for {path}: expected {entry.sha256}, got {actual}",
            )
        return path, entry

    path = models_cache_dir() / entry.filename
    if path.exists():
        actual = sha256_file(path)
        if actual == entry.sha256:
            return path, entry
        path.unlink()
        if not allow_download:
            raise HMError(
                ErrorCode.MODEL_CHECKSUM_MISMATCH,
                f"cached model checksum mismatch: {path}",
            )
        if logger is not None:
            logger.warn("models", "cached model checksum mismatch, redownloading", path=str(path))

    if not allow_download:
        raise HMError(
            ErrorCode.MODEL_NOT_FOUND,
            f"model not found in cache: {path}",
            hint="运行 hm.py models download，或用 --model 指定本地 ONNX 文件",
        )

    _download_file(entry, path)
    actual = sha256_file(path)
    if actual != entry.sha256:
        path.unlink(missing_ok=True)
        raise HMError(
            ErrorCode.MODEL_CHECKSUM_MISMATCH,
            f"downloaded model checksum mismatch: expected {entry.sha256}, got {actual}",
        )
    if logger is not None:
        logger.info("models", "model ready", name=entry.name, path=str(path))
    return path, entry
```

- [ ] **Step 6: 运行测试确认通过**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_runtime.py tests/unit/test_registry.py -v`
Expected: PASS

- [ ] **Step 7: 提交**

```bash
git add highlightmoment-cli/src/highlightmoment_cli/runtime.py highlightmoment-cli/src/highlightmoment_cli/models highlightmoment-cli/tests/unit/test_runtime.py highlightmoment-cli/tests/unit/test_registry.py
git commit -m "feat(cli): add platform provider selection and model registry"
```

---

### Task 9: ONNX YOLO 推理服务

**Files:**
- Create: `highlightmoment-cli/src/highlightmoment_cli/models/yolo_onnx.py`
- Test: `highlightmoment-cli/tests/unit/test_yolo_onnx.py`

**Interfaces:**
- Consumes: `config.InferenceConfig`、`domain.DetectedObject/BoundingBox`、`runtime.resolve_provider`。
- Produces: `YoloOnnxInference(model_path: Path, config: InferenceConfig, provider: str = "auto", logger=None, warnings: list[dict] | None = None)`；属性 `provider: str`；方法 `detect(frame_bgr: np.ndarray, label_filter: set[str] | None = None) -> list[DetectedObject]`。
- 导出模型输出格式：`[1, 300, 6]`，每行 `x1, y1, x2, y2, confidence, class_id`，坐标在 640×640 letterbox 输入像素空间。

- [ ] **Step 1: 写失败测试 `tests/unit/test_yolo_onnx.py`**

```python
import numpy as np
import pytest

from highlightmoment_cli.config import InferenceConfig
from highlightmoment_cli.models.yolo_onnx import (
    CLASS_NAMES,
    letterbox,
    postprocess,
)


def test_letterbox_metadata():
    frame = np.zeros((720, 1280, 3), dtype=np.uint8)
    blob, scale, pad_x, pad_y = letterbox(frame, 640)
    assert blob.shape == (1, 3, 640, 640)
    assert blob.dtype == np.float32
    assert scale == pytest.approx(0.5)
    assert pad_x == pytest.approx(0.0)
    assert pad_y == pytest.approx((640 - 360) / 2)


def test_postprocess_maps_boxes_to_normalized_coords_and_filters():
    # 原图 1280x720 -> scale 0.5, pad_y 140
    scale, pad_x, pad_y = 0.5, 0.0, 140.0
    output = np.zeros((1, 300, 6), dtype=np.float32)
    # 球：原图中心 (640, 360) 归一化 (0.5, 0.5) -> letterbox 输入中心 (320, 320)
    output[0, 0] = [260, 260, 380, 380, 0.9, 0]
    # 篮筐：低置信度应被过滤
    output[0, 1] = [260, 260, 380, 380, 0.05, 1]
    objs = postprocess(
        output,
        scale=scale,
        pad_x=pad_x,
        pad_y=pad_y,
        orig_w=1280,
        orig_h=720,
        config=InferenceConfig(),
        label_filter={"ball", "basketball"},
    )
    assert len(objs) == 1
    obj = objs[0]
    assert obj.label == "basketball"
    assert obj.confidence == pytest.approx(0.9)
    assert obj.bbox.center_x == pytest.approx(0.5, abs=1e-3)
    assert obj.bbox.center_y == pytest.approx(0.5, abs=1e-3)
    assert CLASS_NAMES == {0: "basketball", 1: "rim", 2: "person"}


def test_postprocess_applies_per_class_nms():
    scale, pad_x, pad_y = 1.0, 0.0, 0.0
    output = np.zeros((1, 300, 6), dtype=np.float32)
    output[0, 0] = [100, 100, 200, 200, 0.9, 0]
    output[0, 1] = [105, 105, 205, 205, 0.8, 0]
    output[0, 2] = [100, 100, 200, 200, 0.7, 1]
    objs = postprocess(
        output, scale, pad_x, pad_y, 640, 640,
        InferenceConfig(), label_filter=None,
    )
    assert len(objs) == 2
    assert {o.label for o in objs} == {"basketball", "rim"}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_yolo_onnx.py -v`
Expected: FAIL，`ModuleNotFoundError`

- [ ] **Step 3: 实现 `models/yolo_onnx.py`**

```python
from __future__ import annotations

from pathlib import Path
from typing import Optional

import numpy as np

from ..config import InferenceConfig
from ..domain import BoundingBox, DetectedObject
from ..errors import HMError, ErrorCode
from ..runtime import resolve_provider

CLASS_NAMES = {0: "basketball", 1: "rim", 2: "person"}
INPUT_SIZE = 640


def letterbox(frame_bgr: np.ndarray, size: int = INPUT_SIZE) -> tuple[np.ndarray, float, float, float]:
    import cv2

    h, w = frame_bgr.shape[:2]
    # 对齐 Vision .scaleFit：等比缩放居中，空白区域为黑色（0）
    scale = min(size / w, size / h)
    scaled_w, scaled_h = w * scale, h * scale
    new_w = max(1, int(round(scaled_w)))
    new_h = max(1, int(round(scaled_h)))
    resized = cv2.resize(frame_bgr, (new_w, new_h), interpolation=cv2.INTER_LINEAR)
    pad_x = (size - scaled_w) / 2.0
    pad_y = (size - scaled_h) / 2.0
    canvas = np.zeros((size, size, 3), dtype=np.uint8)
    x0 = int(round(pad_x))
    y0 = int(round(pad_y))
    canvas[y0:y0 + new_h, x0:x0 + new_w] = resized
    rgb = canvas[:, :, ::-1].astype(np.float32) / 255.0
    blob = np.ascontiguousarray(rgb.transpose(2, 0, 1)[None, ...])
    return blob, scale, pad_x, pad_y


def postprocess(
    output: np.ndarray,
    scale: float,
    pad_x: float,
    pad_y: float,
    orig_w: int,
    orig_h: int,
    config: InferenceConfig,
    label_filter: Optional[set[str]] = None,
) -> list[DetectedObject]:
    # 严格对齐 CoreMLInferenceService.parseDetectionOutput / processRawTensorOutput 的顺序：
    # 置信度过滤 -> 标签过滤 -> maxDetections 截断（模型输出原顺序）-> 置信度降序 -> 每类 NMS
    rows = output.reshape(-1, output.shape[-1])
    candidates: list[DetectedObject] = []
    allowed = None if label_filter is None else {l.lower() for l in label_filter}
    scaled_w = max(1e-6, orig_w * scale)
    scaled_h = max(1e-6, orig_h * scale)
    for row in rows:
        x1, y1, x2, y2, conf, cls_id = (float(v) for v in row[:6])
        if conf < config.confidence_threshold:
            continue
        label = CLASS_NAMES.get(int(cls_id), f"class_{int(cls_id)}")
        if allowed is not None and label.lower() not in allowed:
            continue
        nx1 = (x1 - pad_x) / scaled_w
        ny1 = (y1 - pad_y) / scaled_h
        nx2 = (x2 - pad_x) / scaled_w
        ny2 = (y2 - pad_y) / scaled_h
        # Swift 不做 [0,1] 裁剪，也不交换 x1/x2；保持同样的数值口径
        candidates.append(
            DetectedObject(
                label=label,
                confidence=conf,
                bbox=BoundingBox(nx1, ny1, max(0.0, nx2 - nx1), max(0.0, ny2 - ny1)),
            )
        )
    if len(candidates) > config.max_detections:
        candidates = candidates[: config.max_detections]
    candidates.sort(key=lambda o: o.confidence, reverse=True)
    selected: list[DetectedObject] = []
    for obj in candidates:
        if any(
            obj.label.lower() == kept.label.lower()
            and obj.bbox.iou(kept.bbox) > config.nms_threshold
            for kept in selected
        ):
            continue
        selected.append(obj)
    return selected


class YoloOnnxInference:
    def __init__(
        self,
        model_path: Path,
        config: InferenceConfig,
        provider: str = "auto",
        logger=None,
        warnings: Optional[list[dict]] = None,
    ) -> None:
        import onnxruntime as ort

        self._config = config
        self._logger = logger
        self._warnings = warnings if warnings is not None else []
        self._model_path = Path(model_path)
        self._input_name = ""
        self._session = None

        available = ort.get_available_providers()
        self._ort = ort

        chosen: list[str] = []

        def warmup(candidate) -> None:
            providers: list = [(candidate.ort_name, dict(candidate.options))]
            if candidate.ort_name != "CPUExecutionProvider":
                providers.append("CPUExecutionProvider")
            try:
                session = ort.InferenceSession(str(self._model_path), providers=providers)
                actual_providers = session.get_providers()
                if not actual_providers or actual_providers[0] != candidate.ort_name:
                    raise RuntimeError(
                        f"requested {candidate.ort_name}, but session initialized with {actual_providers}"
                    )
                input_name = session.get_inputs()[0].name
                session.run(None, {input_name: np.zeros((1, 3, INPUT_SIZE, INPUT_SIZE), dtype=np.float32)})
            except Exception as exc:  # noqa: BLE001
                raise HMError(ErrorCode.MODEL_LOAD_FAILED, f"model load failed: {exc}", cause=exc) from exc
            self._session = session
            self._input_name = input_name
            chosen.append(candidate.name)

        self.provider = resolve_provider(
            provider,
            available,
            warmup,
            warnings=self._warnings,
            logger=logger,
        )
        # resolve_provider 可能先试了多个 provider，self._session 是最后一次成功的那个
        self._ort_name = chosen[-1]

    def detect(
        self,
        frame_bgr: np.ndarray,
        label_filter: Optional[set[str]] = None,
    ) -> list[DetectedObject]:
        if self._session is None:
            raise HMError(ErrorCode.MODEL_LOAD_FAILED, "inference session is not initialized")
        h, w = frame_bgr.shape[:2]
        blob, scale, pad_x, pad_y = letterbox(frame_bgr)
        try:
            outputs = self._session.run(None, {self._input_name: blob})
        except Exception as exc:  # noqa: BLE001
            raise HMError(ErrorCode.MODEL_INFERENCE_FAILED, f"inference failed: {exc}", cause=exc) from exc
        return postprocess(outputs[0], scale, pad_x, pad_y, w, h, self._config, label_filter)
```

注意：`resolve_provider` 的 `warmup` 回调接收 `ProviderCandidate`，macOS 上 `mps` 会用 `providers=[("CoreMLExecutionProvider", {"MLComputeUnits": "CPUAndGPU"}), "CPUExecutionProvider"]` 建 session（Metal GPU，与 PyTorch MPS 同一硬件路径；ONNX Runtime 没有独立 MPS EP，不引入 torch）；`coreml` 用默认选项；`cpu` 只用 CPU。warmup 必须校验 `session.get_providers()[0] == candidate.ort_name`，否则说明 ORT 静默回退到了 CPU，应抛错让 `resolve_provider` 继续降级并记录 `PROVIDER_FALLBACK`，避免 `summary.provider` 虚报加速生效。`self._session` 保留最后一次成功的 session；如果强制指定 provider 失败，`resolve_provider` 会抛错。`--provider` 可选值补上 `mps`。

- [ ] **Step 4: 运行测试确认通过**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_yolo_onnx.py -v`
Expected: PASS

- [ ] **Step 5: 提交**

```bash
git add highlightmoment-cli/src/highlightmoment_cli/models/yolo_onnx.py highlightmoment-cli/tests/unit/test_yolo_onnx.py
git commit -m "feat(cli): add ONNX YOLO inference service"
```

---

### Task 10: 视频读取、剪辑与缩略图

**Files:**
- Create: `highlightmoment-cli/src/highlightmoment_cli/video/__init__.py`
- Create: `highlightmoment-cli/src/highlightmoment_cli/video/reader.py`
- Create: `highlightmoment-cli/src/highlightmoment_cli/video/clipper.py`
- Create: `highlightmoment-cli/src/highlightmoment_cli/video/thumbs.py`
- Test: `highlightmoment-cli/tests/unit/test_reader.py`
- Test: `highlightmoment-cli/tests/integration/test_clipper.py`

**Interfaces:**
- Produces:
  - `reader.VideoMeta(path, duration, fps, width, height, rotation=0, swaps_axes=False)`（`width/height` 为显示方向尺寸；`rotation` 为需应用到原始帧的顺时针角度 0/90/180/270；`swaps_axes` 表示旋转元数据为 90°/270°）；`reader.probe_video(path: Path) -> VideoMeta`；`reader.apply_orientation(frame_bgr, rotation, rotate180=False) -> np.ndarray`；`reader.VideoReader(path, start_time=None, end_time=None, rotate180=False)`（属性 `meta`、`swaps_axes`，方法 `frames() -> Iterator[tuple[float, np.ndarray]]`，帧已缩放到 Swift 同款解码尺寸并转为显示方向）；`reader.read_frame_at(path, timestamp, rotate180=False) -> np.ndarray | None`。
  - `clipper.ffmpeg_path() -> str`；`clipper.clip_filename(index, timestamp, include_timestamp_in_filename=True) -> str`（默认 `clip_<index>_<int(timestamp)>s.mp4`，否则 `clip_<index>.mp4`）；`clipper.clip_video(source, start, duration, output, rotate180=False, timeout=120.0) -> Path`；`clipper.export_clips(source, timestamps, out_dir, lead, trail, video_duration, starting_index=1, rotate180=False, include_timestamp_in_filename=True, max_workers=2, timeout=120.0, logger=None) -> list[dict]`。
  - `thumbs.save_thumbnail(source, timestamp, output, rotate180=False) -> Path`。

- [ ] **Step 1: 写失败测试 `tests/unit/test_reader.py`**

```python
from pathlib import Path

import cv2
import numpy as np
import pytest

from highlightmoment_cli.errors import HMError
from highlightmoment_cli.video.reader import probe_video, VideoReader


def make_video(path: Path, frames: int = 30, fps: float = 10.0, size=(160, 90)):
    writer = cv2.VideoWriter(
        str(path),
        cv2.VideoWriter_fourcc(*"mp4v"),
        fps,
        size,
    )
    for i in range(frames):
        # 非对称图案，保证 rotate180 后像素确实不同
        frame = np.full((size[1], size[0], 3), i * 5 % 255, dtype=np.uint8)
        frame[:, : size[0] // 2, 1] = 200
        writer.write(frame)
    writer.release()


def test_probe_video(tmp_path: Path):
    path = tmp_path / "v.mp4"
    make_video(path)
    meta = probe_video(path)
    assert meta.fps == pytest.approx(10.0, abs=0.1)
    assert meta.width == 160 and meta.height == 90
    assert meta.duration == pytest.approx(3.0, abs=0.3)


def test_probe_missing_video_raises(tmp_path: Path):
    with pytest.raises(HMError) as exc:
        probe_video(tmp_path / "missing.mp4")
    assert exc.value.code.value == "VIDEO_NOT_FOUND"


def test_invalid_time_range_raises(tmp_path: Path):
    path = tmp_path / "v.mp4"
    make_video(path)
    with pytest.raises(HMError) as exc:
        list(VideoReader(path, start_time=2.5, end_time=1.0).frames())
    assert exc.value.code.value == "INVALID_TIME_RANGE"


def test_reader_yields_timestamps_and_rotate180(tmp_path: Path):
    path = tmp_path / "v.mp4"
    make_video(path, frames=10, fps=10.0)
    frames = list(VideoReader(path).frames())
    assert len(frames) == 10
    assert frames[0][0] == pytest.approx(0.0)
    assert frames[1][0] == pytest.approx(0.1)
    # 对齐 Swift 解码尺寸：16:9 素材统一缩放为 1280x720
    assert frames[0][1].shape == (720, 1280, 3)

    rotated = list(VideoReader(path, rotate180=True).frames())
    assert rotated[0][1].shape == (720, 1280, 3)
    assert not np.array_equal(frames[0][1], rotated[0][1])


def test_reader_respects_start_and_end(tmp_path: Path):
    path = tmp_path / "v.mp4"
    make_video(path, frames=30, fps=10.0)
    frames = list(VideoReader(path, start_time=1.0, end_time=2.0).frames())
    assert 8 <= len(frames) <= 12
    assert frames[0][0] >= 0.9
    assert frames[-1][0] <= 2.1
```

- [ ] **Step 2: 写失败测试 `tests/integration/test_clipper.py`**

```python
from pathlib import Path

import cv2
import numpy as np
import pytest

from highlightmoment_cli.video.clipper import clip_filename, clip_video, export_clips, ffmpeg_path
from highlightmoment_cli.video.reader import probe_video
from highlightmoment_cli.video.thumbs import save_thumbnail


def make_video(path: Path, frames: int = 60, fps: float = 10.0, size=(160, 90)):
    writer = cv2.VideoWriter(str(path), cv2.VideoWriter_fourcc(*"mp4v"), fps, size)
    for i in range(frames):
        writer.write(np.full((size[1], size[0], 3), (i * 4) % 255, dtype=np.uint8))
    writer.release()


def test_ffmpeg_available():
    assert Path(ffmpeg_path()).exists()


def test_clip_video_creates_playable_file(tmp_path: Path):
    src = tmp_path / "src.mp4"
    make_video(src)
    out = tmp_path / "clip.mp4"
    clip_video(src, start=1.0, duration=2.0, output=out)
    assert out.exists() and out.stat().st_size > 0
    meta = probe_video(out)
    assert meta.duration == pytest.approx(2.0, abs=0.4)


def test_export_clips_names_and_indices(tmp_path: Path):
    src = tmp_path / "src.mp4"
    make_video(src)
    out_dir = tmp_path / "out"
    clips = export_clips(
        src, timestamps=[2.0, 4.0], out_dir=out_dir,
        lead=1.0, trail=1.0, video_duration=6.0, starting_index=1,
    )
    assert [c["index"] for c in clips] == [1, 2]
    assert [Path(c["path"]).name for c in clips] == ["clip_1_2s.mp4", "clip_2_4s.mp4"]
    for c in clips:
        assert Path(c["path"]).exists()
    assert clip_filename(3, 12.9) == "clip_3_12s.mp4"
    assert clip_filename(3, 12.9, include_timestamp_in_filename=False) == "clip_3.mp4"


def test_save_thumbnail(tmp_path: Path):
    src = tmp_path / "src.mp4"
    make_video(src)
    thumb = tmp_path / "t.jpg"
    save_thumbnail(src, 1.0, thumb)
    assert thumb.exists() and thumb.stat().st_size > 0
```

- [ ] **Step 3: 运行测试确认失败**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_reader.py tests/integration/test_clipper.py -v`
Expected: FAIL，`ModuleNotFoundError`

- [ ] **Step 4: 实现 `video/reader.py`**

```python
from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Iterator, Optional

import cv2
import numpy as np

from ..errors import HMError, ErrorCode


@dataclass(frozen=True)
class VideoMeta:
    path: Path
    duration: float
    fps: float
    width: int
    height: int
    rotation: int = 0
    swaps_axes: bool = False


def _disable_auto_rotation(cap) -> None:
    if hasattr(cv2, "CAP_PROP_ORIENTATION_AUTO"):
        cap.set(cv2.CAP_PROP_ORIENTATION_AUTO, 0)


def _read_rotation(cap) -> int:
    if not hasattr(cv2, "CAP_PROP_ORIENTATION_META"):
        return 0
    raw = float(cap.get(cv2.CAP_PROP_ORIENTATION_META) or 0.0)
    if raw == 0.0:
        return 0
    # 归一化到 0/90/180/270（顺时针角度，应用后得到显示方向）
    return int(round(raw / 90.0) * 90) % 360


def probe_video(path: Path) -> VideoMeta:
    path = Path(path)
    if not path.exists():
        raise HMError(ErrorCode.VIDEO_NOT_FOUND, f"video not found: {path}")
    cap = cv2.VideoCapture(str(path))
    try:
        if not cap.isOpened():
            raise HMError(ErrorCode.VIDEO_UNREADABLE, f"cannot open video: {path}")
        _disable_auto_rotation(cap)
        fps = float(cap.get(cv2.CAP_PROP_FPS) or 0.0)
        frame_count = float(cap.get(cv2.CAP_PROP_FRAME_COUNT) or 0.0)
        raw_width = int(cap.get(cv2.CAP_PROP_FRAME_WIDTH) or 0)
        raw_height = int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT) or 0)
        rotation = _read_rotation(cap)
        if fps <= 0 or raw_width <= 0 or raw_height <= 0:
            raise HMError(ErrorCode.VIDEO_UNREADABLE, f"invalid video metadata: {path}")
        duration = frame_count / fps if frame_count > 0 else 0.0
        swaps = rotation in (90, 270)
        width, height = (raw_height, raw_width) if swaps else (raw_width, raw_height)
        return VideoMeta(
            path=path,
            duration=duration,
            fps=fps,
            width=width,
            height=height,
            rotation=rotation,
            swaps_axes=swaps,
        )
    finally:
        cap.release()


def apply_orientation(frame_bgr: np.ndarray, rotation: int, rotate180: bool = False) -> np.ndarray:
    effective = (int(rotation) + (180 if rotate180 else 0)) % 360
    if effective == 90:
        return cv2.rotate(frame_bgr, cv2.ROTATE_90_CLOCKWISE)
    if effective == 180:
        return cv2.rotate(frame_bgr, cv2.ROTATE_180)
    if effective == 270:
        return cv2.rotate(frame_bgr, cv2.ROTATE_90_COUNTERCLOCKWISE)
    return frame_bgr


class VideoReader:
    def __init__(
        self,
        path: Path,
        start_time: Optional[float] = None,
        end_time: Optional[float] = None,
        rotate180: bool = False,
    ) -> None:
        self.path = Path(path)
        self.meta = probe_video(self.path)
        self.start_time = 0.0 if start_time is None else float(start_time)
        self.end_time = self.meta.duration if end_time is None else float(end_time)
        self.rotate180 = rotate180
        self.swaps_axes = self.meta.swaps_axes
        if (
            self.start_time < 0
            or self.end_time <= self.start_time
            or self.end_time > self.meta.duration + 1e-3
        ):
            raise HMError(
                ErrorCode.INVALID_TIME_RANGE,
                f"invalid time range: start={self.start_time}, end={self.end_time}, duration={self.meta.duration}",
            )

    def _decode_size(self) -> tuple[int, int]:
        # 对齐 Swift：按 naturalSize（旋转前）选择 1280x720 或 720x1280 解码尺寸
        raw_w = self.meta.height if self.meta.swaps_axes else self.meta.width
        raw_h = self.meta.width if self.meta.swaps_axes else self.meta.height
        if raw_h > raw_w:
            return 720, 1280
        return 1280, 720

    def frames(self) -> Iterator[tuple[float, np.ndarray]]:
        cap = cv2.VideoCapture(str(self.path))
        try:
            if not cap.isOpened():
                raise HMError(ErrorCode.VIDEO_UNREADABLE, f"cannot open video: {self.path}")
            _disable_auto_rotation(cap)
            if self.start_time > 0:
                cap.set(cv2.CAP_PROP_POS_MSEC, self.start_time * 1000.0)
            fps = self.meta.fps
            decode_w, decode_h = self._decode_size()
            frame_index = 0
            while True:
                ok, frame = cap.read()
                if not ok:
                    break
                timestamp = self.start_time + frame_index / fps
                frame_index += 1
                if timestamp < self.start_time - 1e-6:
                    continue
                if timestamp > self.end_time + 1e-6:
                    break
                if frame.shape[1] != decode_w or frame.shape[0] != decode_h:
                    frame = cv2.resize(frame, (decode_w, decode_h), interpolation=cv2.INTER_LINEAR)
                frame = apply_orientation(frame, self.meta.rotation, self.rotate180)
                yield timestamp, frame
        finally:
            cap.release()


def read_frame_at(path: Path, timestamp: float, rotate180: bool = False) -> Optional[np.ndarray]:
    meta = probe_video(path)
    cap = cv2.VideoCapture(str(path))
    try:
        if not cap.isOpened():
            return None
        _disable_auto_rotation(cap)
        cap.set(cv2.CAP_PROP_POS_MSEC, max(0.0, timestamp) * 1000.0)
        ok, frame = cap.read()
        if not ok:
            return None
        raw_w = meta.height if meta.swaps_axes else meta.width
        raw_h = meta.width if meta.swaps_axes else meta.height
        decode_w, decode_h = (720, 1280) if raw_h > raw_w else (1280, 720)
        if frame.shape[1] != decode_w or frame.shape[0] != decode_h:
            frame = cv2.resize(frame, (decode_w, decode_h), interpolation=cv2.INTER_LINEAR)
        return apply_orientation(frame, meta.rotation, rotate180)
    finally:
        cap.release()
```

- [ ] **Step 5: 实现 `video/clipper.py` 与 `video/thumbs.py`**

`video/clipper.py`：

```python
from __future__ import annotations

import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Optional

from ..errors import HMError, ErrorCode


def ffmpeg_path() -> str:
    try:
        import imageio_ffmpeg
        return imageio_ffmpeg.get_ffmpeg_exe()
    except Exception as exc:  # noqa: BLE001
        raise HMError(ErrorCode.FFMPEG_NOT_FOUND, f"ffmpeg not available: {exc}", cause=exc) from exc


def _run_ffmpeg(args: list[str], timeout: float = 120.0) -> None:
    exe = ffmpeg_path()
    try:
        proc = subprocess.run(
            [exe, *args],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout,
        )
    except subprocess.TimeoutExpired as exc:
        raise HMError(ErrorCode.FFMPEG_FAILED, "ffmpeg timed out", cause=exc) from exc
    if proc.returncode != 0:
        raise HMError(
            ErrorCode.FFMPEG_FAILED,
            f"ffmpeg exited with {proc.returncode}: {proc.stderr[-500:]}",
        )


def clip_filename(index: int, timestamp: float, include_timestamp_in_filename: bool = True) -> str:
    if include_timestamp_in_filename:
        return f"clip_{index}_{int(timestamp)}s.mp4"
    return f"clip_{index}.mp4"


def clip_video(
    source: Path,
    start: float,
    duration: float,
    output: Path,
    rotate180: bool = False,
    timeout: float = 120.0,
) -> Path:
    if duration <= 0:
        raise HMError(ErrorCode.INVALID_TIME_RANGE, "clip duration must be positive")
    output = Path(output)
    output.parent.mkdir(parents=True, exist_ok=True)
    args = ["-y", "-ss", f"{start:.3f}", "-i", str(source), "-t", f"{duration:.3f}"]
    if rotate180:
        args += ["-vf", "hflip,vflip"]
    args += [
        "-c:v", "libx264", "-preset", "fast", "-crf", "18",
        "-c:a", "aac", "-movflags", "+faststart", str(output),
    ]
    _run_ffmpeg(args, timeout=timeout)
    if not output.exists() or output.stat().st_size == 0:
        raise HMError(ErrorCode.CLIP_EXPORT_FAILED, f"clip not created: {output}")
    return output


def export_clips(
    source: Path,
    timestamps: list[float],
    out_dir: Path,
    lead: float,
    trail: float,
    video_duration: float,
    starting_index: int = 1,
    rotate180: bool = False,
    include_timestamp_in_filename: bool = True,
    max_workers: int = 2,
    timeout: float = 120.0,
    logger=None,
) -> list[dict]:
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    def export_one(offset: int, ts: float) -> dict:
        index = starting_index + offset
        start = max(0.0, ts - lead)
        end = min(video_duration, ts + trail)
        duration = end - start
        output = out_dir / clip_filename(index, ts, include_timestamp_in_filename)
        try:
            clip_video(source, start, duration, output, rotate180=rotate180, timeout=timeout)
            if logger is not None:
                logger.info("clip", "clip exported", index=index, path=str(output))
            return {"index": index, "timestamp": ts, "start": start, "end": end, "path": str(output), "ok": True}
        except HMError as exc:
            if logger is not None:
                logger.error("clip", f"clip export failed for #{index}", exc=exc)
            return {"index": index, "timestamp": ts, "start": start, "end": end, "path": None, "ok": False,
                    "error": exc.to_dict()}

    with ThreadPoolExecutor(max_workers=max(1, max_workers)) as pool:
        futures = [pool.submit(export_one, offset, ts) for offset, ts in enumerate(timestamps)]
        results = [f.result() for f in futures]
    return results
```

`video/thumbs.py`：

```python
from __future__ import annotations

import subprocess
from pathlib import Path

from ..errors import HMError, ErrorCode
from .clipper import ffmpeg_path


def save_thumbnail(source: Path, timestamp: float, output: Path, rotate180: bool = False) -> Path:
    output = Path(output)
    output.parent.mkdir(parents=True, exist_ok=True)
    args = [ffmpeg_path(), "-y", "-ss", f"{max(0.0, timestamp):.3f}", "-i", str(source), "-frames:v", "1"]
    if rotate180:
        args += ["-vf", "hflip,vflip"]
    args += ["-q:v", "2", str(output)]
    try:
        proc = subprocess.run(args, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=60)
    except subprocess.TimeoutExpired as exc:
        raise HMError(ErrorCode.INTERNAL_ERROR, "thumbnail timed out", cause=exc) from exc
    if proc.returncode != 0 or not output.exists():
        raise HMError(ErrorCode.INTERNAL_ERROR, f"thumbnail failed: {proc.stderr[-300:]}")
    return output
```

- [ ] **Step 6: 运行测试确认通过**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_reader.py tests/integration/test_clipper.py -v`
Expected: PASS（需要系统有可用编码器；`imageio-ffmpeg` 自带）

- [ ] **Step 7: 提交**

```bash
git add highlightmoment-cli/src/highlightmoment_cli/video highlightmoment-cli/tests/unit/test_reader.py highlightmoment-cli/tests/integration/test_clipper.py
git commit -m "feat(cli): add video reader, ffmpeg clipper and thumbnails"
```

---

### Task 11: 分析编排（自适应采样 + 篮网复核 + 结果输出）

**Files:**
- Create: `highlightmoment-cli/src/highlightmoment_cli/output/__init__.py`
- Create: `highlightmoment-cli/src/highlightmoment_cli/output/schema.py`
- Create: `highlightmoment-cli/src/highlightmoment_cli/analyzer.py`
- Test: `highlightmoment-cli/tests/unit/test_analyzer.py`

**Interfaces:**
- Consumes: Task 2–10 的所有模块。
- Produces:
  - `schema.build_result(schema_version, video, config, model, summary, events, warnings) -> dict`。
  - `analyzer.analyze_video(video_path, config, inference, out_dir, logger, model_name, model_sha256, provider, emit_clips=True, emit_thumbs=True, clip_config=None, progress_cb=None, warnings=None) -> dict`。

- [ ] **Step 1: 写失败测试 `tests/unit/test_analyzer.py`**

使用假 `VideoReader` / 假推理服务（monkeypatch `analyzer.VideoReader`、`analyzer.YoloOnnxInference`）驱动，验证：
- 事件 JSON 结构与 `start/end` 计算；
- 自适应采样：校准期/活跃期用 dense，常态用 sparse；
- 篮网复核：确认进球保留并写入 `netMotionScore`；待确认事件运动足够且球重新出现时升级为 confirmed；不足且 `emit_ambiguous_goals=False` 时丢弃。

```python
from pathlib import Path

import numpy as np
import pytest

from highlightmoment_cli import analyzer
from highlightmoment_cli.config import AnalysisConfig, ClipConfig
from highlightmoment_cli.domain import BoundingBox, DetectedObject
from highlightmoment_cli.logging_utils import HMLogger
from highlightmoment_cli.video.reader import VideoMeta


class FakeReader:
    instances = []
    script = []  # list of (timestamp, objects)

    def __init__(self, path, start_time=None, end_time=None, rotate180=False):
        self.meta = VideoMeta(Path(path), duration=10.0, fps=10.0, width=160, height=90)
        self.rotate180 = rotate180
        FakeReader.instances.append(self)

    def frames(self):
        for ts, objs in FakeReader.script:
            frame = np.zeros((90, 160, 3), dtype=np.uint8)
            yield ts, frame


class FakeInference:
    def __init__(self, *args, **kwargs):
        self.provider = "cpu"
        self.script = {}

    def detect(self, frame, label_filter=None):
        ts = FakeInference.current_ts
        objs = FakeInference.script.get(ts, [])
        if label_filter is not None:
            allowed = {l.lower() for l in label_filter}
            objs = [o for o in objs if o.label.lower() in allowed]
        return objs


def ball(x, y, w=0.10):
    return DetectedObject("ball", 0.95, BoundingBox(x - w / 2, y - w / 2, w, w))


def rim():
    return DetectedObject("rim", 0.9, BoundingBox(0.40, 0.10, 0.20, 0.05))


def test_analyze_builds_result_and_clips(tmp_path: Path, monkeypatch):
    FakeReader.instances = []
    FakeReader.script = [(0.0, []), (0.04, [rim()]), (0.08, [ball(0.50, 0.125)]), (0.12, [ball(0.50, 0.20)])]
    FakeInference.script = {}
    FakeInference.current_ts = 0.0

    def fake_frames(self):
        for ts, objs in FakeReader.script:
            FakeInference.current_ts = ts
            yield ts, np.zeros((90, 160, 3), dtype=np.uint8)

    monkeypatch.setattr(FakeReader, "frames", fake_frames)
    monkeypatch.setattr(analyzer, "VideoReader", FakeReader)
    monkeypatch.setattr(analyzer, "YoloOnnxInference", FakeInference)

    cfg = AnalysisConfig(
        calibration_frames=1,
        initial_calibrated_box=BoundingBox(0.40, 0.10, 0.20, 0.05),
        event_cooldown=0.0,
        periodic_recalibration_interval=None,
        emit_ambiguous_goals=True,
    )
    logger = HMLogger(tmp_path / "run.log")
    result = analyzer.analyze_video(
        video_path=tmp_path / "v.mp4",
        config=cfg,
        inference=FakeInference(),
        out_dir=tmp_path / "out",
        logger=logger,
        model_name="test-model",
        model_sha256="abc",
        provider="cpu",
        emit_clips=False,
        emit_thumbs=False,
    )
    assert result["schemaVersion"] == 1
    assert result["summary"]["goals"] >= 1
    assert result["summary"]["log"] == str(tmp_path / "run.log")
    assert all({"index", "timestamp", "start", "end", "status"} <= set(e) for e in result["events"])
    logger.close()
```

补充一个测试，验证剪辑是**边识别边剪辑**而不是等分析循环结束后才导出：

```python
import threading


def test_analyze_exports_clips_concurrently_while_reading(tmp_path: Path, monkeypatch):
    started = threading.Event()
    release = threading.Event()

    class SlowClipReader:
        def __init__(self, path, start_time=None, end_time=None, rotate180=False):
            self.meta = VideoMeta(Path(path), duration=10.0, fps=25.0, width=160, height=90)
            self.swaps_axes = False

        def frames(self):
            for ts, objs in [
                (0.0, []), (0.04, [ball(0.50, 0.125)]),
                (0.08, [ball(0.50, 0.17)]), (0.12, [ball(0.50, 0.20)]),
                (0.16, []),
            ]:
                if ts == 0.16:
                    # 读取还没结束时，后台剪辑必须已经被提交并开始执行
                    assert started.wait(1.0), "clip export did not start during analysis"
                    release.set()
                FakeInference.current_ts = ts
                FakeInference.script[ts] = objs
                yield ts, np.zeros((90, 160, 3), dtype=np.uint8)

    def fake_clip_video(source, start, duration, output, **kwargs):
        started.set()
        assert release.wait(1.0)
        Path(output).parent.mkdir(parents=True, exist_ok=True)
        Path(output).write_bytes(b"clip")
        return Path(output)

    def fake_thumb(source, timestamp, output, **kwargs):
        Path(output).parent.mkdir(parents=True, exist_ok=True)
        Path(output).write_bytes(b"thumb")
        return Path(output)

    monkeypatch.setattr(analyzer, "VideoReader", SlowClipReader)
    monkeypatch.setattr(analyzer, "YoloOnnxInference", FakeInference)
    monkeypatch.setattr(analyzer, "clip_video", fake_clip_video)
    monkeypatch.setattr(analyzer, "save_thumbnail", fake_thumb)
    FakeInference.script = {}
    FakeInference.current_ts = 0.0
    cfg = AnalysisConfig(
        calibration_frames=1,
        initial_calibrated_box=BoundingBox(0.40, 0.10, 0.20, 0.05),
        event_cooldown=0.0,
        periodic_recalibration_interval=None,
    )
    result = analyzer.analyze_video(
        video_path=tmp_path / "v.mp4", config=cfg, inference=FakeInference(),
        out_dir=tmp_path / "out", logger=HMLogger(tmp_path / "run.log"),
        model_name="m", model_sha256="x", provider="cpu",
        emit_clips=True, emit_thumbs=True, clip_config=ClipConfig(lead_time=1.0, trail_time=1.0),
    )
    assert result["events"][0]["clip"].endswith("clip_1_0s.mp4")
    assert result["events"][0]["thumb"] is not None
```

补充一个针对 `finish_motion_verification` 行为的单元测试（直接构造 `NetMotionSample` 列表和 `ball_sightings`，调用 `analyzer._finish_motion_verification` 辅助函数）：

```python
def test_net_motion_upgrades_ambiguous_and_keeps_confirmed(tmp_path: Path):
    from highlightmoment_cli.logic.net_motion import NetMotionGate, NetMotionSample

    cfg = AnalysisConfig(net_motion_verification=True, net_motion_confirm_threshold=0.02, emit_ambiguous_goals=False)
    samples = [NetMotionSample(4.35 + i * 0.05, 0.05, 5.0) for i in range(10)]
    sightings = [
        analyzer.BallSighting(3.8, (0.5, 0.12)),
        analyzer.BallSighting(4.1, (0.5, 0.13)),
        analyzer.BallSighting(5.0, (0.5, 0.18)),
    ]
    event = analyzer.DetectedEvent(
        timestamp=4.0,
        verdict=analyzer.GoalVerdict.AMBIGUOUS,
        evidence=analyzer.GoalEvidence(True, 0.1, analyzer.GoalStage2Outcome.INSUFFICIENT_FRAMES, 1, 0.01, 0.01),
        confidence=0.8,
    )
    out = analyzer._finish_motion_verification(
        event, 4.0, cfg,
        samples=samples,
        sightings=sightings,
        rim_box=BoundingBox(0.40, 0.10, 0.20, 0.05),
        logger=HMLogger(tmp_path / "m.log"),
    )
    assert out is not None
    assert out.verdict is analyzer.GoalVerdict.MADE
    assert out.evidence.net_motion_score == pytest.approx(0.05)
```

- [ ] **Step 2: 运行测试确认失败**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_analyzer.py -v`
Expected: FAIL，`ModuleNotFoundError`

- [ ] **Step 3: 实现 `output/schema.py`**

```python
from __future__ import annotations


def build_result(
    video: dict,
    config: dict,
    model: dict,
    summary: dict,
    events: list[dict],
    warnings: list[dict],
) -> dict:
    return {
        "schemaVersion": 1,
        "video": video,
        "config": config,
        "model": model,
        "summary": summary,
        "events": events,
        "warnings": warnings,
    }
```

- [ ] **Step 4: 实现 `analyzer.py`**

逐项移植 `VideoAnalysisService.swift` 第 142–625 行的流程：
- `probe_video` / `VideoReader` 获取元数据与帧迭代；`start_time = config.start_time or 0.0`，`end_time = config.end_time or meta.duration`；`swaps_axes = getattr(reader, "swaps_axes", False)`。
- 初始已校准：`logic.is_calibrated` 且 `locked_rim_box` 有效时，先触发一次 `CalibratedEvent(box)`（对应 Swift 第 204–212 行），随后推理标签切到 `object_labels`。
- 采样：`sparse_interval = max(0.0, max(1, config.frame_skip) / 30.0 - 0.004)`，`dense_interval = 1.0 / 32.0`；`last_infer_timestamp = -100.0`；`required = dense_interval if (not logic.is_calibrated or logic.should_use_dense_sampling) else sparse_interval`；`if timestamp - last_infer_timestamp < required and timestamp >= last_infer_timestamp:` 跳过推理（但先执行篮网采样 `record_net_motion` 和 `pump_motion_verification`）。
- 标签过滤：初始 `label_filter = config.object_labels` 若 `config.initial_calibrated_box` 有效，否则 `config.target_labels`；收到 `CalibratedEvent` 后切到 `config.object_labels`。周期检查的那一帧推理前临时用 `config.target_labels | config.object_labels`，检查完立即切回 `config.object_labels`（对应 Swift 第 272–293 行）。
- 每帧推理后：`last_ball_boxes = [obj.bbox for obj in objects if obj.label.lower() in config.object_labels]`；`config.net_motion_verification` 时维护 `ball_sightings`（先删除 `timestamp < ts - 3.0` 的旧项，再为每个球框追加 `BallSighting(ts, center)`）。`record_net_motion` 在每个原始帧、采样判断之前调用：`if not config.net_motion_verification or swaps_axes or logic.locked_rim_box is None: return`；`gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)`（已按显示方向/rotate180 旋转），用**上一帧推理得到的** `last_ball_boxes` 调 `NetMotionSampler.sample(gray, timestamp, logic.locked_rim_box, last_ball_boxes)`；样本保留最近 3.0 秒（删除 `timestamp < ts - 3.0` 的样本，若全过期则清空）。`swaps_axes` 为旋转元数据 90°/270°，不是 `height > width`。
- `periodic_recalibration_interval`：`last_rim_check_time = start_time`；已校准且间隔非空时，按 `wait_interval = 2.0 if logic.needs_followup_rim_check else interval`，每 `timestamp - last_rim_check_time >= wait_interval` 调用 `logic.check_periodic_rim_recalibration(objects, timestamp)`，更新 `last_rim_check_time`；若篮筐框变化，重新触发 `CalibratedEvent`。
- 事件处理：`CalibratedEvent` 切标签；`DetectedEvent` 若 `net_motion_verification` 开启则加入 `pending_motion_events`，否则直接 `_emit_event`；`_pump_motion_verification` 在每个帧循环调用（包括跳过推理的帧），窗口：`ambiguous` 用 `NetMotionGate.PROMOTION_REAPPEAR_END`，已确认用 `NetMotionGate.POST_WINDOW_END`；`if now + 1e-6 < pending.timestamp + window_end` 继续等待，否则调用 `_finish_motion_verification`。
- 事件编号与顺序：**在 `_emit_event` 最终输出事件时**分配 `index = config.starting_event_index + event_count`（先 `event_count += 1`，第一个事件为 `starting_event_index + 1`），按输出顺序 append 到 events；**不要**在循环结束后按时间重新排序或重新编号（与 Swift `handleEvent` 一致）。
- 视频结束：先 `logic.flush_pending_goal(end_time)` 并交给事件处理，再 `flush_motion_verification` 结算剩余 pending；最后等待所有后台剪辑/缩略图任务完成，再构造结果。
- `_finish_motion_verification` 照 `VideoAnalysisService.swift` 第 445–519 行：
  - `average_activity` 为 `None` → 直接输出原事件（不附 `net_motion_score`）；
  - `transient_peak` + `ball_descends_before_anchor` 组成 `transient_accepted`（仅确认进球，阈值 `0.12`；无 `locked_rim_box` 时 `ball_descends` 视为 `True`）；
  - `activity.mean >= net_motion_threshold or transient_accepted` 不满足时：确认进球保留（附 `net_motion_score`），待确认事件直接丢弃并返回；
  - 满足且原事件为 `AMBIGUOUS` 且 `activity.mean >= net_motion_confirm_threshold`：检查 `ball_crosses_rim_downward`（无 `locked_rim_box` 时视为 `True`），通过则升级为 `MADE` 并附 score；不通过时**不要直接 return**，继续走下面的待确认保留规则（Swift 第 511 行只记日志后 fallthrough）；
  - 未升级的 `AMBIGUOUS` 仅在 `emit_ambiguous_goals` 时保留（附 score），否则丢弃。
- 剪辑与缩略图（**边识别边剪辑**，对齐 Swift `handleEvent` + `exportGroup`）：
  - 在分析开始前创建 `ThreadPoolExecutor(max_workers=clip_config.max_concurrent_exports)`（默认 2）。
  - 每次 `_emit_event` 最终输出事件（分配 index 后）立即提交一个后台任务：若 `emit_clips`，按 `start=max(0, ts-lead)`、`end=min(video_duration, ts+trail)`、`duration=end-start` 调 `clip_video(..., rotate180=clip_config.rotate180, timeout=clip_config.export_timeout)`，输出路径 `out_dir / clip_filename(index, timestamp, clip_config.include_timestamp_in_filename)`；若 `emit_thumbs`，调 `thumbs.save_thumbnail` 写 `out_dir/thumbs/{index:03d}.jpg`。单个剪辑/缩略图失败只记 `WarningCode.CLIP_FAILED` / `THUMBNAIL_FAILED` 告警，不中断识别，也不影响事件本身。
  - 后台任务完成后把 `clip` / `thumb` 路径回填到对应事件 dict（加锁或用 `concurrent.futures` 结果在主线程回填）。
  - 循环结束、flush pending / motion verification 之后，调用 `executor.shutdown(wait=True)` 等待全部切片和缩略图落盘，再写结果 JSON；事件没有启用剪辑/缩略图时对应字段为 `null`。
  - 单帧推理异常记 `WarningCode.FRAME_INFERENCE_FAILED` 并跳过该帧（不中断整段视频）。
- 结果 JSON 字段：
  - `video`: `{"path": str(video_path), "duration": ..., "fps": ..., "width": ..., "height": ..., "rotate180": ...}`（width/height 为显示方向尺寸）
  - `config`: `{"sensitivity": ..., "frameSkip": ..., "startTime": ..., "endTime": ...}`
  - `model`: `{"name": model_name, "sha256": model_sha256}`
  - `summary`: `{"goals": len(events), "confirmed": ..., "ambiguous": ..., "elapsedSec": ..., "provider": provider, "log": str(logger.log_path)}`
  - `events`: 每项 `{"index", "timestamp", "start", "end", "confidence", "status", "clip", "thumb", "evidence"}`，`status` 为 `"confirmed"` 或 `"ambiguous"`；`evidence` 用 `dataclasses.asdict` 并把枚举转成 `.value`。
  - `warnings`: 收集列表（含 provider 降级、单帧失败、剪辑/缩略图失败）。
- 进度回调：`progress_cb(fraction)` 在 0.96 前按相对时间计算；循环结束后、等待后台剪辑前可回调 0.98，全部落盘后 1.0。

- [ ] **Step 5: 运行测试确认通过**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_analyzer.py -v`
Expected: PASS

- [ ] **Step 6: 提交**

```bash
git add highlightmoment-cli/src/highlightmoment_cli/analyzer.py highlightmoment-cli/src/highlightmoment_cli/output highlightmoment-cli/tests/unit/test_analyzer.py
git commit -m "feat(cli): orchestrate analysis, adaptive sampling and net motion verification"
```

---

### Task 12: CLI 子命令、doctor 与端到端流程

**Files:**
- Modify: `highlightmoment-cli/src/highlightmoment_cli/cli.py`
- Create: `highlightmoment-cli/src/highlightmoment_cli/doctor.py`
- Test: `highlightmoment-cli/tests/unit/test_doctor.py`
- Test: `highlightmoment-cli/tests/integration/test_cli_analyze.py`

**Interfaces:**
- Consumes: Task 1–11 全部模块。
- Produces: 完整 CLI 子命令 `analyze` / `clip` / `models list|download` / `doctor` / `status` / `wait` / `cancel` / `version`；`doctor.run_doctor(cli_root: Path, json_mode: bool = False) -> tuple[int, dict]`。

- [ ] **Step 1: 写失败测试 `tests/unit/test_doctor.py`**

```python
from pathlib import Path

from highlightmoment_cli import doctor


def test_doctor_reports_checks(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(doctor.shutil, "which", lambda name: None)
    code, report = doctor.run_doctor(tmp_path, json_mode=True)
    assert "checks" in report
    names = {c["name"] for c in report["checks"]}
    assert {"python", "platform", "ffmpeg", "providers", "model"} <= names
    assert report["platform"] in {"macos", "windows", "other"}
    assert code in (0, 3, 4)
```

- [ ] **Step 2: 写失败测试 `tests/integration/test_cli_analyze.py`**

用假推理服务 monkeypatch `cli.YoloOnnxInference` 与 `analyzer.VideoReader`，或直接通过 `cli.main` 驱动：

```python
import json
from pathlib import Path

import pytest

from highlightmoment_cli import cli, analyzer


def test_analyze_command_writes_result_json_and_log(tmp_path: Path, monkeypatch):
    called = {}

    def fake_analyze_video(**kwargs):
        called.update(kwargs)
        return {
            "schemaVersion": 1,
            "video": {"path": str(kwargs["video_path"])},
            "config": {},
            "model": {"name": "test", "sha256": "x"},
            "summary": {"goals": 0, "confirmed": 0, "ambiguous": 0, "elapsedSec": 0.1,
                        "provider": "cpu", "log": str(kwargs["logger"].log_path)},
            "events": [],
            "warnings": [],
        }

    monkeypatch.setattr(cli, "ensure_model", lambda *a, **k: (tmp_path / "m.onnx", type("E", (), {"name": "test", "sha256": "x"})()))
    monkeypatch.setattr(cli, "YoloOnnxInference", lambda *a, **k: type("I", (), {"provider": "cpu"})())
    monkeypatch.setattr(cli, "analyze_video", fake_analyze_video)

    video = tmp_path / "录像 1.mp4"
    video.write_bytes(b"x")
    out = tmp_path / "out"
    code = cli.main(["analyze", str(video), "--out", str(out), "--json"])
    assert code == 0
    assert (out / "result.json").exists()
    data = json.loads((out / "result.json").read_text(encoding="utf-8"))
    assert data["schemaVersion"] == 1
    assert called["emit_clips"] is True
    assert called["emit_thumbs"] is True


def test_models_list_command(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(cli, "load_manifest", lambda root: [])
    code = cli.main(["models", "list", "--json"])
    assert code == 0
```

- [ ] **Step 3: 运行测试确认失败**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_doctor.py tests/integration/test_cli_analyze.py -v`
Expected: FAIL

- [ ] **Step 4: 实现 `doctor.py`**

```python
from __future__ import annotations

import platform as _platform
import shutil
import subprocess
import sys
import time
from pathlib import Path

import numpy as np

from .errors import ErrorCode
from .models.registry import load_manifest, models_cache_dir, sha256_file
from .runtime import current_platform, resolve_provider, provider_chain


def _nvidia_gpu() -> str | None:
    exe = shutil.which("nvidia-smi")
    if not exe:
        return None
    try:
        proc = subprocess.run(
            [exe, "--query-gpu=name", "--format=csv,noheader"],
            capture_output=True, text=True, timeout=3,
        )
        if proc.returncode == 0 and proc.stdout.strip():
            return proc.stdout.strip().splitlines()[0]
    except Exception:  # noqa: BLE001
        pass
    return None


def run_doctor(cli_root: Path, json_mode: bool = False) -> tuple[int, dict]:
    checks: list[dict] = []
    warnings: list[dict] = []
    plat = current_platform()

    py_ok = sys.version_info >= (3, 10)
    checks.append({"name": "python", "ok": py_ok, "detail": sys.version.split()[0]})
    checks.append({"name": "platform", "ok": plat in {"macos", "windows"},
                   "detail": f"{plat} / {_platform.machine()}"})

    try:
        import imageio_ffmpeg
        ffmpeg = imageio_ffmpeg.get_ffmpeg_exe()
        checks.append({"name": "ffmpeg", "ok": Path(ffmpeg).exists(), "detail": ffmpeg})
    except Exception as exc:  # noqa: BLE001
        checks.append({"name": "ffmpeg", "ok": False, "detail": str(exc)})

    deps_ok = True
    dep_details = []
    for mod in ("onnxruntime", "numpy", "cv2", "imageio_ffmpeg"):
        try:
            m = __import__(mod)
            dep_details.append(f"{mod}={getattr(m, '__version__', 'ok')}")
        except Exception as exc:  # noqa: BLE001
            deps_ok = False
            dep_details.append(f"{mod}=MISSING({exc})")
    checks.append({"name": "dependencies", "ok": deps_ok, "detail": ", ".join(dep_details)})

    providers_detail = ""
    chosen = None
    try:
        import onnxruntime as ort
        available = ort.get_available_providers()
        providers_detail = ",".join(available)
        # 选择 provider 需要模型；如果模型缺失则只报告可用列表
        chosen = None
    except Exception as exc:  # noqa: BLE001
        available = []
        providers_detail = f"onnxruntime unavailable: {exc}"
    checks.append({"name": "providers", "ok": bool(available), "detail": providers_detail})

    model_ok = False
    model_detail = "not downloaded"
    model_code = 0
    try:
        entries = load_manifest(cli_root)
        entry = entries[0]
        path = models_cache_dir() / entry.filename
        if path.exists() and sha256_file(path) == entry.sha256:
            model_ok = True
            model_detail = f"{entry.name} sha256 ok"
        else:
            model_detail = f"{entry.name} missing or checksum mismatch ({path})"
            model_code = 3
    except Exception as exc:  # noqa: BLE001
        model_detail = str(exc)
        model_code = 3
    checks.append({"name": "model", "ok": model_ok, "detail": model_detail})

    report = {
        "platform": plat,
        "gpu": _nvidia_gpu(),
        "checks": checks,
        "warnings": warnings,
        "chosenProvider": chosen,
    }
    ok = all(c["ok"] for c in checks if c["name"] in {"python", "platform", "dependencies", "providers"})
    if not ok:
        return 4, report
    if not model_ok:
        return model_code or 3, report
    return 0, report
```

`doctor` 在模型存在时调用 `resolve_provider("auto", available, warmup)` 做一次小样本推理并测量 ms/帧，把 `chosenProvider` 与 `inferenceMs` 写入 report；模型不存在时 `chosenProvider` 为 `None` 且退出码 3。

- [ ] **Step 5: 补全 `cli.py`**

按 spec 实现全部子命令与选项：
- `analyze`：解析参数 → 构造 `AnalysisConfig` / `ClipConfig`（`--lead`/`--trail`/`--rotate180` 传入；`max_concurrent_exports=2`、`include_timestamp_in_filename=True`）→ 创建输出目录（失败 `OUTPUT_DIR_NOT_WRITABLE`）→ `create_run_logger` → `ensure_model` → 构造 `YoloOnnxInference` → `analyze_video(..., clip_config=clip_config)` → 写 `<out>/result.json`（失败 `OUTPUT_WRITE_FAILED`）→ stdout 输出结果 JSON → 返回 0。
- `--no-clip` → `emit_clips=False`；`--no-thumbs` → `emit_thumbs=False`；`--debug` → `debug_mode=True` 且日志级别 `debug`；`--log-format jsonl` → `jsonl=True`。
- `clip`：读取 `--events` 结果 JSON，取 `events[].index` / `events[].timestamp`（`starting_index = events[0]["index"] if events else 1`），用 `probe_video` 取 `video_duration`，调用 `export_clips`（默认 2 并发、`clip_<index>_<int(timestamp)>s.mp4` 命名），输出 `{"clips": [...]}`。
- `models list`：`load_manifest` 输出清单；`models download`：对每个条目调用 `ensure_model(..., allow_download=True)`。
- `doctor`：调用 `run_doctor`，非 JSON 模式打印人类可读报告，返回其退出码。
- `version`：保持 Task 1 行为。
- 所有子命令都支持 `--json`；`--log-file` 指定日志路径；`--provider` 选择 `auto|cpu|cuda|coreml|mps|dml`。
- 任何 `HMError` 都由 `main()` 统一输出（stderr 可读文本 + `--json` 时 stdout 错误对象），返回 `err.exit_code`。

- [ ] **Step 6: 运行测试确认通过**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_doctor.py tests/integration/test_cli_analyze.py -v`
Expected: PASS

- [ ] **Step 7: 提交**

```bash
git add highlightmoment-cli/src/highlightmoment_cli/cli.py highlightmoment-cli/src/highlightmoment_cli/doctor.py highlightmoment-cli/tests/unit/test_doctor.py highlightmoment-cli/tests/integration/test_cli_analyze.py
git commit -m "feat(cli): wire analyze/clip/models/doctor commands"
```

---

### Task 13: 后台任务模式（status / wait / cancel）

**Files:**
- Create: `highlightmoment-cli/src/highlightmoment_cli/jobs.py`
- Modify: `highlightmoment-cli/src/highlightmoment_cli/cli.py`
- Test: `highlightmoment-cli/tests/unit/test_jobs.py`

**Interfaces:**
- Produces:
  - `jobs.JobRecord(job_id, status, progress, pid, result_path, error, created_at, updated_at)`；方法 `to_dict()` / `from_dict()`。
  - `jobs.new_job_id() -> str`；`jobs.create_job(job_id, pid=None) -> JobRecord`；`jobs.update_job(job_id, **fields) -> JobRecord`；`jobs.read_job(job_id) -> JobRecord`；`jobs.cancel_job(job_id) -> JobRecord`；`jobs.wait_job(job_id, timeout=None, poll=0.5) -> JobRecord`。

- [ ] **Step 1: 写失败测试 `tests/unit/test_jobs.py`**

```python
from pathlib import Path

import pytest

from highlightmoment_cli import jobs
from highlightmoment_cli.errors import HMError


def test_job_lifecycle(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(jobs, "jobs_dir", lambda: tmp_path / "jobs")
    job_id = jobs.new_job_id()
    rec = jobs.create_job(job_id, pid=12345)
    assert rec.status == "running"
    assert jobs.read_job(job_id).job_id == job_id
    jobs.update_job(job_id, progress=0.5)
    assert jobs.read_job(job_id).progress == 0.5
    jobs.update_job(job_id, status="completed", result_path=str(tmp_path / "result.json"))
    waited = jobs.wait_job(job_id, timeout=1.0, poll=0.05)
    assert waited.status == "completed"


def test_read_missing_job_raises(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(jobs, "jobs_dir", lambda: tmp_path / "jobs")
    with pytest.raises(HMError) as exc:
        jobs.read_job("nope")
    assert exc.value.code.value == "JOB_NOT_FOUND"


def test_failed_job_carries_error(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(jobs, "jobs_dir", lambda: tmp_path / "jobs")
    job_id = jobs.new_job_id()
    jobs.create_job(job_id)
    error = {"code": "MODEL_NOT_FOUND", "message": "missing", "stage": "model", "hint": "download"}
    jobs.update_job(job_id, status="failed", error=error)
    rec = jobs.wait_job(job_id, timeout=1.0, poll=0.05)
    assert rec.status == "failed"
    assert rec.error["code"] == "MODEL_NOT_FOUND"


def test_cancel_job_kills_pid(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(jobs, "jobs_dir", lambda: tmp_path / "jobs")
    killed = []
    monkeypatch.setattr(jobs, "_kill_pid", lambda pid: killed.append(pid))
    job_id = jobs.new_job_id()
    jobs.create_job(job_id, pid=4321)
    rec = jobs.cancel_job(job_id)
    assert rec.status == "cancelled"
    assert killed == [4321]
```

- [ ] **Step 2: 运行测试确认失败**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_jobs.py -v`
Expected: FAIL，`ModuleNotFoundError`

- [ ] **Step 3: 实现 `jobs.py` 与 CLI 接入**

- `jobs.py`：作业目录 `jobs_dir()/<jobId>/job.json`；`JobRecord` 用 dataclass，`to_dict/from_dict`；`_write` 原子写入（先写 `.tmp` 再 `replace`）；`_kill_pid(pid)`：Windows 用 `subprocess.run(["taskkill", "/PID", str(pid), "/T", "/F"])`，macOS/Linux 用 `os.kill(pid, signal.SIGTERM)`，异常抛 `HMError(JOB_CANCEL_FAILED)`；`wait_job` 轮询直到 `status in {"completed","failed","cancelled"}`，超时返回当前记录（CLI 再决定退出码），支持 `poll` 间隔。
- `cli.py`：
  - `analyze --job`：生成 `jobId`，创建 job 记录（pid 为空），用 `subprocess.Popen([sys.executable, str(HM_PY), "analyze", *forwarded_args, "--job-id", jobId], stdout=DEVNULL, stderr=DEVNULL, start_new_session=True)` 启动子进程（Windows 用 `creationflags=subprocess.CREATE_NEW_PROCESS_GROUP`），更新 `pid`，stdout 输出 `{"jobId": jobId, "status": "running"}`，返回 0。
  - 内部 `--job-id`（`argparse.SUPPRESS`）：子进程在开始时 `update_job(job_id, status="running", pid=os.getpid())`，结束时 `status="completed", result_path=...`；捕获 `HMError` 时 `status="failed", error=err.to_dict()` 并以对应退出码退出；`KeyboardInterrupt`/`CANCELLED` 时 `status="cancelled"`。
  - `status <jobId>`：输出 job 记录 JSON。
  - `wait <jobId> [--timeout S]`：等待结束；`completed` 输出结果 JSON 并返回 0；`failed` 输出 `{"ok": false, "error": rec.error}` 并返回对应错误码（用 `ErrorCode[rec.error["code"]]` 查 `exit_code_for`）；超时返回 4 并报 `INTERNAL_ERROR`（hint 提示使用 `status` 继续查询）。
  - `cancel <jobId>`：调用 `cancel_job`，输出记录 JSON，返回 0。

- [ ] **Step 4: 运行测试确认通过**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_jobs.py -v`
Expected: PASS

- [ ] **Step 5: 提交**

```bash
git add highlightmoment-cli/src/highlightmoment_cli/jobs.py highlightmoment-cli/src/highlightmoment_cli/cli.py highlightmoment-cli/tests/unit/test_jobs.py
git commit -m "feat(cli): add background job mode with status/wait/cancel"
```

---

### Task 14: 模型导出脚本、模型清单、文档与对齐基线

**Files:**
- Create: `highlightmoment-cli/scripts/export_onnx.py`
- Create: `highlightmoment-cli/models/manifest.json`
- Create: `highlightmoment-cli/SKILL.md`
- Create: `highlightmoment-cli/INSTALL.md`
- Create: `highlightmoment-cli/tests/parity/README.md`
- Create: `highlightmoment-cli/tests/parity/compare_results.py`
- Test: `highlightmoment-cli/tests/unit/test_manifest.py`

**Interfaces:**
- Produces: `scripts/export_onnx.py`（开发期工具，不属于运行时依赖）；`models/manifest.json`；`SKILL.md` / `INSTALL.md`；对齐脚本。

- [ ] **Step 1: 写失败测试 `tests/unit/test_manifest.py`**

```python
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def test_manifest_schema():
    data = json.loads((ROOT / "models" / "manifest.json").read_text(encoding="utf-8"))
    assert "models" in data and data["models"]
    entry = data["models"][0]
    for key in ("name", "filename", "sha256", "url", "size_bytes"):
        assert key in entry
    assert entry["filename"].endswith(".onnx")
    assert len(entry["sha256"]) == 64
    assert entry["size_bytes"] > 0


def test_docs_exist():
    for name in ("SKILL.md", "INSTALL.md"):
        assert (ROOT / name).exists()
```

- [ ] **Step 2: 运行测试确认失败**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit/test_manifest.py -v`
Expected: FAIL，`models/manifest.json` 不存在

- [ ] **Step 3: 写 `scripts/export_onnx.py`**

```python
#!/usr/bin/env python3
"""把训练好的 YOLO .pt 导出为 CLI 使用的 ONNX 模型。

用法:
  python scripts/export_onnx.py --pt ../models/yolo26s_3cls_mix_20261213.pt
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

import numpy as np


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--pt", required=True, help="训练权重 .pt 路径")
    parser.add_argument("--out-dir", default=str(Path(__file__).resolve().parent.parent / "models"))
    parser.add_argument("--imgsz", type=int, default=640)
    parser.add_argument("--url", default="")
    args = parser.parse_args()

    from ultralytics import YOLO

    pt = Path(args.pt).resolve()
    if not pt.exists():
        raise SystemExit(f"pt not found: {pt}")
    model = YOLO(str(pt))
    exported = Path(
        model.export(format="onnx", imgsz=args.imgsz, nms=True, simplify=True, opset=12, dynamic=False)
    )
    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    dest = out_dir / f"{pt.stem}.onnx"
    if exported.resolve() != dest.resolve():
        dest.write_bytes(exported.read_bytes())

    import onnxruntime as ort
    session = ort.InferenceSession(str(dest), providers=["CPUExecutionProvider"])
    out_shape = session.get_outputs()[0].shape
    if len(out_shape) != 3 or out_shape[-1] != 6:
        raise SystemExit(f"unexpected ONNX output shape: {out_shape} (expected [1, N, 6])")
    session.run(None, {session.get_inputs()[0].name: np.zeros((1, 3, args.imgsz, args.imgsz), dtype=np.float32)})

    sha = hashlib.sha256(dest.read_bytes()).hexdigest()
    manifest_path = out_dir / "manifest.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8")) if manifest_path.exists() else {"models": []}
    entry = {
        "name": pt.stem,
        "filename": dest.name,
        "sha256": sha,
        "url": args.url or f"https://github.com/griftt/HighlightMoment/releases/download/models-v1/{dest.name}",
        "size_bytes": dest.stat().st_size,
    }
    manifest["models"] = [m for m in manifest["models"] if m["name"] != entry["name"]] + [entry]
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(entry, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
```

运行导出并生成真实 manifest（把导出的 ONNX 上传到 GitHub Release `models-v1`，或让用户手动放置；manifest 里的 sha256/size 由脚本写入）：

Run: `cd highlightmoment-cli && python scripts/export_onnx.py --pt ../models/yolo26s_3cls_mix_20261213.pt`

- [ ] **Step 4: 写 `SKILL.md`**

内容必须包含：
- 能力与适用场景：篮球录像进球检测、切片、缩略图；第一版不含球员分组/ReID；默认本地运行不上传视频。
- 安装：指向 `INSTALL.md`（说明先让 AI 按 INSTALL.md 执行并跑 `doctor`）。
- 命令清单与示例（`analyze` / `clip` / `models list|download` / `doctor` / `status` / `wait` / `cancel` / `version`），标注 stdout 只有 JSON、日志在 `summary.log`。
- 参数说明：`--sensitivity strict|balanced|highRecall`、`--start/--end`、`--rotate180`、`--frame-skip`、`--lead/--trail`、`--no-clip`、`--no-thumbs`、`--provider auto|cpu|cuda|coreml|mps|dml`（macOS 默认 `mps` 走 CoreML GPU/Metal，失败降级 `coreml`→`cpu`）、`--model`、`--no-download`、`--job`、`--log-level`、`--log-format`。
- 结果 JSON 字段说明与 `status` 取值；如何读取 `events[].thumb` 做复核；如何根据 `error.code` + `error.hint` 修复（列出常见错误码：`VIDEO_NOT_FOUND`、`MODEL_NOT_FOUND`、`MODEL_CHECKSUM_MISMATCH`、`PROVIDER_UNAVAILABLE`、`FFMPEG_FAILED`、`JOB_NOT_FOUND`）。
- 后台任务用法（长视频用 `--job`，`status`/`wait`/`cancel`）。

- [ ] **Step 5: 写 `INSTALL.md`**

按平台给出可逐条执行的步骤与自检输出：
1. 前置检查：`python3 --version`（macOS）/ `py -3 --version`（Windows），要求 3.10+；无 Python 给安装地址。
2. 虚拟环境与依赖：
   - macOS：`python3 -m venv .venv && .venv/bin/pip install -r requirements.txt`
   - Windows：`py -3 -m venv .venv && .venv\Scripts\python.exe -m pip install -r requirements.txt`
3. 可选 GPU 运行时（Windows）：`nvidia-smi` 有输出 → `.venv\Scripts\pip.exe install onnxruntime-gpu`；否则可选 `.venv\Scripts\pip.exe install onnxruntime-directml`。macOS 默认 `onnxruntime` 已包含 CoreML EP：自动优先 `mps`（`MLComputeUnits=CPUAndGPU`，Metal GPU，与 PyTorch MPS 同一硬件路径），失败降级 `coreml`（默认 All）→ `cpu`，无需安装 torch 或额外依赖。
4. 模型：`.venv/bin/python hm.py models download`（Windows `.venv\Scripts\python.exe hm.py models download`）；或手动放置到缓存目录（列出 macOS `~/Library/Caches/highlightmoment/models/` 与 Windows `%LOCALAPPDATA%\highlightmoment\models\`）并给出 sha256 校验命令。
5. 自检：`hm.py doctor`，列出期望输出字段（python、platform、dependencies、ffmpeg、providers、model、chosenProvider）。
6. 常见错误：模型缺失、校验失败、provider 不可用、ffmpeg 缺失、含空格/中文路径的引号写法。

- [ ] **Step 6: 写对齐脚本与说明**

`tests/parity/README.md` 说明：选覆盖篮底/新机位的 3–5 段测试视频，用 Swift App 与 `hm.py analyze` 分别运行，比较事件数量与时间戳，允许 ±1.0 秒或一个采样窗口差异。`tests/parity/compare_results.py`：

```python
#!/usr/bin/env python3
import argparse
import json
from pathlib import Path


def load_events(path: Path) -> list[float]:
    data = json.loads(path.read_text(encoding="utf-8"))
    events = data.get("events", data if isinstance(data, list) else [])
    out = []
    for item in events:
        if isinstance(item, dict):
            ts = item.get("timestamp")
            if ts is not None:
                out.append(float(ts))
    return sorted(out)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--swift", required=True, help="Swift 结果 JSON")
    parser.add_argument("--python", required=True, help="Python 结果 JSON")
    parser.add_argument("--tolerance", type=float, default=1.0)
    args = parser.parse_args()
    swift_ts = load_events(Path(args.swift))
    py_ts = load_events(Path(args.python))
    matched = 0
    used = set()
    for ts in swift_ts:
        for i, other in enumerate(py_ts):
            if i in used:
                continue
            if abs(ts - other) <= args.tolerance:
                used.add(i)
                matched += 1
                break
    print(json.dumps({
        "swiftEvents": len(swift_ts),
        "pythonEvents": len(py_ts),
        "matched": matched,
        "unmatchedSwift": len(swift_ts) - matched,
        "unmatchedPython": len(py_ts) - matched,
    }, ensure_ascii=False, indent=2))
    return 0 if len(swift_ts) == len(py_ts) and matched == len(swift_ts) else 1


if __name__ == "__main__":
    raise SystemExit(main())
```

- [ ] **Step 7: 运行全部测试确认通过**

Run: `cd highlightmoment-cli && PYTHONPATH=src python -m pytest tests/unit tests/integration -v`
Expected: PASS

- [ ] **Step 8: 提交**

```bash
git add highlightmoment-cli
git commit -m "docs(cli): add ONNX export script, manifest, SKILL/INSTALL docs and parity harness"
```

---

## Self-Review

- **Spec coverage:** 目录结构与自包含约束（Task 1/14）、错误码枚举与告警枚举（Task 1）、日志与限流（Task 2/11）、配置与 Swift 默认值（Task 3）、追踪器（Task 4）、校准与双阶段状态机（Task 5/6）、篮网运动验证（Task 7）、平台与 provider 自动选择（Task 8）、ONNX 推理（Task 9）、视频读取/剪辑/缩略图（Task 10）、自适应采样与复核编排（Task 11）、CLI 全命令与 doctor（Task 12）、后台任务（Task 13）、安装文档与模型导出（Task 14）。
- **Placeholder scan:** 无 TBD/TODO；长逻辑（状态机、网运动 gate、复核流程）以 Swift 源码精确行号 + 完整常量 + 可执行测试用例固化，测试即验收标准。
- **Type consistency:** `BoundingBox` / `DetectedObject` / `DetectedEvent` / `AnalysisConfig` / `ClipConfig` / `NetMotionSample` / `BallSighting` / `HMLogger` / `HMError` 在跨任务接口块中统一；`clip_filename` / `clip_video` / `export_clips` 参数在 Task 10 定义，Task 11 使用同一签名在事件确认时并发调用 `clip_video`，Task 12 的 `clip` 子命令调用 `export_clips`。
- **Review Focus:** 5 条风险均已在对应任务中安排测试（Task 1/12 路径与编码，Task 8 模型错误，Task 10 视频边界，Task 8/12 provider，Task 2/10/13 日志与任务生命周期）。
