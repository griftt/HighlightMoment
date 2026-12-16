from __future__ import annotations

import argparse
import dataclasses
import json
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
from .errors import ErrorCode, HMError, exit_code_for
from .logging_utils import create_run_logger
from .models.registry import ensure_model, load_manifest
from .models.yolo_onnx import YoloOnnxInference
from .video.clipper import export_clips
from .video.reader import probe_video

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
        "--sensitivity",
        choices=["strict", "balanced", "highRecall"],
        default="balanced",
    )
    p_analyze.add_argument("--start", type=float, default=None)
    p_analyze.add_argument("--end", type=float, default=None)
    p_analyze.add_argument("--rotate180", action="store_true")
    p_analyze.add_argument("--frame-skip", type=int, default=3)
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


def _start_background_analyze(args: argparse.Namespace) -> int:
    raw_argv = list(getattr(args, "_raw_argv", []))
    job_id = jobs.new_job_id()
    jobs.create_job(job_id)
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
    kwargs: dict = {
        "stdout": subprocess.DEVNULL,
        "stderr": subprocess.DEVNULL,
    }
    if sys.platform.startswith("win"):
        kwargs["creationflags"] = subprocess.CREATE_NEW_PROCESS_GROUP
    else:
        kwargs["start_new_session"] = True
    try:
        proc = subprocess.Popen(command, **kwargs)
    except OSError as exc:
        error = HMError(
            ErrorCode.INTERNAL_ERROR,
            f"failed to start background job: {exc}",
            cause=exc,
        )
        jobs.update_job(job_id, status="failed", error=error.to_dict())
        raise error from exc
    jobs.update_job(job_id, pid=proc.pid)
    _emit({"jobId": job_id, "status": "running"}, args.json)
    return 0


def _run_analyze(args: argparse.Namespace) -> int:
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
    try:
        try:
            logger = create_run_logger(
                out_dir,
                level=log_level,
                log_file=log_file,
                jsonl=args.log_format == "jsonl",
            )
        except OSError as exc:
            raise HMError(
                ErrorCode.OUTPUT_DIR_NOT_WRITABLE,
                f"cannot create log file: {exc}",
                cause=exc,
            ) from exc

        config = AnalysisConfig(
            frame_skip=args.frame_skip,
            start_time=args.start,
            end_time=args.end,
            sensitivity=args.sensitivity,
            rotate180=args.rotate180,
            debug_mode=args.debug,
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
                    try:
                        jobs.update_job(job_id, progress=float(fraction))
                    except Exception:  # noqa: BLE001
                        pass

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
        if job_id:
            jobs.update_job(
                job_id,
                status="completed",
                result_path=str(result_path),
                progress=1.0,
            )
        _emit(result, args.json)
        return 0
    except HMError as err:
        if logger is not None:
            logger.error("cli", f"{err.code.value}: {err.message}", exc=err)
        raise
    except Exception as exc:
        if logger is not None:
            logger.error("cli", "unexpected error", exc=exc)
        raise
    finally:
        if logger is not None:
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
    meta = probe_video(video_path)
    out_dir = Path(args.out).resolve()
    _ensure_out_dir(out_dir)
    logger = None
    try:
        if args.log_file:
            logger = create_run_logger(
                out_dir,
                log_file=Path(args.log_file).resolve(),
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
    if args.models_command == "list":
        entries = load_manifest(cli_root)
        _emit(
            {"models": [dataclasses.asdict(entry) for entry in entries]},
            args.json,
        )
        return 0
    if args.models_command == "download":
        entries = load_manifest(cli_root)
        downloaded = []
        for entry in entries:
            path, resolved = ensure_model(
                cli_root,
                name=entry.name,
                allow_download=True,
            )
            downloaded.append(
                {
                    "name": resolved.name,
                    "path": str(path),
                    "sha256": resolved.sha256,
                }
            )
        _emit({"models": downloaded}, args.json)
        return 0
    raise HMError(
        ErrorCode.INVALID_ARGUMENT,
        f"unknown models command: {args.models_command}",
    )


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
    record = jobs.wait_job(args.job_id, timeout=args.timeout)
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
        jobs.update_job(job_id, status="failed", error=err.to_dict())
    except Exception:  # noqa: BLE001
        pass


def _mark_job_cancelled(job_id: Optional[str]) -> None:
    if not job_id:
        return
    try:
        jobs.update_job(job_id, status="cancelled")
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
