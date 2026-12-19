#!/usr/bin/env python3
"""Build the SkillPay upload package for highlightmoment-cli.

The package stays under 3 MB: it includes source, docs, model manifest,
scripts and tests, but excludes virtualenvs, ONNX weights and caches.
"""

from __future__ import annotations

import argparse
import re
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_OUTPUT = ROOT / "dist" / "highlightmoment-cli-skillpay.zip"
MAX_BYTES = 3 * 1024 * 1024

TOP_LEVEL_FILES = (
    "SKILL.md",
    "INSTALL.md",
    "hm.py",
    "requirements.txt",
    "requirements-dev.txt",
)
INCLUDE_DIRS = ("src", "models", "scripts", "tests", "references")
EXCLUDED_DIRS = {".venv", "__pycache__", ".pytest_cache", ".git", "dist"}
EXCLUDED_NAMES = {".DS_Store"}
EXCLUDED_SUFFIXES = {".pyc", ".pyo", ".onnx", ".zip"}


def _iter_package_files(root: Path) -> list[Path]:
    files: list[Path] = []
    for name in TOP_LEVEL_FILES:
        path = root / name
        if path.is_file():
            files.append(path)
    for dirname in INCLUDE_DIRS:
        base = root / dirname
        if not base.is_dir():
            continue
        for path in sorted(base.rglob("*")):
            if not path.is_file():
                continue
            relative_parts = path.relative_to(root).parts
            if any(part in EXCLUDED_DIRS for part in relative_parts):
                continue
            if path.name in EXCLUDED_NAMES:
                continue
            if path.suffix.lower() in EXCLUDED_SUFFIXES:
                continue
            files.append(path)
    return files


def _read_skill_name(root: Path) -> str:
    skill_md = root / "SKILL.md"
    if not skill_md.is_file():
        raise ValueError(f"missing {skill_md}")
    text = skill_md.read_text(encoding="utf-8")
    match = re.match(r"^---\s*\n(.*?)\n---(?:\s*\n|$)", text, re.S)
    if match is None:
        raise ValueError("SKILL.md is missing YAML frontmatter")
    name_match = re.search(r"^name:\s*(\S+)\s*$", match.group(1), re.M)
    if name_match is None:
        raise ValueError("SKILL.md frontmatter is missing name")
    return name_match.group(1)


def build_package(output: Path, root: Path = ROOT) -> tuple[Path, int, int, str]:
    name = _read_skill_name(root)
    files = _iter_package_files(root)
    output.parent.mkdir(parents=True, exist_ok=True)
    temp_output = output.with_name(output.name + ".tmp")
    try:
        with zipfile.ZipFile(
            temp_output,
            "w",
            compression=zipfile.ZIP_DEFLATED,
            compresslevel=9,
        ) as archive:
            for path in files:
                archive.write(path, path.relative_to(root).as_posix())
        size = temp_output.stat().st_size
        if size > MAX_BYTES:
            raise ValueError(
                f"package is {size} bytes, exceeds SkillPay limit of {MAX_BYTES} bytes"
            )
        temp_output.replace(output)
    finally:
        if temp_output.exists():
            temp_output.unlink()
    return output, len(files), size, name


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--output",
        type=Path,
        default=DEFAULT_OUTPUT,
        help="output zip path (default: dist/highlightmoment-cli-skillpay.zip)",
    )
    args = parser.parse_args(argv)
    output = args.output if args.output.is_absolute() else Path.cwd() / args.output
    try:
        path, count, size, name = build_package(output)
    except ValueError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    print(f"skill: {name}")
    print(f"files: {count}")
    print(f"size: {size} bytes ({size / 1024:.1f} KiB)")
    print(f"output: {path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
