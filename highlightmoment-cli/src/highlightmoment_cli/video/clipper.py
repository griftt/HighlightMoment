from __future__ import annotations

import subprocess
import uuid
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from ..errors import ErrorCode, HMError


def ffmpeg_path() -> str:
    try:
        import imageio_ffmpeg

        return imageio_ffmpeg.get_ffmpeg_exe()
    except Exception as exc:  # noqa: BLE001
        raise HMError(
            ErrorCode.FFMPEG_NOT_FOUND,
            f"ffmpeg not available: {exc}",
            cause=exc,
        ) from exc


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


def clip_filename(
    index: int,
    timestamp: float,
    include_timestamp_in_filename: bool = True,
) -> str:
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
    tmp = output.with_name(f"{output.stem}.{uuid.uuid4().hex[:8]}.part{output.suffix}")
    args = ["-y", "-ss", f"{start:.3f}", "-i", str(source), "-t", f"{duration:.3f}"]
    if rotate180:
        args += ["-vf", "hflip,vflip"]
    args += [
        "-c:v", "libx264", "-preset", "fast", "-crf", "18",
        "-c:a", "aac", "-movflags", "+faststart", str(tmp),
    ]
    try:
        _run_ffmpeg(args, timeout=timeout)
        if not tmp.exists() or tmp.stat().st_size == 0:
            raise HMError(ErrorCode.CLIP_EXPORT_FAILED, f"clip not created: {output}")
        tmp.replace(output)
    finally:
        tmp.unlink(missing_ok=True)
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
        if logger is not None:
            logger.info(
                "clip",
                "clip export started",
                index=index,
                start=round(start, 3),
                end=round(end, 3),
                output=str(output),
            )
        try:
            clip_video(source, start, duration, output, rotate180=rotate180, timeout=timeout)
            if logger is not None:
                logger.info("clip", "clip exported", index=index, path=str(output))
            return {
                "index": index,
                "timestamp": ts,
                "start": start,
                "end": end,
                "path": str(output),
                "ok": True,
            }
        except HMError as exc:
            if logger is not None:
                logger.error("clip", f"clip export failed for #{index}", exc=exc)
            return {
                "index": index,
                "timestamp": ts,
                "start": start,
                "end": end,
                "path": None,
                "ok": False,
                "error": exc.to_dict(),
            }

    with ThreadPoolExecutor(max_workers=max(1, max_workers)) as pool:
        futures = [pool.submit(export_one, offset, ts) for offset, ts in enumerate(timestamps)]
        results = [f.result() for f in futures]
    return results
