from __future__ import annotations

import json
import sys
import threading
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
        self._lock = threading.RLock()
        self._fp = self.log_path.open("a", encoding="utf-8")

    def close(self) -> None:
        with self._lock:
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
        with self._lock:
            self._fp.write(line + "\n")
            self._fp.flush()
            if self._stream is not None:
                try:
                    self._stream.write(line + "\n")
                    self._stream.flush()
                except Exception:  # noqa: BLE001
                    pass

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
