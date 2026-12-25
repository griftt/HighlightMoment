from __future__ import annotations

import argparse
import dataclasses
import json
import math
import os
import platform
import subprocess
import sys
import traceback
from pathlib import Path
from typing import Optional

from . import __version__
from . import doctor
from . import jobs
from .analyzer import analyze_video
from .config import AnalysisConfig, ClipConfig
from .decision import analyze_video_with_decision
from .decision.config import DecisionConfig
from .decision.service import resolve_api_key
from .domain import BoundingBox
from .errors import ErrorCode, HMError, exit_code_for
from .estimate import estimate_analysis_time
from .logging_utils import create_console_logger, create_run_logger
from .models.registry import ensure_model, load_manifest
from .models.yolo_onnx import YoloOnnxInference
from .output.progress_html import ProgressDashboard
from .video.clipper import export_clips
from .video.reader import probe_video
from .video.reference_frame import export_reference_frame

HM_PY = Path(__file__).resolve().parents[2] / "hm.py"


class _Parser(argparse.ArgumentParser):
    def error(self, message: str) -> None:  # type: ignore[override]
        raise HMError(ErrorCode.INVALID_ARGUMENT, message)


def _add_json(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--json", action="store_true", help="以 JSON 输出")


def _cli_root() -> Path:
    return Path(__file__).resolve().parents[2]


def build_parser() -> argparse.ArgumentParser:
    parser = _Parser(prog="hm.py", description="HighlightMoment cross-platform CLI")
    sub = parser.add_subparsers(dest="command", required=True)

    p_version = sub.add_parser("version", help="显示版本信息")
    _add_json(p_version)

    p_analyze = sub.add_parser("analyze", help="分析视频并剪辑进球")
    p_analyze.add_argument("video")
    p_analyze.add_argument("--out", help="输出目录")
    p_analyze.add_argument(
        "--camera-mode",
        choices=["fixed", "dynamic"],
        default="fixed",
        help="机位模式：fixed（固定机位，默认）或 dynamic（动态机位，每帧追踪篮筐，远景用宽 ROI）",
    )
    p_analyze.add_argument(
        "--sensitivity",
        choices=["strict", "balanced", "highRecall"],
        default="highRecall",
    )
    p_analyze.add_argument("--start", type=float, default=None)
    p_analyze.add_argument("--end", type=float, default=None)
    p_analyze.add_argument("--rotate180", action="store_true")
    p_analyze.add_argument(
        "--rim-box",
        default=None,
        help="可选：手动指定篮筐位置（归一化坐标 x,y,w,h，0-1）；不传时自动定位篮筐",
    )
    p_analyze.add_argument("--frame-skip", type=int, default=3)
    p_analyze.add_argument(
        "--ball-tracker",
        choices=["ocSort", "legacy"],
        default="ocSort",
        help="篮球跟踪器，默认 ocSort（OC-SORT）",
    )
    p_analyze.add_argument(
        "--locked-rim-roi",
        action=argparse.BooleanOptionalAction,
        default=False,
        help="始终启用锁定篮筐 ROI 放大（远景小篮筐默认会自动启用）",
    )
    p_analyze.add_argument(
        "--net-motion-verification",
        action=argparse.BooleanOptionalAction,
        default=False,
        help="开启篮网运动复核（默认关闭，与 App/SDK 一致）",
    )
    p_analyze.add_argument(
        "--net-motion-threshold",
        type=float,
        default=0.012,
        help="篮网运动通过阈值（默认 0.012）",
    )
    p_analyze.add_argument(
        "--net-motion-confirm-threshold",
        type=float,
        default=0.02,
        help="篮网运动确认阈值（默认 0.02）",
    )
    p_analyze.add_argument("--lead", type=float, default=4.0)
    p_analyze.add_argument("--trail", type=float, default=2.0)
    p_analyze.add_argument("--no-clip", action="store_true")
    p_analyze.add_argument(
        "--thumbs",
        action=argparse.BooleanOptionalAction,
        default=True,
    )
    p_analyze.add_argument(
        "--provider",
        choices=["auto", "cpu", "cuda", "coreml", "mps", "dml"],
        default="auto",
    )
    p_analyze.add_argument("--model", default=None)
    p_analyze.add_argument(
        "--decision-model",
        default=None,
        help="可选：启用 AI 检测（如 gemini-decision-2）；篮筐自动定位，也可用 --rim-box 覆盖",
    )
    p_analyze.add_argument(
        "--decision-resolution",
        choices=["high", "low"],
        default="high",
        help="Decision 模型视频分辨率，默认 high",
    )
    p_analyze.add_argument("--decision-sample-fps", type=float, default=8.0)
    p_analyze.add_argument("--decision-trigger-margin-x", type=float, default=2.5)
    p_analyze.add_argument("--decision-trigger-margin-y", type=float, default=3.0)
    p_analyze.add_argument("--decision-crop-margin-x", type=float, default=4.0)
    p_analyze.add_argument("--decision-crop-margin-y", type=float, default=5.0)
    p_analyze.add_argument("--decision-cluster-gap", type=float, default=2.5)
    p_analyze.add_argument("--decision-pre", type=float, default=3.0)
    p_analyze.add_argument("--decision-post", type=float, default=3.0)
    p_analyze.add_argument(
        "--decision-clip-height",
        type=int,
        default=1080,
        help="Decision 候选片段输出高度（默认 1080）",
    )
    p_analyze.add_argument(
        "--decision-confirm-threshold",
        type=float,
        default=0.85,
        help="进球确认阈值（默认 0.85，需同时满足 outcome 为进球类）；未达该值或非进球类但 >= review 阈值时归为 review",
    )
    p_analyze.add_argument("--decision-review-threshold", type=float, default=0.45)
    p_analyze.add_argument("--decision-concurrency", type=int, default=4)
    p_analyze.add_argument("--decision-clip-workers", type=int, default=4)
    p_analyze.add_argument("--decision-max-candidates", type=int, default=1000)
    p_analyze.add_argument("--decision-cache-dir", default=None)
    p_analyze.add_argument("--decision-api-key-file", default=None)
    p_analyze.add_argument("--decision-timeout", type=float, default=180.0)
    p_analyze.add_argument("--decision-max-attempts", type=int, default=3)
    p_analyze.add_argument("--no-download", action="store_true")
    p_analyze.add_argument(
        "--log-level",
        choices=["debug", "info", "warn", "error"],
        default="info",
    )
    p_analyze.add_argument("--log-file", default=None)
    p_analyze.add_argument(
        "--log-format",
        choices=["text", "jsonl"],
        default="text",
    )
    p_analyze.add_argument("--debug", action="store_true")
    p_analyze.add_argument("--job", action="store_true")
    p_analyze.add_argument("--job-id", default=None, help=argparse.SUPPRESS)
    _add_json(p_analyze)

    p_estimate = sub.add_parser("estimate", help="预估视频检测时间")
    p_estimate.add_argument("video")
    p_estimate.add_argument("--start", type=float, default=None)
    p_estimate.add_argument("--end", type=float, default=None)
    p_estimate.add_argument("--frame-skip", type=int, default=3)
    p_estimate.add_argument(
        "--decision-model",
        default=None,
        help="按 AI 检测模式估算（传入模型名，如 gemini-decision-2）",
    )
    p_estimate.add_argument("--decision-sample-fps", type=float, default=8.0)
    p_estimate.add_argument("--decision-concurrency", type=int, default=4)
    p_estimate.add_argument("--decision-clip-workers", type=int, default=4)
    _add_json(p_estimate)

    p_frame = sub.add_parser("frame", help="提取参考帧并绘制归一化坐标网格")
    p_frame.add_argument("video")
    p_frame.add_argument("--out", help="输出目录")
    p_frame.add_argument("--time", type=float, default=None, help="抽帧时间（秒）")
    p_frame.add_argument("--rotate180", action="store_true")
    p_frame.add_argument(
        "--rim-box",
        default=None,
        help="可选：在确认图上框出篮筐（归一化坐标 x,y,w,h）",
    )
    _add_json(p_frame)

    p_clip = sub.add_parser("clip", help="根据结果 JSON 剪辑进球")
    p_clip.add_argument("video")
    p_clip.add_argument("--events", required=True)
    p_clip.add_argument("--out", required=True)
    p_clip.add_argument("--lead", type=float, default=4.0)
    p_clip.add_argument("--trail", type=float, default=2.0)
    p_clip.add_argument("--rotate180", action="store_true")
    p_clip.add_argument("--log-file", default=None)
    _add_json(p_clip)

    p_models = sub.add_parser("models", help="管理模型")
    models_sub = p_models.add_subparsers(dest="models_command", required=True)
    p_models_list = models_sub.add_parser("list", help="列出可用模型")
    _add_json(p_models_list)
    p_models_download = models_sub.add_parser("download", help="下载模型")
    _add_json(p_models_download)

    p_doctor = sub.add_parser("doctor", help="环境自检")
    _add_json(p_doctor)

    p_status = sub.add_parser("status", help="查询后台任务状态")
    p_status.add_argument("job_id")
    _add_json(p_status)

    p_wait = sub.add_parser("wait", help="等待后台任务完成")
    p_wait.add_argument("job_id")
    p_wait.add_argument("--timeout", type=float, default=None)
    _add_json(p_wait)

    p_cancel = sub.add_parser("cancel", help="取消后台任务")
    p_cancel.add_argument("job_id")
    _add_json(p_cancel)

    return parser


def _emit(payload: dict, json_mode: bool) -> None:
    if json_mode:
        print(json.dumps(payload, ensure_ascii=False))
    else:
        print(json.dumps(payload, ensure_ascii=False, indent=2))


def _ensure_out_dir(out_dir: Path) -> None:
    try:
        out_dir.mkdir(parents=True, exist_ok=True)
    except OSError as exc:
        raise HMError(
            ErrorCode.OUTPUT_DIR_NOT_WRITABLE,
            f"cannot create output directory {out_dir}: {exc}",
            cause=exc,
        ) from exc


def parse_rim_box(value: str) -> BoundingBox:
    parts = [part.strip() for part in str(value).split(",")]
    hint = "使用归一化坐标 x,y,w,h（0-1），例如 --rim-box 0.42,0.18,0.16,0.10"
    if len(parts) != 4:
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            f"invalid --rim-box value: {value!r}; expected x,y,w,h",
            hint=hint,
        )
    try:
        x, y, width, height = (float(part) for part in parts)
    except ValueError as exc:
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            f"invalid --rim-box value: {value!r}; coordinates must be numbers",
            hint=hint,
            cause=exc,
        ) from exc
    if not all(math.isfinite(item) for item in (x, y, width, height)):
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            f"invalid --rim-box value: {value!r}; coordinates must be finite",
            hint=hint,
        )
    if (
        x < 0
        or y < 0
        or x >= 1
        or y >= 1
        or width <= 0.005
        or height <= 0.005
        or x + width > 1 + 1e-9
        or y + height > 1 + 1e-9
    ):
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            f"invalid --rim-box value: {value!r}; expected normalized 0-1 box "
            "with x+w<=1, y+h<=1 and width/height>0.005",
            hint=hint,
        )
    return BoundingBox(x=x, y=y, width=width, height=height)


def _start_background_analyze(args: argparse.Namespace) -> int:
    raw_argv = list(getattr(args, "_raw_argv", []))
    job_id = jobs.new_job_id()
    log_path = jobs.worker_log_path(job_id)
    log_path.parent.mkdir(parents=True, exist_ok=True)
    jobs.create_job(
        job_id,
        log_path=str(log_path),
        stage="starting",
        activity="launching background analyze",
    )
    if raw_argv and raw_argv[0] == "analyze":
        forwarded = [token for token in raw_argv[1:] if token != "--job"]
    else:
        forwarded = [str(args.video)]
    command = [
        sys.executable,
        str(HM_PY),
        "analyze",
        *forwarded,
        "--job-id",
        job_id,
    ]
    kwargs: dict = {"stdout": subprocess.DEVNULL}
    if sys.platform.startswith("win"):
        kwargs["creationflags"] = subprocess.CREATE_NEW_PROCESS_GROUP
    else:
        kwargs["start_new_session"] = True
    try:
        with log_path.open("ab") as log_fp:
            kwargs["stderr"] = log_fp
            proc = subprocess.Popen(command, **kwargs)
    except OSError as exc:
        error = HMError(
            ErrorCode.INTERNAL_ERROR,
            f"failed to start background job: {exc}",
            cause=exc,
        )
        jobs.update_job(
            job_id,
            status="failed",
            error=error.to_dict(),
            stage="failed",
            activity="failed to launch background analyze",
        )
        raise error from exc
    jobs.update_job(job_id, pid=proc.pid)
    _emit({"jobId": job_id, "status": "running"}, args.json)
    return 0


def _run_analyze(args: argparse.Namespace) -> int:
    rim_box = parse_rim_box(args.rim_box) if args.rim_box is not None else None
    decision_config: Optional[DecisionConfig] = None
    if getattr(args, "decision_model", None):
        if args.decision_review_threshold > args.decision_confirm_threshold:
            raise HMError(
                ErrorCode.INVALID_ARGUMENT,
                "decision review threshold must not exceed confirm threshold",
            )
        if args.decision_max_candidates < 1:
            raise HMError(
                ErrorCode.INVALID_ARGUMENT,
                "decision max candidates must be >= 1",
            )
        if args.decision_sample_fps <= 0:
            raise HMError(
                ErrorCode.INVALID_ARGUMENT,
                "decision sample fps must be > 0",
            )
        if args.decision_clip_height <= 0:
            raise HMError(
                ErrorCode.INVALID_ARGUMENT,
                "decision clip height must be > 0",
            )
        resolve_api_key(None, args.decision_api_key_file)
        decision_config = DecisionConfig(
            model=args.decision_model,
            resolution=args.decision_resolution,
            sample_fps=args.decision_sample_fps,
            trigger_margin_x=args.decision_trigger_margin_x,
            trigger_margin_y=args.decision_trigger_margin_y,
            crop_margin_x=args.decision_crop_margin_x,
            crop_margin_y=args.decision_crop_margin_y,
            cluster_gap=args.decision_cluster_gap,
            pre_seconds=args.decision_pre,
            post_seconds=args.decision_post,
            clip_height=args.decision_clip_height,
            confirm_threshold=args.decision_confirm_threshold,
            review_threshold=args.decision_review_threshold,
            concurrency=args.decision_concurrency,
            clip_workers=args.decision_clip_workers,
            max_candidates=args.decision_max_candidates,
            api_timeout=args.decision_timeout,
            max_attempts=args.decision_max_attempts,
            cache_dir=args.decision_cache_dir,
            api_key_file=args.decision_api_key_file,
        )
    if getattr(args, "job", False) and not getattr(args, "job_id", None):
        return _start_background_analyze(args)
    job_id = getattr(args, "job_id", None)
    if job_id:
        jobs.update_job(job_id, status="running", pid=os.getpid())

    video_path = Path(args.video).resolve()
    if not video_path.exists():
        raise HMError(ErrorCode.VIDEO_NOT_FOUND, f"video not found: {video_path}")
    if args.out:
        out_dir = Path(args.out).resolve()
    else:
        out_dir = (video_path.parent / f"{video_path.stem}_highlightmoment").resolve()
    _ensure_out_dir(out_dir)

    log_level = "debug" if args.debug else args.log_level
    log_file = Path(args.log_file).resolve() if args.log_file else None
    logger = None
    dashboard = ProgressDashboard(
        out_dir / "progress.html",
        video=video_path,
        out_dir=out_dir,
        mode="decision" if decision_config is not None else "local",
        model=args.decision_model if decision_config is not None else None,
        log_path=log_file,
    )
    dashboard.start()

    def _record_callback(level: str, module: str, message: str, fields: dict) -> None:
        if job_id:
            stage = fields.get("stage")
            if not isinstance(stage, str) or not stage:
                stage = module
            if message == "progress":
                activity = (
                    f"analyzing {fields.get('percent', '?')}% "
                    f"at {fields.get('timestamp', '?')}s"
                )
            else:
                activity = message
            activity = " ".join(str(activity).split())[:200]
            try:
                jobs.update_job(job_id, stage=stage, activity=activity)
            except Exception:  # noqa: BLE001
                pass
        dashboard.handle_record(level, module, message, fields)

    log_callback = _record_callback
    try:
        try:
            logger = create_run_logger(
                out_dir,
                level=log_level,
                log_file=log_file,
                jsonl=args.log_format == "jsonl",
                record_callback=log_callback,
            )
        except OSError as exc:
            raise HMError(
                ErrorCode.OUTPUT_DIR_NOT_WRITABLE,
                f"cannot create log file: {exc}",
                cause=exc,
            ) from exc
        dashboard.log_path = logger.log_path
        logger.info(
            "cli",
            "analyze started",
            video=str(video_path),
            out=str(out_dir),
            camera_mode=args.camera_mode,
            sensitivity=args.sensitivity,
            frame_skip=args.frame_skip,
            start=args.start,
            end=args.end,
            rotate180=args.rotate180,
            rim_box=args.rim_box or "auto",
            net_motion_verification=args.net_motion_verification,
            ball_tracker=args.ball_tracker,
            decision_model=args.decision_model or "off",
            log=str(logger.log_path),
        )

        config = AnalysisConfig(
            frame_skip=args.frame_skip,
            start_time=args.start,
            end_time=args.end,
            camera_mode=args.camera_mode,
            sensitivity=args.sensitivity,
            rotate180=args.rotate180,
            debug_mode=args.debug,
            enable_locked_rim_roi=args.locked_rim_roi,
            ball_tracker=args.ball_tracker,
            net_motion_verification=args.net_motion_verification,
            net_motion_threshold=args.net_motion_threshold,
            net_motion_confirm_threshold=args.net_motion_confirm_threshold,
            initial_calibrated_box=rim_box,
            periodic_recalibration_interval=(
                None
                if (rim_box is not None or args.camera_mode == "dynamic")
                else 60.0
            ),
        )
        clip_config = ClipConfig(
            lead_time=args.lead,
            trail_time=args.trail,
            rotate180=args.rotate180,
            max_concurrent_exports=2,
            include_timestamp_in_filename=True,
        )
        warnings: list[dict] = []
        model_path, entry = ensure_model(
            _cli_root(),
            allow_download=not args.no_download,
            model_override=args.model,
            logger=logger,
            warnings=warnings,
        )
        inference = YoloOnnxInference(
            model_path,
            config.inference_config,
            provider=args.provider,
            logger=logger,
            warnings=warnings,
        )
        progress_cb = None
        if job_id:
            last_progress = {"value": -1.0}

            def progress_cb(fraction: float) -> None:
                if fraction - last_progress["value"] >= 0.02 or fraction >= 1.0:
                    last_progress["value"] = fraction
                    percent = int(round(max(0.0, min(1.0, fraction)) * 100))
                    if decision_config is not None:
                        stage = "decision"
                        activity = f"decision pipeline {percent}%"
                    else:
                        stage = "finalizing" if fraction >= 0.97 else "analyzing"
                        activity = f"{stage} video {percent}%"
                    try:
                        jobs.update_job(
                            job_id,
                            progress=float(fraction),
                            stage=stage,
                            activity=activity,
                        )
                    except Exception:  # noqa: BLE001
                        pass

        if decision_config is not None:
            result = analyze_video_with_decision(
                video_path=video_path,
                config=config,
                inference=inference,
                out_dir=out_dir,
                logger=logger,
                model_name=entry.name,
                model_sha256=entry.sha256,
                provider=inference.provider,
                emit_clips=not args.no_clip,
                emit_thumbs=args.thumbs,
                clip_config=clip_config,
                progress_cb=progress_cb,
                warnings=warnings,
                decision_config=decision_config,
            )
        else:
            result = analyze_video(
                video_path=video_path,
                config=config,
                inference=inference,
                out_dir=out_dir,
                logger=logger,
                model_name=entry.name,
                model_sha256=entry.sha256,
                provider=inference.provider,
                emit_clips=not args.no_clip,
                emit_thumbs=args.thumbs,
                clip_config=clip_config,
                progress_cb=progress_cb,
                warnings=warnings,
            )
        summary = result.get("summary")
        if isinstance(summary, dict):
            summary["progressHtml"] = str(dashboard.path)
        result_path = out_dir / "result.json"
        tmp_result = out_dir / f"result.{os.getpid()}.tmp"
        try:
            tmp_result.write_text(
                json.dumps(result, ensure_ascii=False, indent=2),
                encoding="utf-8",
            )
            tmp_result.replace(result_path)
        except OSError as exc:
            tmp_result.unlink(missing_ok=True)
            raise HMError(
                ErrorCode.OUTPUT_WRITE_FAILED,
                f"cannot write result JSON: {exc}",
                cause=exc,
            ) from exc
        logger.info(
            "cli",
            "result saved",
            path=str(result_path),
            goals=result.get("summary", {}).get("goals"),
            events=len(result.get("events", [])),
        )
        dashboard.finish(result)
        if job_id:
            jobs.update_job(
                job_id,
                status="completed",
                stage="completed",
                activity="analysis completed",
                result_path=str(result_path),
                progress=1.0,
            )
        _emit(result, args.json)
        return 0
    except KeyboardInterrupt:
        dashboard.finish_cancelled()
        raise
    except HMError as err:
        dashboard.finish_error(f"{err.code.value}: {err.message}")
        if logger is not None:
            logger.error("cli", f"{err.code.value}: {err.message}", exc=err)
        raise
    except Exception as exc:
        dashboard.finish_error(f"{type(exc).__name__}: {exc}")
        if logger is not None:
            logger.error("cli", "unexpected error", exc=exc)
        raise
    finally:
        if logger is not None:
            logger.close()


def _run_estimate(args: argparse.Namespace) -> int:
    video_path = Path(args.video).resolve()
    if not video_path.exists():
        raise HMError(ErrorCode.VIDEO_NOT_FOUND, f"video not found: {video_path}")
    meta = probe_video(video_path)
    duration = float(meta.duration)
    start_time = 0.0 if args.start is None else float(args.start)
    end_time = duration if args.end is None else float(args.end)
    if (
        start_time < 0
        or end_time <= start_time
        or end_time > duration + 1e-3
    ):
        raise HMError(
            ErrorCode.INVALID_TIME_RANGE,
            f"invalid time range: start={start_time}, end={end_time}, "
            f"duration={duration}",
        )
    analyzed_duration = max(0.001, end_time - start_time)
    mode = "decision" if args.decision_model else "local"
    width = int(getattr(meta, "width", 0) or 0) or None
    height = int(getattr(meta, "height", 0) or 0) or None
    estimate = estimate_analysis_time(
        analyzed_duration,
        mode=mode,
        frame_skip=args.frame_skip,
        sample_fps=args.decision_sample_fps,
        concurrency=args.decision_concurrency,
        clip_workers=args.decision_clip_workers,
        width=width,
        height=height,
    )
    payload = {
        "video": str(video_path),
        "duration": round(duration, 3),
        "analyzedDuration": round(analyzed_duration, 3),
        "width": width,
        "height": height,
        "mode": mode,
        "model": args.decision_model,
        **estimate,
    }
    _emit(payload, args.json)
    return 0


def _run_frame(args: argparse.Namespace) -> int:
    rim_box = parse_rim_box(args.rim_box) if args.rim_box is not None else None
    video_path = Path(args.video).resolve()
    if not video_path.exists():
        raise HMError(ErrorCode.VIDEO_NOT_FOUND, f"video not found: {video_path}")
    if args.out:
        out_dir = Path(args.out).resolve()
    else:
        out_dir = (video_path.parent / f"{video_path.stem}_frame").resolve()
    _ensure_out_dir(out_dir)
    logger = create_console_logger()
    try:
        logger.info(
            "frame",
            "frame extraction started",
            video=str(video_path),
            time=args.time,
            rotate180=args.rotate180,
            out=str(out_dir),
        )
        result = export_reference_frame(
            video_path,
            out_dir,
            time=args.time,
            rotate180=args.rotate180,
            logger=logger,
            rim_box=rim_box,
        )
        logger.info(
            "frame",
            "frame saved",
            frame=result["frame"],
            grid=result["grid"],
            marked=result.get("marked", ""),
            width=result["width"],
            height=result["height"],
        )
        _emit(result, args.json)
        return 0
    except HMError as err:
        logger.error("frame", f"{err.code.value}: {err.message}", exc=err)
        raise
    finally:
        logger.close()


def _run_clip(args: argparse.Namespace) -> int:
    video_path = Path(args.video).resolve()
    events_path = Path(args.events).resolve()
    try:
        data = json.loads(events_path.read_text(encoding="utf-8"))
    except OSError as exc:
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            f"cannot read events JSON: {events_path}: {exc}",
            cause=exc,
        ) from exc
    except json.JSONDecodeError as exc:
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            f"invalid events JSON: {events_path}: {exc}",
            cause=exc,
        ) from exc
    if not isinstance(data, dict) or not isinstance(data.get("events"), list):
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            f"events JSON must be an object with an 'events' array: {events_path}",
        )
    events = data["events"]
    timestamps: list[float] = []
    for item in events:
        if not isinstance(item, dict) or item.get("timestamp") is None:
            raise HMError(
                ErrorCode.INVALID_ARGUMENT,
                f"each event must be an object with a numeric timestamp: {item!r}",
            )
        try:
            timestamps.append(float(item["timestamp"]))
        except (TypeError, ValueError) as exc:
            raise HMError(
                ErrorCode.INVALID_ARGUMENT,
                f"invalid event timestamp: {item.get('timestamp')!r}",
                cause=exc,
            ) from exc
    starting_index = (
        int(events[0].get("index", 1))
        if events and isinstance(events[0], dict)
        else 1
    )
    out_dir = Path(args.out).resolve()
    _ensure_out_dir(out_dir)
    logger = None
    try:
        if args.log_file:
            logger = create_run_logger(
                out_dir,
                log_file=Path(args.log_file).resolve(),
            )
        else:
            logger = create_console_logger()
        logger.info(
            "clip",
            "clip started",
            video=str(video_path),
            events=len(timestamps),
            out=str(out_dir),
        )
        meta = probe_video(video_path)
        logger.info(
            "clip",
            "video ready",
            duration=round(meta.duration, 3),
            fps=round(meta.fps, 3),
            width=meta.width,
            height=meta.height,
        )
        clips = export_clips(
            video_path,
            timestamps=timestamps,
            out_dir=out_dir,
            lead=args.lead,
            trail=args.trail,
            video_duration=meta.duration,
            starting_index=starting_index,
            rotate180=args.rotate180,
            max_workers=2,
            logger=logger,
        )
        ok_count = sum(1 for clip in clips if clip.get("ok"))
        logger.info(
            "clip",
            "clip finished",
            ok=ok_count,
            failed=len(clips) - ok_count,
        )
    finally:
        if logger is not None:
            logger.close()
    failed = [clip for clip in clips if not clip.get("ok")]
    if clips and len(failed) == len(clips):
        first_error = failed[0].get("error") or {}
        code_value = first_error.get("code")
        try:
            code = ErrorCode[code_value]
        except Exception:  # noqa: BLE001
            code = ErrorCode.FFMPEG_FAILED
        raise HMError(
            code,
            first_error.get("message", "all clip exports failed"),
            hint=first_error.get("hint"),
        )
    _emit({"clips": clips}, args.json)
    return 0


def _run_models(args: argparse.Namespace) -> int:
    cli_root = _cli_root()
    logger = create_console_logger()
    try:
        if args.models_command == "list":
            logger.info("models", "loading model manifest")
            entries = load_manifest(cli_root)
            logger.info("models", "manifest loaded", count=len(entries))
            _emit(
                {"models": [dataclasses.asdict(entry) for entry in entries]},
                args.json,
            )
            return 0
        if args.models_command == "download":
            logger.info("models", "model download command started")
            entries = load_manifest(cli_root)
            downloaded = []
            for entry in entries:
                path, resolved = ensure_model(
                    cli_root,
                    name=entry.name,
                    allow_download=True,
                    logger=logger,
                )
                downloaded.append(
                    {
                        "name": resolved.name,
                        "path": str(path),
                        "sha256": resolved.sha256,
                    }
                )
            logger.info("models", "all models ready", count=len(downloaded))
            _emit({"models": downloaded}, args.json)
            return 0
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            f"unknown models command: {args.models_command}",
        )
    finally:
        logger.close()


def _run_doctor(args: argparse.Namespace) -> int:
    code, report = doctor.run_doctor(_cli_root(), json_mode=args.json)
    if args.json:
        print(json.dumps(report, ensure_ascii=False))
    else:
        lines = [
            f"platform: {report.get('platform')}",
            f"gpu: {report.get('gpu')}",
            f"chosenProvider: {report.get('chosenProvider')}",
            f"inferenceMs: {report.get('inferenceMs')}",
            "checks:",
        ]
        for check in report.get("checks", []):
            status = "OK" if check.get("ok") else "FAIL"
            lines.append(
                f"  [{status}] {check.get('name')}: {check.get('detail')}"
            )
        for warning in report.get("warnings", []):
            lines.append(f"  [WARN] {warning.get('message')}")
        print("\n".join(lines))
    return code


def _run_status(args: argparse.Namespace) -> int:
    record = jobs.read_job(args.job_id)
    _emit(record.to_dict(), args.json)
    return 0


def _run_wait(args: argparse.Namespace) -> int:
    def notify(record) -> None:
        percent = int(round(max(0.0, min(1.0, record.progress)) * 100))
        parts = [
            f"[wait] job={args.job_id}",
            f"status={record.status}",
            f"progress={percent}%",
        ]
        if record.stage:
            parts.append(f"stage={record.stage}")
        if record.activity:
            activity = " ".join(str(record.activity).split())[:200]
            parts.append(f"activity={activity}")
        if record.log_path:
            parts.append(f"log={record.log_path}")
        print(" ".join(parts), file=sys.stderr, flush=True)

    record = jobs.wait_job(
        args.job_id,
        timeout=args.timeout,
        on_update=notify,
    )
    if record.status == "completed":
        if record.result_path:
            try:
                result = json.loads(
                    Path(record.result_path).read_text(encoding="utf-8")
                )
            except (OSError, json.JSONDecodeError) as exc:
                raise HMError(
                    ErrorCode.INTERNAL_ERROR,
                    f"cannot read job result: {record.result_path}: {exc}",
                    cause=exc,
                ) from exc
            _emit(result, args.json)
            return 0
        _emit(record.to_dict(), args.json)
        return 0
    if record.status == "failed":
        _emit({"ok": False, "error": record.error}, args.json)
        code_value = (record.error or {}).get("code")
        try:
            code = ErrorCode[code_value]
        except Exception:  # noqa: BLE001
            code = ErrorCode.INTERNAL_ERROR
        return exit_code_for(code)
    if record.status == "cancelled":
        _emit(record.to_dict(), args.json)
        return 130
    raise HMError(
        ErrorCode.INTERNAL_ERROR,
        f"job {args.job_id} still {record.status}",
        hint="使用 hm.py status <jobId> 继续查询",
    )


def _run_cancel(args: argparse.Namespace) -> int:
    record = jobs.cancel_job(args.job_id)
    _emit(record.to_dict(), args.json)
    return 0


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
    if args.command == "analyze":
        return _run_analyze(args)
    if args.command == "estimate":
        return _run_estimate(args)
    if args.command == "frame":
        return _run_frame(args)
    if args.command == "clip":
        return _run_clip(args)
    if args.command == "models":
        return _run_models(args)
    if args.command == "doctor":
        return _run_doctor(args)
    if args.command == "status":
        return _run_status(args)
    if args.command == "wait":
        return _run_wait(args)
    if args.command == "cancel":
        return _run_cancel(args)
    raise HMError(ErrorCode.INVALID_ARGUMENT, f"unknown command: {args.command}")


def _mark_job_failed(job_id: Optional[str], err: HMError) -> None:
    if not job_id:
        return
    try:
        jobs.update_job(
            job_id,
            status="failed",
            error=err.to_dict(),
            stage="failed",
            activity=" ".join(err.message.split())[:200],
        )
    except Exception:  # noqa: BLE001
        pass


def _mark_job_cancelled(job_id: Optional[str]) -> None:
    if not job_id:
        return
    try:
        jobs.update_job(
            job_id,
            status="cancelled",
            stage="cancelled",
            activity="cancelled by user",
        )
    except Exception:  # noqa: BLE001
        pass


def main(argv: Optional[list[str]] = None) -> int:
    raw_argv = list(sys.argv[1:] if argv is None else argv)
    json_mode = "--json" in raw_argv
    job_id: Optional[str] = None
    try:
        args = build_parser().parse_args(raw_argv)
        args._raw_argv = raw_argv
        json_mode = bool(getattr(args, "json", json_mode))
        if args.command == "analyze" and getattr(args, "job_id", None):
            job_id = args.job_id
        else:
            job_id = None
        return _run(args)
    except HMError as err:
        if err.code is ErrorCode.CANCELLED:
            _mark_job_cancelled(job_id)
        else:
            _mark_job_failed(job_id, err)
        print(f"[{err.code.value}] {err.message}", file=sys.stderr)
        print(f"hint: {err.hint}", file=sys.stderr)
        if json_mode:
            print(json.dumps({"ok": False, "error": err.to_dict()}, ensure_ascii=False))
        return err.exit_code
    except KeyboardInterrupt:
        _mark_job_cancelled(job_id)
        err = HMError(ErrorCode.CANCELLED, "cancelled by user")
        if json_mode:
            print(json.dumps({"ok": False, "error": err.to_dict()}, ensure_ascii=False))
        return 130
    except Exception as exc:  # noqa: BLE001
        err = HMError(ErrorCode.INTERNAL_ERROR, f"{type(exc).__name__}: {exc}", cause=exc)
        _mark_job_failed(job_id, err)
        print(f"[{err.code.value}] {err.message}", file=sys.stderr)
        traceback.print_exc(file=sys.stderr)
        if json_mode:
            print(json.dumps({"ok": False, "error": err.to_dict()}, ensure_ascii=False))
        return err.exit_code
