#!/usr/bin/env python3
"""Build and validate the archive package for cliphoop-cli (standalone single-file Rust CLI).

Packages `skills/cliphoop-cli/` (verifying `models/manifest.json` stays in sync with
`cross/models/manifest.json`) into `dist/cliphoop-cli-skillpay.zip` while enforcing
archive constraints:
  - Total zip size strictly under 3 MB
  - Zero .onnx weights, virtualenvs, or large binaries
  - Complete YAML frontmatter with `name: cliphoop-cli`
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import zipfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_SKILL_DIR = REPO_ROOT / "skills" / "cliphoop-cli"
DEFAULT_MANIFEST = REPO_ROOT / "cross" / "models" / "manifest.json"
DEFAULT_OUTPUT = REPO_ROOT / "dist" / "cliphoop-cli-skillpay.zip"

MAX_ZIP_BYTES = 3 * 1024 * 1024
MAX_SINGLE_FILE_BYTES = 512 * 1024
EXPECTED_SKILL_NAME = "cliphoop-cli"

EXCLUDED_DIRS = {
    ".venv",
    "__pycache__",
    ".pytest_cache",
    ".git",
    "dist",
    "target",
    "node_modules",
    "artifacts",
}
EXCLUDED_NAMES = {".DS_Store", "Thumbs.db"}
FORBIDDEN_SUFFIXES = {
    ".onnx",
    ".pt",
    ".pth",
    ".bin",
    ".exe",
    ".dll",
    ".dylib",
    ".so",
    ".zip",
    ".tar",
    ".gz",
    ".dmg",
    ".apk",
    ".pyc",
    ".pyo",
}
REQUIRED_ARCHIVE_ENTRIES = (
    "SKILL.md",
    "INSTALL.md",
    "models/manifest.json",
    "references/manual-rim-box.md",
    "references/schemas.md",
    "scripts/install_cliphoop.sh",
    "scripts/install_cliphoop.ps1",
)


def _validate_frontmatter(skill_md: Path, expected_name: str | None = EXPECTED_SKILL_NAME) -> tuple[str, str]:
    if not skill_md.is_file():
        raise ValueError(f"missing {skill_md}")
    text = skill_md.read_text(encoding="utf-8")
    match = re.match(r"^---\s*\n(.*?)\n---(?:\s*\n|$)", text, re.S)
    if match is None:
        raise ValueError("SKILL.md is missing YAML frontmatter (--- ... ---)")
    frontmatter = match.group(1)

    name_match = re.search(r"^name:\s*(\S+)\s*$", frontmatter, re.M)
    if name_match is None:
        raise ValueError("SKILL.md YAML frontmatter is missing 'name'")
    name = name_match.group(1).strip()

    desc_match = re.search(r"^description:\s*(.+?)\s*$", frontmatter, re.M)
    if desc_match is None or not desc_match.group(1).strip():
        raise ValueError("SKILL.md YAML frontmatter is missing non-empty 'description'")
    description = desc_match.group(1).strip()

    if expected_name is not None and name != expected_name:
        raise ValueError(
            f"SKILL.md frontmatter name must be '{expected_name}', got '{name}'"
        )
    return name, description


def _validate_manifest(manifest_path: Path) -> None:
    if not manifest_path.is_file():
        raise ValueError(f"missing model manifest: {manifest_path}")
    data = json.loads(manifest_path.read_text(encoding="utf-8"))
    bundled = [m for m in data.get("models", []) if m.get("bundled")]
    if len(bundled) < 5:
        raise ValueError(
            f"manifest {manifest_path} expected at least 5 bundled FP16 models, found {len(bundled)}"
        )


def _collect_entries(skill_dir: Path, manifest_path: Path) -> list[tuple[Path, str]]:
    if not skill_dir.is_dir():
        raise ValueError(f"skill directory not found: {skill_dir}")

    entries: list[tuple[Path, str]] = []
    for path in sorted(skill_dir.rglob("*")):
        if not path.is_file():
            continue
        rel = path.relative_to(skill_dir)
        if any(part in EXCLUDED_DIRS for part in rel.parts):
            continue
        if path.name in EXCLUDED_NAMES:
            continue
        suffix = path.suffix.lower()
        if suffix in FORBIDDEN_SUFFIXES:
            raise ValueError(
                f"forbidden binary/weight file found in skill dir: {rel.as_posix()}"
            )
        size = path.stat().st_size
        if size > MAX_SINGLE_FILE_BYTES:
            raise ValueError(
                f"file {rel.as_posix()} is {size} bytes (> {MAX_SINGLE_FILE_BYTES} bytes single-file limit)"
            )
        entries.append((path, rel.as_posix()))

    manifest_size = manifest_path.stat().st_size
    if manifest_size > MAX_SINGLE_FILE_BYTES:
        raise ValueError(f"manifest.json unexpectedly large: {manifest_size} bytes")

    existing_manifest = next(
        (src for src, arc in entries if arc == "models/manifest.json"),
        None,
    )
    if existing_manifest is not None:
        if existing_manifest.resolve() != manifest_path.resolve():
            if existing_manifest.read_bytes() != manifest_path.read_bytes():
                raise ValueError(
                    f"manifest drift detected: {existing_manifest} differs from {manifest_path}; "
                    f"sync them before packaging"
                )
    else:
        entries.append((manifest_path, "models/manifest.json"))

    arcnames = {arc for _, arc in entries}
    missing_req = [req for req in REQUIRED_ARCHIVE_ENTRIES if req not in arcnames]
    if missing_req:
        raise ValueError(f"missing required package entries: {', '.join(missing_req)}")

    entries.sort(key=lambda item: item[1])
    return entries


def validate_package(
    skill_dir: Path = DEFAULT_SKILL_DIR,
    manifest_path: Path = DEFAULT_MANIFEST,
    expected_name: str | None = EXPECTED_SKILL_NAME,
) -> tuple[str, list[tuple[Path, str]]]:
    name, _description = _validate_frontmatter(skill_dir / "SKILL.md", expected_name=expected_name)
    _validate_manifest(manifest_path)
    entries = _collect_entries(skill_dir, manifest_path)
    return name, entries


def build_package(
    output: Path = DEFAULT_OUTPUT,
    skill_dir: Path = DEFAULT_SKILL_DIR,
    manifest_path: Path = DEFAULT_MANIFEST,
    expected_name: str | None = EXPECTED_SKILL_NAME,
) -> tuple[Path, list[tuple[str, int]], int, str]:
    name, entries = validate_package(
        skill_dir=skill_dir,
        manifest_path=manifest_path,
        expected_name=expected_name,
    )

    output.parent.mkdir(parents=True, exist_ok=True)
    temp_output = output.with_name(output.name + ".tmp")
    packaged: list[tuple[str, int]] = []
    try:
        with zipfile.ZipFile(
            temp_output,
            "w",
            compression=zipfile.ZIP_DEFLATED,
            compresslevel=9,
        ) as archive:
            for src_path, arcname in entries:
                raw_bytes = src_path.read_bytes()
                info = zipfile.ZipInfo(arcname)
                info.compress_type = zipfile.ZIP_DEFLATED
                # Preserve executable permission for shell scripts on macOS/Linux.
                if arcname.endswith(".sh"):
                    info.external_attr = 0o100755 << 16
                else:
                    info.external_attr = 0o100644 << 16
                archive.writestr(info, raw_bytes)
                packaged.append((arcname, len(raw_bytes)))

        # Post-verify zip integrity & size cap
        zip_size = temp_output.stat().st_size
        if zip_size >= MAX_ZIP_BYTES:
            raise ValueError(
                f"package is {zip_size} bytes, exceeds SkillPay limit of {MAX_ZIP_BYTES} bytes"
            )
        with zipfile.ZipFile(temp_output, "r") as verify_zip:
            bad_file = verify_zip.testzip()
            if bad_file is not None:
                raise ValueError(f"corrupt zip entry detected: {bad_file}")
            for member in verify_zip.namelist():
                lower = member.lower()
                if any(lower.endswith(suf) for suf in FORBIDDEN_SUFFIXES) or ".venv/" in lower:
                    raise ValueError(f"forbidden entry leaked into zip: {member}")

        temp_output.replace(output)
    finally:
        if temp_output.exists():
            temp_output.unlink()

    return output, packaged, zip_size, name


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--output",
        type=Path,
        default=DEFAULT_OUTPUT,
        help="output zip path (default: dist/cliphoop-cli-skillpay.zip)",
    )
    parser.add_argument(
        "--skill-dir",
        type=Path,
        default=DEFAULT_SKILL_DIR,
        help="source skill directory (default: skills/cliphoop-cli)",
    )
    parser.add_argument(
        "--manifest",
        type=Path,
        default=DEFAULT_MANIFEST,
        help="ONNX manifest.json path (default: cross/models/manifest.json)",
    )
    parser.add_argument(
        "--verify-only",
        action="store_true",
        help="validate skill frontmatter, files, and manifest sync without writing a zip",
    )
    args = parser.parse_args(argv)
    output = args.output if args.output.is_absolute() else Path.cwd() / args.output

    try:
        if args.verify_only:
            name, raw_entries = validate_package(
                skill_dir=args.skill_dir,
                manifest_path=args.manifest,
            )
            print(f"skill:  {name}")
            print(f"files:  {len(raw_entries)}")
            print("status: ok (verify-only)")
            for src_path, arcname in raw_entries:
                print(f"  - {arcname} ({src_path.stat().st_size} bytes)")
            return 0
        path, entries, size, name = build_package(
            output=output,
            skill_dir=args.skill_dir,
            manifest_path=args.manifest,
        )
    except ValueError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1

    print(f"skill:  {name}")
    print(f"files:  {len(entries)}")
    print(f"size:   {size} bytes ({size / 1024:.2f} KiB, limit 3072 KiB)")
    print(f"output: {path}")
    print("contents:")
    for arcname, raw_len in entries:
        print(f"  - {arcname} ({raw_len} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
