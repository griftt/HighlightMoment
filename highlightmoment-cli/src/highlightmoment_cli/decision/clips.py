from __future__ import annotations

import subprocess
import uuid
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path
from typing import Optional

from ..errors import ErrorCode, HMError
from ..video.clipper import ffmpeg_path
from .scanner import Candidate

DEFAULT_PRE_SECONDS = 3.0
DEFAULT_POST_SECONDS = 3.0
CLIP_HEIGHT = 1080
CLIP_CRF = 26
CLIP_AUDIO_BITRATE = "64k"
CLIP_TIMEOUT = 120.0
REVIEW_START_OFFSET = 1.0
REVIEW_DURATION = 4.0
REVIEW_SLOW_FACTOR = 1.5


@dataclass(frozen=True)
class ClipResult:
    index: int
    timestamp: float
    path: Optional[Path]
    start: Optional[float] = None
    end: Optional[float] = None
    error: Optional[str] = None
    error_code: Optional[str] = None
    decision_path: Optional[Path] = None



def clip_path_for(
    clips_dir: Path,
    index: int,
    timestamp: float,
    pre: float,
    post: float,
    rotate180: bool = False,
    height: int = CLIP_HEIGHT,
) -> Path:
    suffix = f"_p{pre:g}_q{post:g}_h{height}"
    if rotate180:
        suffix += "_r180"
    return Path(clips_dir) / f"cand_{index:03d}_{timestamp:.2f}s{suffix}.mp4"


def cut_clip(
    video: Path,
    timestamp: float,
    output: Path,
    *,
    duration: float,
    pre: float = DEFAULT_PRE_SECONDS,
    post: float = DEFAULT_POST_SECONDS,
    rotate180: bool = False,
    height: int = CLIP_HEIGHT,
    timeout: float = CLIP_TIMEOUT,
    reuse: bool = True,
) -> Path:
    output = Path(output)
    if reuse and output.exists() and output.stat().st_size > 0:
        return output
    start = max(0.0, timestamp - pre)
    end = min(duration, timestamp + post)
    clip_duration = end - start
    if clip_duration <= 0:
        raise HMError(
            ErrorCode.INVALID_TIME_RANGE,
            f"invalid clip range for candidate at {timestamp:.3f}s",
        )
    output.parent.mkdir(parents=True, exist_ok=True)
    tmp = output.with_name(f"{output.stem}.{uuid.uuid4().hex[:8]}.part{output.suffix}")
    filters = []
    if rotate180:
        filters.append("hflip,vflip")
    filters.append(f"scale=-2:{height}")
    args = [
        ffmpeg_path(),
        "-y",
        "-v",
        "error",
        "-ss",
        f"{start:.3f}",
        "-t",
        f"{clip_duration:.3f}",
        "-i",
        str(video),
        "-map",
        "0:v:0",
        "-map",
        "0:a:0?",
        "-sn",
        "-dn",
        "-vf",
        ",".join(filters),
        "-c:v",
        "libx264",
        "-preset",
        "veryfast",
        "-crf",
        str(CLIP_CRF),
        "-pix_fmt",
        "yuv420p",
        "-c:a",
        "aac",
        "-b:a",
        CLIP_AUDIO_BITRATE,
        "-ac",
        "1",
        "-movflags",
        "+faststart",
        str(tmp),
    ]
    try:
        try:
            proc = subprocess.run(
                args,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=timeout,
            )
        except subprocess.TimeoutExpired as exc:
            raise HMError(ErrorCode.FFMPEG_FAILED, "clip cut timed out", cause=exc) from exc
        if proc.returncode != 0:
            raise HMError(
                ErrorCode.FFMPEG_FAILED,
                f"ffmpeg exited with {proc.returncode}: {proc.stderr[-400:]}",
            )
        if not tmp.exists() or tmp.stat().st_size == 0:
            raise HMError(ErrorCode.CLIP_EXPORT_FAILED, f"clip not created: {output}")
        tmp.replace(output)
    finally:
        tmp.unlink(missing_ok=True)
    return output


def decision_clip_path_for(
    clips_dir: Path,
    index: int,
    timestamp: float,
    pre: float,
    post: float,
    rotate180: bool = False,
    height: int = CLIP_HEIGHT,
) -> Path:
    base = clip_path_for(
        clips_dir, index, timestamp, pre, post, rotate180, height=height
    )
    return base.with_name(f"{base.stem}_review{base.suffix}")


def cut_decision_clip(
    clip_path: Path,
    output: Path,
    *,
    timeout: float = CLIP_TIMEOUT,
    reuse: bool = True,
) -> Path:
    """Build the slowed, silent review clip sent to Decision 2."""
    clip_path = Path(clip_path)
    output = Path(output)
    if reuse and output.exists() and output.stat().st_size > 0:
        return output
    output.parent.mkdir(parents=True, exist_ok=True)
    tmp = output.with_name(f"{output.stem}.{uuid.uuid4().hex[:8]}.part{output.suffix}")
    args = [
        ffmpeg_path(),
        "-y",
        "-v",
        "error",
        "-ss",
        f"{REVIEW_START_OFFSET:.3f}",
        "-t",
        f"{REVIEW_DURATION:.3f}",
        "-i",
        str(clip_path),
        "-vf",
        f"setpts={REVIEW_SLOW_FACTOR:g}*PTS",
        "-an",
        "-c:v",
        "libx264",
        "-preset",
        "veryfast",
        "-crf",
        str(CLIP_CRF),
        "-pix_fmt",
        "yuv420p",
        "-movflags",
        "+faststart",
        str(tmp),
    ]
    try:
        try:
            proc = subprocess.run(
                args,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=timeout,
            )
        except subprocess.TimeoutExpired as exc:
            raise HMError(ErrorCode.FFMPEG_FAILED, "review clip cut timed out", cause=exc) from exc
        if proc.returncode != 0:
            raise HMError(
                ErrorCode.FFMPEG_FAILED,
                f"ffmpeg exited with {proc.returncode}: {proc.stderr[-400:]}",
            )
        if not tmp.exists() or tmp.stat().st_size == 0:
            raise HMError(ErrorCode.CLIP_EXPORT_FAILED, f"review clip not created: {output}")
        tmp.replace(output)
    finally:
        tmp.unlink(missing_ok=True)
    return output


def cut_candidate_clips(
    video: Path,
    candidates: list[Candidate],
    clips_dir: Path,
    *,
    duration: float,
    pre: float = DEFAULT_PRE_SECONDS,
    post: float = DEFAULT_POST_SECONDS,
    rotate180: bool = False,
    height: int = CLIP_HEIGHT,
    workers: int = 4,
    timeout: float = CLIP_TIMEOUT,
    logger=None,
) -> dict[int, ClipResult]:
    clips_dir = Path(clips_dir)
    clips_dir.mkdir(parents=True, exist_ok=True)

    def cut_one(candidate: Candidate) -> ClipResult:
        start = max(0.0, candidate.timestamp - pre)
        end = min(duration, candidate.timestamp + post)
        output = clip_path_for(
            clips_dir,
            candidate.index,
            candidate.timestamp,
            pre,
            post,
            rotate180,
            height=height,
        )
        try:
            cut_clip(
                video,
                candidate.timestamp,
                output,
                duration=duration,
                pre=pre,
                post=post,
                rotate180=rotate180,
                height=height,
                timeout=timeout,
            )
            review_output = decision_clip_path_for(
                clips_dir,
                candidate.index,
                candidate.timestamp,
                pre,
                post,
                rotate180,
                height=height,
            )
            cut_decision_clip(output, review_output, timeout=timeout)
            if logger is not None:
                logger.info(
                    "decision",
                    "candidate clip ready",
                    index=candidate.index,
                    timestamp=round(candidate.timestamp, 3),
                    path=str(output),
                )
            return ClipResult(
                index=candidate.index,
                timestamp=candidate.timestamp,
                path=output,
                start=start,
                end=end,
                decision_path=review_output,
            )
        except HMError as exc:
            if logger is not None:
                logger.error(
                    "decision",
                    f"candidate clip cut failed for #{candidate.index}",
                    exc=exc,
                )
            return ClipResult(
                index=candidate.index,
                timestamp=candidate.timestamp,
                path=None,
                start=start,
                end=end,
                error=exc.message,
                error_code=exc.code.value,
            )
        except Exception as exc:  # noqa: BLE001
            if logger is not None:
                logger.error(
                    "decision",
                    f"candidate clip cut failed for #{candidate.index}",
                    exc=exc,
                )
            return ClipResult(
                index=candidate.index,
                timestamp=candidate.timestamp,
                path=None,
                start=start,
                end=end,
                error=f"{type(exc).__name__}: {exc}",
                error_code=ErrorCode.FFMPEG_FAILED.value,
            )

    if not candidates:
        return {}
    with ThreadPoolExecutor(max_workers=max(1, int(workers))) as pool:
        results = list(pool.map(cut_one, candidates))
    return {result.index: result for result in results}
