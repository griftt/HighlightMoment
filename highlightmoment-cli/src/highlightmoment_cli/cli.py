from __future__ import annotations

import argparse
import dataclasses
import json
import platform
import sys
from pathlib import Path
from typing import Optional

from . import __version__
from . import doctor
from .analyzer import analyze_video
from .config import AnalysisConfig, ClipConfig
from .errors import ErrorCode, HMError
from .logging_utils import create_run_logger
from .models.registry import ensure_model, load_manifest
from .models.yolo_onnx import YoloOnnxInference
from .video.clipper import export_clips
from .video.reader import probe_video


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


def _run_analyze(args: argparse.Namespace) -> int:
    video_path = Path(args.video)
    if not video_path.exists():
        raise HMError(ErrorCode.VIDEO_NOT_FOUND, f"video not found: {video_path}")
    if args.out:
        out_dir = Path(args.out)
    else:
        out_dir = video_path.parent / f"{video_path.stem}_highlightmoment"
    _ensure_out_dir(out_dir)

    log_level = "debug" if args.debug else args.log_level
    log_file = Path(args.log_file) if args.log_file else None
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
            warnings=warnings,
        )
        result_path = out_dir / "result.json"
        try:
            result_path.write_text(
                json.dumps(result, ensure_ascii=False, indent=2),
                encoding="utf-8",
            )
        except OSError as exc:
            raise HMError(
                ErrorCode.OUTPUT_WRITE_FAILED,
                f"cannot write result JSON: {exc}",
                cause=exc,
            ) from exc
        _emit(result, args.json)
        return 0
    finally:
        if logger is not None:
            logger.close()


def _run_clip(args: argparse.Namespace) -> int:
    video_path = Path(args.video)
    events_path = Path(args.events)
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
    events = data.get("events", []) if isinstance(data, dict) else []
    timestamps: list[float] = []
    for item in events:
        if isinstance(item, dict) and item.get("timestamp") is not None:
            timestamps.append(float(item["timestamp"]))
    starting_index = (
        int(events[0].get("index", 1))
        if events and isinstance(events[0], dict)
        else 1
    )
    meta = probe_video(video_path)
    out_dir = Path(args.out)
    _ensure_out_dir(out_dir)
    logger = None
    try:
        if args.log_file:
            logger = create_run_logger(
                out_dir,
                log_file=Path(args.log_file),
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
