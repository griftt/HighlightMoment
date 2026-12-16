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
