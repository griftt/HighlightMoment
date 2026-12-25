from __future__ import annotations

import time
from concurrent.futures import Future, ThreadPoolExecutor
from dataclasses import asdict, replace
from enum import Enum
from pathlib import Path
from typing import Callable, Optional

import cv2

from .config import AnalysisConfig, ClipConfig
from .domain import (
    AnalysisEvent,
    BoundingBox,
    CalibratedEvent,
    CalibratingEvent,
    DetectedEvent,
    GoalEvidence,
    GoalStage2Outcome,
    GoalVerdict,
)
from .errors import ErrorCode, HMError, WarningCode
from .logic.analysis_logic import AnalysisLogicService
from .logic.rim_roi import (
    compute_locked_rim_roi,
    crop_roi,
    map_objects_from_roi,
    should_apply_locked_rim_roi,
)
from .logic.net_motion import (
    BallSighting,
    NetMotionGate,
    NetMotionSample,
    NetMotionSampler,
)
from .logging_utils import HMLogger, ProgressThrottle
from .models.yolo_onnx import YoloOnnxInference
from .output.schema import build_result
from .video.clipper import clip_filename, clip_video
from .video.reader import VideoReader
from .video.reference_frame import save_reference_images
from .video.thumbs import save_thumbnail

DENSE_INTERVAL = 1.0 / 32.0
SAMPLE_RETENTION_SECONDS = 3.0
MAX_CONSECUTIVE_INFERENCE_FAILURES = 5


def _log_info(logger, message: str, **fields) -> None:
    if logger is not None:
        logger.info("analyzer", message, **fields)


def _log_warn(logger, message: str, **fields) -> None:
    if logger is not None:
        logger.warn("analyzer", message, **fields)


def _log_debug(logger, message: str, **fields) -> None:
    if logger is not None:
        logger.debug("analyzer", message, **fields)


def _evidence_to_dict(evidence: Optional[GoalEvidence]) -> Optional[dict]:
    if evidence is None:
        return None
    data = asdict(evidence)
    for key, value in list(data.items()):
        if isinstance(value, Enum):
            data[key] = value.value
    return data


def _with_net_motion_score(
    event: DetectedEvent,
    score: float,
) -> DetectedEvent:
    if event.evidence is None:
        return event
    return replace(
        event,
        evidence=replace(event.evidence, net_motion_score=score),
    )


def _finish_motion_verification(
    event: DetectedEvent,
    anchor: float,
    config: AnalysisConfig,
    samples: list[NetMotionSample],
    sightings: list[BallSighting],
    rim_box: Optional[BoundingBox],
    logger=None,
) -> Optional[DetectedEvent]:
    activity = NetMotionGate.average_activity(anchor, samples)
    if activity is None:
        return event
    mean_activity = activity[0]
    transient_peak = NetMotionGate.transient_peak(anchor, samples)
    ball_descends = (
        NetMotionGate.ball_descends_before_anchor(anchor, sightings)
        if rim_box is not None
        else True
    )
    transient_accepted = (
        event.verdict is GoalVerdict.MADE
        and (transient_peak if transient_peak is not None else 0.0)
        >= NetMotionGate.TRANSIENT_PEAK_THRESHOLD
        and ball_descends
    )
    if not (
        mean_activity >= config.net_motion_threshold or transient_accepted
    ):
        if event.verdict is GoalVerdict.MADE:
            _log_warn(
                logger,
                "net motion weak, keeping confirmed goal",
                motion=round(mean_activity, 3),
                peak=round(transient_peak or 0.0, 3),
            )
            return _with_net_motion_score(event, mean_activity)
        _log_info(
            logger,
            "net motion rejected pending goal",
            motion=round(mean_activity, 3),
            peak=round(transient_peak or 0.0, 3),
        )
        return None

    if (
        event.verdict is GoalVerdict.AMBIGUOUS
        and mean_activity >= config.net_motion_confirm_threshold
    ):
        ball_reappeared = (
            NetMotionGate.ball_crosses_rim_downward(anchor, rim_box, sightings)
            if rim_box is not None
            else True
        )
        if ball_reappeared:
            upgraded = _with_net_motion_score(event, mean_activity)
            _log_info(
                logger,
                "net motion upgraded pending goal",
                motion=round(mean_activity, 3),
            )
            return replace(upgraded, verdict=GoalVerdict.MADE)
        _log_info(
            logger,
            "net motion upgrade blocked: ball did not reappear below rim",
            motion=round(mean_activity, 3),
        )

    if event.verdict is GoalVerdict.AMBIGUOUS and not config.emit_ambiguous_goals:
        return None
    return _with_net_motion_score(event, mean_activity)


def _record_calibration_failure(
    out_dir: Path,
    frame,
    logger,
    warnings: list[dict],
) -> None:
    raw_path: Optional[str] = None
    grid_path: Optional[str] = None
    if frame is not None:
        try:
            raw, grid = save_reference_images(
                frame, out_dir, "calibration_frame"
            )
            raw_path, grid_path = str(raw), str(grid)
        except Exception as exc:  # noqa: BLE001
            _log_warn(
                logger,
                "failed to save calibration frame",
                error=str(exc),
            )
    hint = (
        "Inspect the calibration frame grid, mark only the iron rim ring on "
        "at least 5 reference frames, confirm the marked boxes with the user, "
        "then re-run analyze with --rim-box x,y,w,h (median of the 5 boxes) "
        "in normalized 0-1 coordinates "
        "(for example: --rim-box 0.42,0.18,0.16,0.10)."
    )
    warning = {
        "code": WarningCode.CALIBRATION_LOW_CONFIDENCE.value,
        "message": (
            "rim calibration failed: no stable rim was detected; results may "
            "be empty for non-under-hoop camera angles"
        ),
        "hint": hint,
    }
    if grid_path is not None:
        warning["frame"] = grid_path
    if raw_path is not None:
        warning["rawFrame"] = raw_path
    warnings.append(warning)
    _log_warn(
        logger,
        "rim calibration failed; mark rim manually and re-run with --rim-box",
        frame=grid_path or "unavailable",
        hint=hint,
    )


def analyze_video(
    video_path: Path,
    config: AnalysisConfig,
    inference,
    out_dir: Path,
    logger: HMLogger,
    model_name: str,
    model_sha256: str,
    provider: str,
    emit_clips: bool = True,
    emit_thumbs: bool = True,
    clip_config: Optional[ClipConfig] = None,
    progress_cb: Optional[Callable[[float], None]] = None,
    warnings: Optional[list[dict]] = None,
) -> dict:
    start_clock = time.perf_counter()
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    if clip_config is None:
        clip_config = ClipConfig()
    if warnings is None:
        warnings = []

    video_path = Path(video_path)
    fps_cap = None if config.net_motion_verification else 30.0
    _log_info(
        logger,
        "opening video",
        path=str(video_path),
        start=config.start_time,
        end=config.end_time,
        rotate180=config.rotate180,
    )
    reader = VideoReader(
        video_path,
        start_time=config.start_time,
        end_time=config.end_time,
        rotate180=config.rotate180,
        max_fps=fps_cap,
        logger=logger,
    )
    meta = reader.meta
    start_time = 0.0 if config.start_time is None else float(config.start_time)
    end_time = meta.duration if config.end_time is None else float(config.end_time)
    total_duration = max(0.001, end_time - start_time)
    swaps_axes = getattr(
        reader, "swaps_axes", getattr(meta, "swaps_axes", False)
    )
    _log_info(
        logger,
        "video ready",
        duration=round(meta.duration, 3),
        fps=round(meta.fps, 3),
        width=meta.width,
        height=meta.height,
        rotation=meta.rotation,
        max_fps=fps_cap,
        net_motion_verification=config.net_motion_verification,
    )

    logic = AnalysisLogicService(
        config,
        log_callback=(
            (lambda message: _log_debug(logger, message)) if logger else None
        ),
    )

    rim_labels = set(config.target_labels) | set(config.hoop_fallback_labels)
    dynamic_labels = rim_labels | set(config.object_labels)
    is_dynamic_camera = config.camera_mode == "dynamic"
    label_filter = set(rim_labels)
    oriented_aspect = max(0.1, meta.width / max(1, meta.height))
    active_roi: Optional[BoundingBox] = None
    last_roi_logged: Optional[BoundingBox] = None

    def refresh_locked_rim_roi() -> None:
        nonlocal active_roi, last_roi_logged
        if is_dynamic_camera:
            active_roi = None
            return
        rim_box = logic.locked_rim_box
        if rim_box is not None and should_apply_locked_rim_roi(
            rim_box, oriented_aspect, config.enable_locked_rim_roi
        ):
            active_roi = compute_locked_rim_roi(rim_box, oriented_aspect)
            if active_roi != last_roi_logged:
                last_roi_logged = active_roi
                _log_info(
                    logger,
                    "locked rim roi enabled",
                    x=round(active_roi.x, 4),
                    y=round(active_roi.y, 4),
                    width=round(active_roi.width, 4),
                    height=round(active_roi.height, 4),
                )
        else:
            active_roi = None

    if logic.is_calibrated and logic.locked_rim_box is not None:
        label_filter = set(dynamic_labels) if is_dynamic_camera else set(config.object_labels)
        _log_info(
            logger,
            "using preset locked rim",
            x=round(logic.locked_rim_box.x, 4),
            y=round(logic.locked_rim_box.y, 4),
        )
        refresh_locked_rim_roi()

    sparse_interval = max(0.0, max(1, config.frame_skip) / 30.0 - 0.004)
    last_infer_timestamp = -100.0
    last_rim_check_time = start_time
    consecutive_inference_failures = 0
    progress_throttle = ProgressThrottle(min_interval=5.0, min_wall_interval=2.0)
    inferred_frames = 0
    last_timestamp = start_time
    _log_info(
        logger,
        "analysis started",
        provider=provider,
        model=model_name,
        video=str(video_path),
        duration=round(meta.duration, 3),
        fps=round(meta.fps, 3),
        sensitivity=config.sensitivity,
        frame_skip=config.frame_skip,
        out=str(out_dir),
    )
    event_count = 0
    events_out: list[dict] = []
    futures: list[tuple[dict, Future]] = []
    calibration_target_time = start_time + min(1.0, total_duration / 2.0)
    calibration_frame = None
    calibration_frame_time: Optional[float] = None

    net_motion_sampler = NetMotionSampler()
    net_motion_samples: list[NetMotionSample] = []
    pending_motion_events: list[DetectedEvent] = []
    last_ball_boxes: list[BoundingBox] = []
    ball_sightings: list[BallSighting] = []

    executor = ThreadPoolExecutor(
        max_workers=max(1, clip_config.max_concurrent_exports)
    )

    def record_net_motion(frame, timestamp: float) -> None:
        if (
            not config.net_motion_verification
            or swaps_axes
            or logic.locked_rim_box is None
        ):
            return
        gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
        sample = net_motion_sampler.sample(
            gray, timestamp, logic.locked_rim_box, last_ball_boxes
        )
        if sample is None:
            return
        net_motion_samples.append(sample)
        cutoff = timestamp - SAMPLE_RETENTION_SECONDS
        net_motion_samples[:] = [
            item for item in net_motion_samples if item.timestamp >= cutoff
        ]

    def run_export(
        event_dict: dict,
        timestamp: float,
        index: int,
    ) -> tuple[Optional[str], Optional[str], list[dict]]:
        task_warnings: list[dict] = []
        clip_path: Optional[str] = None
        thumb_path: Optional[str] = None
        if emit_clips:
            output = out_dir / clip_filename(
                index, timestamp, clip_config.include_timestamp_in_filename
            )
            duration = event_dict["end"] - event_dict["start"]
            _log_info(
                logger,
                "clip export started",
                index=index,
                start=round(event_dict["start"], 3),
                end=round(event_dict["end"], 3),
            )
            try:
                clip_video(
                    video_path,
                    event_dict["start"],
                    duration,
                    output,
                    rotate180=clip_config.rotate180,
                    timeout=clip_config.export_timeout,
                )
                clip_path = str(output)
                _log_info(
                    logger,
                    "clip exported",
                    index=index,
                    path=clip_path,
                    duration=round(duration, 3),
                )
            except HMError as exc:
                task_warnings.append(
                    {
                        "code": WarningCode.CLIP_FAILED.value,
                        "message": f"clip export failed for #{index}: {exc}",
                        "index": index,
                    }
                )
            except Exception as exc:  # noqa: BLE001
                task_warnings.append(
                    {
                        "code": WarningCode.CLIP_FAILED.value,
                        "message": f"clip export failed for #{index}: {exc}",
                        "index": index,
                    }
                )
        if emit_thumbs:
            output = out_dir / "thumbs" / f"{index:03d}.jpg"
            _log_info(
                logger,
                "thumbnail export started",
                index=index,
                timestamp=round(timestamp, 3),
            )
            try:
                save_thumbnail(
                    video_path,
                    timestamp,
                    output,
                    rotate180=clip_config.rotate180,
                )
                thumb_path = str(output)
                _log_info(
                    logger,
                    "thumbnail exported",
                    index=index,
                    path=thumb_path,
                )
            except HMError as exc:
                task_warnings.append(
                    {
                        "code": WarningCode.THUMBNAIL_FAILED.value,
                        "message": f"thumbnail failed for #{index}: {exc}",
                        "index": index,
                    }
                )
            except Exception as exc:  # noqa: BLE001
                task_warnings.append(
                    {
                        "code": WarningCode.THUMBNAIL_FAILED.value,
                        "message": f"thumbnail failed for #{index}: {exc}",
                        "index": index,
                    }
                )
        return clip_path, thumb_path, task_warnings

    def emit_event(event: DetectedEvent) -> None:
        nonlocal event_count
        event_count += 1
        index = config.starting_event_index + event_count
        clip_start = max(0.0, event.timestamp - clip_config.lead_time)
        clip_end = min(meta.duration, event.timestamp + clip_config.trail_time)
        status = (
            "confirmed" if event.verdict is GoalVerdict.MADE else "ambiguous"
        )
        event_dict = {
            "index": index,
            "timestamp": event.timestamp,
            "start": clip_start,
            "end": clip_end,
            "confidence": event.confidence,
            "status": status,
            "clip": None,
            "thumb": None,
            "evidence": _evidence_to_dict(event.evidence),
        }
        events_out.append(event_dict)
        if emit_clips or emit_thumbs:
            future = executor.submit(run_export, event_dict, event.timestamp, index)
            futures.append((event_dict, future))
        _log_info(
            logger,
            f"event #{index} {status}",
            timestamp=round(event.timestamp, 3),
        )

    def pump_motion_verification(now: float) -> None:
        if not config.net_motion_verification or not pending_motion_events:
            return
        remaining: list[DetectedEvent] = []
        for pending in pending_motion_events:
            window_end = (
                NetMotionGate.PROMOTION_REAPPEAR_END
                if pending.verdict is GoalVerdict.AMBIGUOUS
                else NetMotionGate.POST_WINDOW_END
            )
            if now + 1e-6 < pending.timestamp + window_end:
                remaining.append(pending)
                continue
            finished = _finish_motion_verification(
                pending,
                pending.timestamp,
                config,
                samples=net_motion_samples,
                sightings=ball_sightings,
                rim_box=logic.locked_rim_box,
                logger=logger,
            )
            _log_info(
                logger,
                "net motion verified",
                timestamp=round(pending.timestamp, 3),
                kept=finished is not None,
                verdict=finished.verdict.value if finished is not None else "rejected",
                motion=(
                    getattr(finished.evidence, "net_motion_score", None)
                    if finished is not None
                    else None
                ),
            )
            if finished is not None:
                emit_event(finished)
        pending_motion_events[:] = remaining

    def handle_event(event: AnalysisEvent) -> None:
        nonlocal label_filter
        if isinstance(event, CalibratingEvent):
            _log_info(
                logger,
                "calibrating",
                current=event.current,
                target=event.target,
            )
            return
        if isinstance(event, CalibratedEvent):
            label_filter = (
                set(dynamic_labels) if is_dynamic_camera else set(config.object_labels)
            )
            _log_info(
                logger,
                "rim calibrated",
                x=round(event.box.x, 4),
                y=round(event.box.y, 4),
            )
            refresh_locked_rim_roi()
            return
        if isinstance(event, DetectedEvent):
            if config.net_motion_verification:
                pending_motion_events.append(event)
                _log_info(
                    logger,
                    "deferred event for net motion verification",
                    timestamp=round(event.timestamp, 3),
                )
            else:
                emit_event(event)

    try:
        for timestamp, frame in reader.frames():
            last_timestamp = timestamp
            if calibration_frame is None or (
                calibration_frame_time is not None
                and calibration_frame_time < calibration_target_time
                and timestamp <= calibration_target_time
            ):
                calibration_frame = frame.copy()
                calibration_frame_time = timestamp
            record_net_motion(frame, timestamp)
            required = (
                DENSE_INTERVAL
                if (
                    not logic.is_calibrated
                    or logic.should_use_dense_sampling
                )
                else sparse_interval
            )
            if (
                timestamp - last_infer_timestamp < required
                and timestamp >= last_infer_timestamp
            ):
                pump_motion_verification(timestamp)
                continue
            last_infer_timestamp = timestamp

            due_for_periodic_check = False
            if (
                not is_dynamic_camera
                and logic.is_calibrated
                and config.periodic_recalibration_interval is not None
                and config.periodic_recalibration_interval > 0
            ):
                wait_interval = (
                    2.0
                    if logic.needs_followup_rim_check
                    else config.periodic_recalibration_interval
                )
                due_for_periodic_check = (
                    timestamp - last_rim_check_time >= wait_interval
                )

            frame_label_filter = label_filter
            if due_for_periodic_check:
                frame_label_filter = set(dynamic_labels)

            frame_roi = None if due_for_periodic_check else active_roi
            inference_frame = frame
            roi_rect: Optional[tuple[int, int, int, int]] = None
            if frame_roi is not None:
                inference_frame, roi_rect = crop_roi(frame, frame_roi)
            try:
                objects = inference.detect(
                    inference_frame, label_filter=frame_label_filter
                )
                if roi_rect is not None:
                    objects = map_objects_from_roi(
                        objects, roi_rect, frame.shape[1], frame.shape[0]
                    )
            except Exception as exc:  # noqa: BLE001
                consecutive_inference_failures += 1
                warnings.append(
                    {
                        "code": WarningCode.FRAME_INFERENCE_FAILED.value,
                        "message": f"inference failed at {timestamp:.2f}s: {exc}",
                        "timestamp": timestamp,
                    }
                )
                _log_warn(
                    logger,
                    "frame inference failed",
                    timestamp=round(timestamp, 3),
                    error=str(exc),
                )
                if consecutive_inference_failures >= MAX_CONSECUTIVE_INFERENCE_FAILURES:
                    raise HMError(
                        ErrorCode.MODEL_INFERENCE_FAILED,
                        f"inference failed {consecutive_inference_failures} times in a row "
                        f"(last error: {exc})",
                        cause=exc,
                    ) from exc
                pump_motion_verification(timestamp)
                continue
            consecutive_inference_failures = 0
            inferred_frames += 1

            last_ball_boxes = [
                obj.bbox
                for obj in objects
                if obj.label.lower() in config.object_labels
            ]
            if config.net_motion_verification:
                cutoff = timestamp - SAMPLE_RETENTION_SECONDS
                ball_sightings[:] = [
                    sighting
                    for sighting in ball_sightings
                    if sighting.timestamp >= cutoff
                ]
                ball_sightings.extend(
                    BallSighting(timestamp, (box.center_x, box.center_y))
                    for box in last_ball_boxes
                )

            if due_for_periodic_check:
                label_filter = set(config.object_labels)
                last_rim_check_time = timestamp
                previous_rim = logic.locked_rim_box
                logic.check_periodic_rim_recalibration(objects, timestamp)
                updated_rim = logic.locked_rim_box
                if updated_rim is not None and updated_rim != previous_rim:
                    handle_event(CalibratedEvent(box=updated_rim))

            event = logic.process_frame(objects, timestamp)
            if event is not None:
                handle_event(event)
            pump_motion_verification(timestamp)

            if progress_cb is not None:
                relative = (timestamp - start_time) / total_duration
                progress_cb(min(max(relative * 0.96, 0.0), 0.96))
            if progress_throttle.should_log(timestamp, now=time.monotonic()):
                relative = (timestamp - start_time) / total_duration
                if not logic.is_calibrated:
                    stage = "calibrating"
                elif pending_motion_events:
                    stage = "verifying"
                else:
                    stage = "detecting"
                _log_info(
                    logger,
                    "progress",
                    stage=stage,
                    percent=round(min(max(relative, 0.0), 1.0) * 100, 1),
                    timestamp=round(timestamp, 3),
                    events=event_count,
                    frames=inferred_frames,
                    pending=len(pending_motion_events),
                    elapsed=round(time.perf_counter() - start_clock, 1),
                )

        flushed = logic.flush_pending_goal(end_time)
        if flushed is not None:
            handle_event(flushed)
        if config.net_motion_verification:
            pending = list(pending_motion_events)
            pending_motion_events.clear()
            for item in pending:
                finished = _finish_motion_verification(
                    item,
                    item.timestamp,
                    config,
                    samples=net_motion_samples,
                    sightings=ball_sightings,
                    rim_box=logic.locked_rim_box,
                    logger=logger,
                )
                if finished is not None:
                    emit_event(finished)
        _log_info(
            logger,
            "video scan finished",
            timestamp=round(last_timestamp, 3),
            frames=inferred_frames,
            events=event_count,
        )
    finally:
        if progress_cb is not None:
            progress_cb(0.98)
        if futures:
            _log_info(logger, "waiting for exports", count=len(futures))
        executor.shutdown(wait=True)

    for event_dict, future in futures:
        try:
            clip_path, thumb_path, task_warnings = future.result()
        except Exception as exc:  # noqa: BLE001
            task_warnings = [
                {
                    "code": WarningCode.CLIP_FAILED.value,
                    "message": f"background export failed: {exc}",
                }
            ]
            clip_path, thumb_path = None, None
        event_dict["clip"] = clip_path
        event_dict["thumb"] = thumb_path
        for warning in task_warnings:
            warnings.append(warning)
            _log_warn(logger, warning.get("message", "export warning"))

    if futures:
        _log_info(
            logger,
            "exports finished",
            count=len(futures),
            warnings=len(warnings),
        )

    if not logic.is_calibrated:
        _record_calibration_failure(
            out_dir,
            calibration_frame,
            logger,
            warnings,
        )

    if progress_cb is not None:
        progress_cb(1.0)

    elapsed = time.perf_counter() - start_clock
    confirmed = sum(
        1 for item in events_out if item["status"] == "confirmed"
    )
    ambiguous = sum(
        1 for item in events_out if item["status"] == "ambiguous"
    )
    effective_provider = provider or getattr(inference, "provider", "unknown")
    video_info = {
        "path": str(video_path),
        "duration": meta.duration,
        "fps": meta.fps,
        "width": meta.width,
        "height": meta.height,
        "rotate180": config.rotate180,
    }
    final_rim_box = logic.locked_rim_box or config.initial_calibrated_box
    rim_box_info = None
    if final_rim_box is not None:
        rim_box_info = {
            "x": final_rim_box.x,
            "y": final_rim_box.y,
            "width": final_rim_box.width,
            "height": final_rim_box.height,
        }
    rim_box_source = (
        "manual"
        if config.initial_calibrated_box is not None
        else ("dynamic" if is_dynamic_camera else ("auto" if final_rim_box is not None else None))
    )
    config_info = {
        "cameraMode": config.camera_mode,
        "sensitivity": config.sensitivity,
        "frameSkip": config.frame_skip,
        "startTime": config.start_time,
        "endTime": config.end_time,
        "rimBox": rim_box_info,
        "rimBoxSource": rim_box_source,
    }
    model_info = {"name": model_name, "sha256": model_sha256}
    summary = {
        "goals": len(events_out),
        "confirmed": confirmed,
        "ambiguous": ambiguous,
        "elapsedSec": round(elapsed, 3),
        "provider": effective_provider,
        "log": str(logger.log_path) if logger is not None else "",
    }
    _log_info(
        logger,
        "analysis finished",
        goals=len(events_out),
        confirmed=confirmed,
        ambiguous=ambiguous,
        elapsed_sec=round(elapsed, 3),
        provider=effective_provider,
        log=summary["log"],
    )
    return build_result(
        video=video_info,
        config=config_info,
        model=model_info,
        summary=summary,
        events=events_out,
        warnings=warnings,
    )
