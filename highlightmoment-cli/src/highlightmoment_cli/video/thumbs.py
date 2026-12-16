from __future__ import annotations

import subprocess
import uuid
from pathlib import Path

from ..errors import ErrorCode, HMError
from .clipper import ffmpeg_path


def save_thumbnail(
    source: Path,
    timestamp: float,
    output: Path,
    rotate180: bool = False,
) -> Path:
    output = Path(output)
    output.parent.mkdir(parents=True, exist_ok=True)
    tmp = output.with_name(f"{output.stem}.{uuid.uuid4().hex[:8]}.part{output.suffix}")
    args = [
        ffmpeg_path(),
        "-y",
        "-ss",
        f"{max(0.0, timestamp):.3f}",
        "-i",
        str(source),
        "-frames:v",
        "1",
    ]
    if rotate180:
        args += ["-vf", "hflip,vflip"]
    args += ["-q:v", "2", str(tmp)]
    try:
        try:
            proc = subprocess.run(
                args,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=60,
            )
        except subprocess.TimeoutExpired as exc:
            raise HMError(ErrorCode.INTERNAL_ERROR, "thumbnail timed out", cause=exc) from exc
        if proc.returncode != 0 or not tmp.exists():
            raise HMError(ErrorCode.INTERNAL_ERROR, f"thumbnail failed: {proc.stderr[-300:]}")
        tmp.replace(output)
    finally:
        tmp.unlink(missing_ok=True)
    return output
