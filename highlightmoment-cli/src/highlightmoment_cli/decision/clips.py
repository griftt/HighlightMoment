from __future__ import annotations

import subprocess
import uuid
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Optional

from ..domain import BoundingBox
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
REVIEW_MAX_FPS = 30
REVIEW_FULL_MAX_BITRATE = "900k"
REVIEW_FULL_BUFSIZE = "1800k"
REVIEW_ROI_MAX_BITRATE = "450k"
REVIEW_ROI_BUFSIZE = "900k"
FAR_RIM_WIDTH_THRESHOLD = 0.06
ROI_RIM_WIDTH_SCALE = 9.0
ROI_MIN_SIDE_RATIO = 0.45
DYNAMIC_ROI_RIM_WIDTH_SCALE = 12.0
DYNAMIC_ROI_MIN_SIDE_RATIO = 0.55
ROI_Y_SHIFT_RATIO = 0.08
ROI_OUTPUT_SIZE = 720
ROI_CLIP_CRF = 24
ROI_REVIEW_START_OFFSET = 1.5
ROI_REVIEW_DURATION = 3.5
ROI_REVIEW_SLOW_FACTOR = 2.0


def review_output_fps(
    source_fps: Optional[float],
    slow_factor: float,
) -> int:
    """Mirror GoalDecisionMediaBuilder outFPS: clamp nominal FPS to [15, 60],
    divide by slow_factor, and clamp output FPS to [15, 30]."""
    if not source_fps or source_fps <= 0:
        return REVIEW_MAX_FPS
    nominal = max(15.0, min(60.0, float(source_fps)))
    return max(15, min(REVIEW_MAX_FPS, round(nominal / max(1.0, slow_factor))))


def should_use_rim_roi(
    rim_box: Optional[BoundingBox],
    frame_width: Optional[int],
    frame_height: Optional[int],
) -> bool:
    """Enable rim-centered ROI zoom for distant cameras with small rims."""
    if rim_box is None or not frame_width or not frame_height:
        return False
    if frame_width <= 0 or frame_height <= 0:
        return False
    return 0.0 < rim_box.width < FAR_RIM_WIDTH_THRESHOLD


def compute_rim_roi_crop(
    rim_box: BoundingBox,
    frame_width: int,
    frame_height: int,
    *,
    roi_scale: float = ROI_RIM_WIDTH_SCALE,
    min_side_ratio: float = ROI_MIN_SIDE_RATIO,
) -> tuple[int, int, int, int]:
    """Compute a clamped, even-sized square crop centered slightly below the rim."""
    short_side = min(int(frame_width), int(frame_height))
    min_side = min(short_side, max(2, round(min_side_ratio * short_side)))
    desired = round(roi_scale * rim_box.width * frame_width)
    side = max(min_side, min(short_side, desired))
    side = max(2, side - (side % 2))
    cx = rim_box.center_x * frame_width
    cy = rim_box.center_y * frame_height
    x0 = max(0, min(frame_width - side, round(cx - side / 2.0)))
    y0 = max(
        0,
        min(frame_height - side, round(cy - side * (0.5 - ROI_Y_SHIFT_RATIO))),
    )
    return int(x0), int(y0), int(side), int(side)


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
    roi: bool = False,
    wide_roi: bool = False,
) -> Path:
    base = clip_path_for(
        clips_dir, index, timestamp, pre, post, rotate180, height=height
    )
    if roi and wide_roi:
        tag = "_review_wide_roi"
    elif roi:
        tag = "_review_roi"
    else:
        tag = "_review"
    return base.with_name(f"{base.stem}{tag}{base.suffix}")


def cut_decision_clip(
    clip_path: Path,
    output: Path,
    *,
    source_fps: Optional[float] = None,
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
    out_fps = review_output_fps(source_fps, REVIEW_SLOW_FACTOR)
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
        "-r",
        str(out_fps),
        "-an",
        "-c:v",
        "libx264",
        "-preset",
        "veryfast",
        "-crf",
        str(CLIP_CRF),
        "-maxrate",
        REVIEW_FULL_MAX_BITRATE,
        "-bufsize",
        REVIEW_FULL_BUFSIZE,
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
    progress_cb: Optional[Callable[[int, int], None]] = None,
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
    results: dict[int, ClipResult] = {}
    total = len(candidates)
    with ThreadPoolExecutor(max_workers=max(1, int(workers))) as pool:
        futures = {pool.submit(cut_one, candidate): candidate for candidate in candidates}
        for done, future in enumerate(as_completed(futures), start=1):
            result = future.result()
            results[result.index] = result
            if progress_cb is not None:
                progress_cb(done, total)
    return results


def review_clip_window(
    timestamp: float,
    duration: float,
    *,
    pre: float = DEFAULT_PRE_SECONDS,
    post: float = DEFAULT_POST_SECONDS,
    start_offset: float = REVIEW_START_OFFSET,
    review_duration: float = REVIEW_DURATION,
) -> tuple[float, float]:
    """Return (start, length) of the slowed review clip within the source video."""
    clip_start = max(0.0, timestamp - pre)
    clip_end = min(duration, timestamp + post)
    review_start = min(clip_end, clip_start + start_offset)
    review_length = min(review_duration, max(0.0, clip_end - review_start))
    return review_start, review_length


def cut_review_clip_from_source(
    video: Path,
    timestamp: float,
    output: Path,
    *,
    duration: float,
    pre: float = DEFAULT_PRE_SECONDS,
    post: float = DEFAULT_POST_SECONDS,
    rotate180: bool = False,
    height: int = CLIP_HEIGHT,
    rim_box: Optional[BoundingBox] = None,
    frame_width: Optional[int] = None,
    frame_height: Optional[int] = None,
    source_fps: Optional[float] = None,
    is_dynamic_camera: bool = False,
    timeout: float = CLIP_TIMEOUT,
    reuse: bool = True,
) -> Path:
    """Cut the slowed, silent review clip directly from the source video."""
    output = Path(output)
    if reuse and output.exists() and output.stat().st_size > 0:
        return output
    use_roi = should_use_rim_roi(rim_box, frame_width, frame_height)
    start_offset = ROI_REVIEW_START_OFFSET if use_roi else REVIEW_START_OFFSET
    review_dur = ROI_REVIEW_DURATION if use_roi else REVIEW_DURATION
    slow_factor = ROI_REVIEW_SLOW_FACTOR if use_roi else REVIEW_SLOW_FACTOR
    crf = ROI_CLIP_CRF if use_roi else CLIP_CRF
    out_fps = review_output_fps(source_fps, slow_factor)
    max_bitrate = REVIEW_ROI_MAX_BITRATE if use_roi else REVIEW_FULL_MAX_BITRATE
    bufsize = REVIEW_ROI_BUFSIZE if use_roi else REVIEW_FULL_BUFSIZE
    review_start, review_length = review_clip_window(
        timestamp,
        duration,
        pre=pre,
        post=post,
        start_offset=start_offset,
        review_duration=review_dur,
    )
    if review_length <= 0:
        raise HMError(
            ErrorCode.INVALID_TIME_RANGE,
            f"invalid review range for candidate at {timestamp:.3f}s",
        )
    output.parent.mkdir(parents=True, exist_ok=True)
    tmp = output.with_name(f"{output.stem}.{uuid.uuid4().hex[:8]}.part{output.suffix}")
    filters = []
    if rotate180:
        filters.append("hflip,vflip")
    if use_roi:
        assert rim_box is not None and frame_width is not None and frame_height is not None
        x0, y0, crop_w, crop_h = compute_rim_roi_crop(
            rim_box,
            frame_width,
            frame_height,
            roi_scale=(
                DYNAMIC_ROI_RIM_WIDTH_SCALE
                if is_dynamic_camera
                else ROI_RIM_WIDTH_SCALE
            ),
            min_side_ratio=(
                DYNAMIC_ROI_MIN_SIDE_RATIO
                if is_dynamic_camera
                else ROI_MIN_SIDE_RATIO
            ),
        )
        filters.append(f"crop={crop_w}:{crop_h}:{x0}:{y0}")
        filters.append(f"scale={ROI_OUTPUT_SIZE}:{ROI_OUTPUT_SIZE}:flags=lanczos")
    else:
        filters.append(f"scale=-2:{height}")
    filters.append(f"setpts={slow_factor:g}*PTS")
    args = [
        ffmpeg_path(),
        "-y",
        "-v",
        "error",
        "-ss",
        f"{review_start:.3f}",
        "-t",
        f"{review_length:.3f}",
        "-i",
        str(video),
        "-map",
        "0:v:0",
        "-sn",
        "-dn",
        "-an",
        "-vf",
        ",".join(filters),
        "-r",
        str(out_fps),
        "-c:v",
        "libx264",
        "-preset",
        "veryfast",
        "-crf",
        str(crf),
        "-maxrate",
        max_bitrate,
        "-bufsize",
        bufsize,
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
            raise HMError(
                ErrorCode.FFMPEG_FAILED, "review clip cut timed out", cause=exc
            ) from exc
        if proc.returncode != 0:
            raise HMError(
                ErrorCode.FFMPEG_FAILED,
                f"ffmpeg exited with {proc.returncode}: {proc.stderr[-400:]}",
            )
        if not tmp.exists() or tmp.stat().st_size == 0:
            raise HMError(
                ErrorCode.CLIP_EXPORT_FAILED, f"clip not created: {output}"
            )
        tmp.replace(output)
    finally:
        tmp.unlink(missing_ok=True)
    return output


def cut_review_clips(
    video: Path,
    candidates: list[Candidate],
    clips_dir: Path,
    *,
    duration: float,
    pre: float = DEFAULT_PRE_SECONDS,
    post: float = DEFAULT_POST_SECONDS,
    rotate180: bool = False,
    height: int = CLIP_HEIGHT,
    rim_box: Optional[BoundingBox] = None,
    frame_width: Optional[int] = None,
    frame_height: Optional[int] = None,
    source_fps: Optional[float] = None,
    is_dynamic_camera: bool = False,
    workers: int = 4,
    timeout: float = CLIP_TIMEOUT,
    logger=None,
    progress_cb: Optional[Callable[[int, int], None]] = None,
) -> dict[int, ClipResult]:
    """Cut only the review clips for candidates, directly from the source video.

    Final deliverable clips are cut later for confirmed events only.
    """
    clips_dir = Path(clips_dir)
    clips_dir.mkdir(parents=True, exist_ok=True)

    def cut_one(candidate: Candidate) -> ClipResult:
        start = max(0.0, candidate.timestamp - pre)
        end = min(duration, candidate.timestamp + post)
        effective_rim = candidate.rim_box or rim_box
        use_roi = should_use_rim_roi(effective_rim, frame_width, frame_height)
        output = decision_clip_path_for(
            clips_dir,
            candidate.index,
            candidate.timestamp,
            pre,
            post,
            rotate180,
            height=height,
            roi=use_roi,
            wide_roi=is_dynamic_camera,
        )
        try:
            cut_review_clip_from_source(
                video,
                candidate.timestamp,
                output,
                duration=duration,
                pre=pre,
                post=post,
                rotate180=rotate180,
                height=height,
                rim_box=effective_rim,
                frame_width=frame_width,
                frame_height=frame_height,
                source_fps=source_fps,
                is_dynamic_camera=is_dynamic_camera,
                timeout=timeout,
            )
            if logger is not None:
                logger.info(
                    "decision",
                    "review clip ready",
                    index=candidate.index,
                    timestamp=round(candidate.timestamp, 3),
                    path=str(output),
                )
            return ClipResult(
                index=candidate.index,
                timestamp=candidate.timestamp,
                path=None,
                start=start,
                end=end,
                decision_path=output,
            )
        except HMError as exc:
            if logger is not None:
                logger.error(
                    "decision",
                    f"review clip cut failed for #{candidate.index}",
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
                    f"review clip cut failed for #{candidate.index}",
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
    results: dict[int, ClipResult] = {}
    total = len(candidates)
    with ThreadPoolExecutor(max_workers=max(1, int(workers))) as pool:
        futures = {pool.submit(cut_one, candidate): candidate for candidate in candidates}
        for done, future in enumerate(as_completed(futures), start=1):
            result = future.result()
            results[result.index] = result
            if progress_cb is not None:
                progress_cb(done, total)
    return results
