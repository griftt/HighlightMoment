#!/usr/bin/env python3
"""Build and validate the archive package for cliphoop-cli (standalone single-file Rust CLI).

Supports dual-channel distribution from a single source of truth (`skills/cliphoop-cli/`):
  - `skillpay` (default): Paid SkillPay buyout zip (`dist/cliphoop-cli-skillpay.zip`).
    Applies strict anchor-based doc transformations to strip `skills.sh` / `npx skills add`
    free Skill installation copy, replaces it with SkillPay zip extraction instructions,
    preserves GitHub Releases CLI binary & ONNX model download links, and scans every
    text entry against forbidden leak patterns (failing non-zero on any anchor miss or leak).
  - `free`: Raw archive of `skills/cliphoop-cli/` (`dist/cliphoop-cli-free.zip`) matching
    the GitHub / `skills.sh` free Skill contents.

Enforces archive constraints for both channels:
  - Total zip size strictly under 3 MB (3072 KiB)
  - Zero .onnx weights, virtualenvs, or large binaries
  - Byte-level sync between `skills/cliphoop-cli/models/manifest.json` and `cross/models/manifest.json`
  - Complete YAML frontmatter with `name: cliphoop-cli`
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import json
import re
import sys
import zipfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_SKILL_DIR = REPO_ROOT / "skills" / "cliphoop-cli"
DEFAULT_MANIFEST = REPO_ROOT / "cross" / "models" / "manifest.json"
DEFAULT_OUTPUT = REPO_ROOT / "dist" / "cliphoop-cli-skillpay.zip"
DEFAULT_FREE_OUTPUT = REPO_ROOT / "dist" / "cliphoop-cli-free.zip"

CHANNEL_SKILLPAY = "skillpay"
CHANNEL_FREE = "free"
VALID_CHANNELS = (CHANNEL_SKILLPAY, CHANNEL_FREE)
DEFAULT_CHANNEL = CHANNEL_SKILLPAY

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
    "README.md",
    "SKILL.md",
    "INSTALL.md",
    "models/manifest.json",
    "references/manual-rim-box.md",
    "references/schemas.md",
    "scripts/install_cliphoop.sh",
    "scripts/install_cliphoop.ps1",
)
TEXT_SCAN_SUFFIXES = {
    ".md",
    ".txt",
    ".json",
    ".sh",
    ".ps1",
    ".yaml",
    ".yml",
    ".toml",
}


@dataclass(frozen=True)
class AnchorReplacement:
    rule_id: str
    target: str
    replacement: str
    expected_count: int = 1


@dataclass(frozen=True)
class PackageEntry:
    arcname: str
    src_path: Path
    content: bytes
    transformed: bool = False


# Strict exact-anchor rules applied in `skillpay` channel.
# Each anchor must match exactly once so upstream doc edits never silently drift or leak.
SKILLPAY_TRANSFORMS: dict[str, tuple[AnchorReplacement, ...]] = {
    "README.md": (
        AnchorReplacement(
            rule_id="readme-intro",
            target=(
                "`cliphoop-cli` 是面向 AI Agent（Claude Code / Cursor / Codex / Antigravity / OpenClaw 等）"
                "的免费跨平台篮球视频分析 Skill，通过 `skills.sh`（`npx skills add`）分发，"
                "驱动单文件 Rust CLI `cliphoop`（支持 macOS arm64 + CoreML 与 Windows x64 + DirectML / CPU）。"
            ),
            replacement=(
                "`cliphoop-cli` 是面向 AI Agent（Claude Code / Cursor / Codex / Antigravity / OpenClaw 等）"
                "的跨平台篮球视频分析 Skill（SkillPay 买断版），"
                "驱动单文件 Rust CLI `cliphoop`（支持 macOS arm64 + CoreML 与 Windows x64 + DirectML / CPU）。"
            ),
        ),
        AnchorReplacement(
            rule_id="readme-tree",
            target=(
                "skills/cliphoop-cli/\n"
                "├── SKILL.md                       # Agent 工作流规范（name: cliphoop-cli）\n"
                "├── INSTALL.md                     # macOS / Windows 免费安装与初始化指南"
            ),
            replacement=(
                "cliphoop-cli/\n"
                "├── SKILL.md                       # Agent 工作流规范（name: cliphoop-cli）\n"
                "├── INSTALL.md                     # macOS / Windows 安装与初始化指南"
            ),
        ),
        AnchorReplacement(
            rule_id="readme-install-and-maintainer",
            target=(
                "## 快速安装（免费）\n\n"
                "### 1. 安装 Skill 到 AI Agent\n\n"
                "```bash\n"
                "npx skills add griftt/HighlightMoment --skill cliphoop-cli\n"
                "```\n\n"
                "### 2. 下载 `cliphoop` 单文件 CLI 与模型\n\n"
                "从 GitHub Releases（`https://github.com/griftt/HighlightMoment/releases/latest/download/`）"
                "下载并校验单文件二进制（路径相对于本 Skill 目录）：\n\n"
                "- **macOS (Apple Silicon arm64)**：`bash scripts/install_cliphoop.sh`\n"
                "- **Windows (x64 PowerShell)**：`powershell -ExecutionPolicy Bypass -File scripts/install_cliphoop.ps1`\n\n"
                "安装 FFmpeg 后运行 `cliphoop doctor --json && cliphoop models download --json && cliphoop models verify --json`。完整步骤见 `INSTALL.md`。\n\n"
                "## 维护者自检（仓库内使用）\n\n"
                "```bash\n"
                "# 验证 skills CLI 能识别出 cliphoop-cli\n"
                "npx --yes skills add . --list\n\n"
                "# 校验 Skill 目录完整性与 models/manifest.json 同步状态（不产出 zip）\n"
                "python3 cross/scripts/build_skillpay_package.py --verify-only\n\n"
                "# 如需生成独立 zip 归档包（默认输出 dist/cliphoop-cli-skillpay.zip）\n"
                "python3 cross/scripts/build_skillpay_package.py\n"
                "```"
            ),
            replacement=(
                "## 快速安装\n\n"
                "### 1. 解压 Skill 到 AI Agent 目录\n\n"
                "将 SkillPay 下载的 `cliphoop-cli-skillpay.zip` 解压到所用 AI Agent 的 skills 目录下"
                "（解压后该目录内应直接包含 `SKILL.md`、`INSTALL.md`、`models/`、`references/`、`scripts/`）：\n\n"
                "- **macOS / Linux（以 Antigravity 为例，可按所用 Agent 替换目录）**：\n"
                "  ```bash\n"
                "  mkdir -p ~/.gemini/config/skills/cliphoop-cli\n"
                "  unzip -o cliphoop-cli-skillpay.zip -d ~/.gemini/config/skills/cliphoop-cli\n"
                "  ```\n"
                "- **Windows PowerShell（以 Antigravity 为例）**：\n"
                "  ```powershell\n"
                "  Expand-Archive -Path .\\cliphoop-cli-skillpay.zip -DestinationPath \"$HOME\\.gemini\\config\\skills\\cliphoop-cli\" -Force\n"
                "  ```\n\n"
                "> 如使用 Claude Code（`~/.claude/skills/cliphoop-cli`）、Codex（`~/.codex/skills/cliphoop-cli`）"
                "或 Cursor / OpenClaw，替换为对应工具的 skills 目录即可；完整路径与步骤见 `INSTALL.md`。\n\n"
                "### 2. 下载 `cliphoop` 单文件 CLI 与模型\n\n"
                "在已解压的 `cliphoop-cli` Skill 目录内执行一键安装脚本，从 GitHub Releases"
                "（`https://github.com/griftt/HighlightMoment/releases/latest/download/`）下载并校验单文件二进制：\n\n"
                "- **macOS (Apple Silicon arm64)**：`bash scripts/install_cliphoop.sh`\n"
                "- **Windows (x64 PowerShell)**：`powershell -ExecutionPolicy Bypass -File scripts/install_cliphoop.ps1`\n\n"
                "安装 FFmpeg 后运行 `cliphoop doctor --json && cliphoop models download --json && cliphoop models verify --json`。完整步骤见 `INSTALL.md`。"
            ),
        ),
    ),
    "INSTALL.md": (
        AnchorReplacement(
            rule_id="install-intro",
            target=(
                "`cliphoop` 是跨平台单文件 Rust 篮球视频分析工具，支持 macOS（Apple Silicon arm64 + CoreML）与 "
                "Windows（x64 + DirectML）。零 Python 依赖，只需免费安装 Skill、单文件二进制、FFmpeg 与 5 个 FP16 模型。"
            ),
            replacement=(
                "`cliphoop` 是跨平台单文件 Rust 篮球视频分析工具，支持 macOS（Apple Silicon arm64 + CoreML）与 "
                "Windows（x64 + DirectML）。零 Python 依赖，解压安装本 Skill 后，再安装单文件二进制、FFmpeg 与 5 个 FP16 模型即可使用。"
            ),
        ),
        AnchorReplacement(
            rule_id="install-step0-skills-sh",
            target=(
                "## 0. 免费安装 `cliphoop-cli` Skill（`skills.sh`）\n\n"
                "通过 `npx skills add` 一键安装到 Claude Code / Cursor / Codex / Antigravity 等支持的 AI Agent：\n\n"
                "```bash\n"
                "# 直接安装 cliphoop-cli（推荐）\n"
                "npx skills add griftt/HighlightMoment --skill cliphoop-cli\n\n"
                "# 或交互式查看并选择仓库内的 Skill\n"
                "npx skills add griftt/HighlightMoment\n"
                "```"
            ),
            replacement=(
                "## 0. 解压安装 `cliphoop-cli` Skill\n\n"
                "将 SkillPay 下载的 `cliphoop-cli-skillpay.zip` 解压到所用 AI Agent 的 skills 目录下的 `cliphoop-cli` 文件夹"
                "（解压后该目录内应直接包含 `SKILL.md`、`INSTALL.md`、`models/`、`references/`、`scripts/`）：\n\n"
                "- **Antigravity**：`~/.gemini/config/skills/cliphoop-cli`\n"
                "- **Claude Code**：`~/.claude/skills/cliphoop-cli`\n"
                "- **Codex**：`~/.codex/skills/cliphoop-cli`\n"
                "- **Cursor / OpenClaw**：解压到对应 Agent 的 skills 目录（例如 `~/.agents/skills/cliphoop-cli`）\n\n"
                "```bash\n"
                "# macOS / Linux 示例（以 Antigravity 为例）\n"
                "mkdir -p ~/.gemini/config/skills/cliphoop-cli\n"
                "unzip -o cliphoop-cli-skillpay.zip -d ~/.gemini/config/skills/cliphoop-cli\n"
                "```\n\n"
                "```powershell\n"
                "# Windows PowerShell 示例（以 Antigravity 为例）\n"
                "Expand-Archive -Path .\\cliphoop-cli-skillpay.zip -DestinationPath \"$HOME\\.gemini\\config\\skills\\cliphoop-cli\" -Force\n"
                "```"
            ),
        ),
        AnchorReplacement(
            rule_id="install-step1-download",
            target=(
                "安装脚本从 GitHub Releases（`https://github.com/griftt/HighlightMoment/releases/latest/download/`）"
                "免费下载对应平台单文件发布包（`cliphoop-macos-arm64.tar.gz` 或 `cliphoop-windows-x64.zip`），"
                "**严格校验 `.sha256` 摘要**后安装并运行 `cliphoop doctor --json`。\n\n"
                "> 以下 `scripts/...` 路径均相对于已安装的 `cliphoop-cli` Skill 目录（或仓库内的 `skills/cliphoop-cli/` 目录）。"
            ),
            replacement=(
                "安装脚本从 GitHub Releases（`https://github.com/griftt/HighlightMoment/releases/latest/download/`）"
                "下载对应平台单文件发布包（`cliphoop-macos-arm64.tar.gz` 或 `cliphoop-windows-x64.zip`），"
                "**严格校验 `.sha256` 摘要**后安装并运行 `cliphoop doctor --json`。\n\n"
                "> 以下 `scripts/...` 路径均相对于已解压安装的 `cliphoop-cli` Skill 目录。"
            ),
        ),
    ),
    "SKILL.md": (
        AnchorReplacement(
            rule_id="skill-first-install",
            target=(
                "## 首次安装\n\n"
                "`cliphoop-cli` Skill 可通过 `skills.sh` 免费安装（`npx skills add griftt/HighlightMoment --skill cliphoop-cli`）。\n\n"
                "首次使用单文件 CLI 时，先按本 Skill 目录下的 `INSTALL.md` 执行对应平台的一键安装脚本"
                "（从 GitHub Releases `griftt/HighlightMoment` 的 `releases/latest/download/` 免费下载单文件二进制并严格校验 SHA-256；"
                "以下命令路径相对于本 Skill 所在目录）：\n\n"
                "- **macOS (Apple Silicon arm64)**：`bash scripts/install_cliphoop.sh`\n"
                "- **Windows (x64 PowerShell)**：`powershell -ExecutionPolicy Bypass -File scripts/install_cliphoop.ps1`\n\n"
                "然后运行自检并从 GitHub Releases 免费下载 5 个 FP16 模型："
            ),
            replacement=(
                "## 首次安装\n\n"
                "首次使用单文件 CLI 时，先按本 Skill 目录下的 `INSTALL.md` 执行对应平台的一键安装脚本"
                "（从 GitHub Releases `griftt/HighlightMoment` 的 `releases/latest/download/` 下载单文件二进制并严格校验 SHA-256；"
                "以下命令路径相对于本 Skill 所在目录）：\n\n"
                "- **macOS (Apple Silicon arm64)**：`bash scripts/install_cliphoop.sh`\n"
                "- **Windows (x64 PowerShell)**：`powershell -ExecutionPolicy Bypass -File scripts/install_cliphoop.ps1`\n\n"
                "然后运行自检并从 GitHub Releases 下载 5 个 FP16 模型："
            ),
        ),
        AnchorReplacement(
            rule_id="skill-ref-install",
            target="- `INSTALL.md`：macOS / Windows 免费安装 Skill、`cliphoop` 单文件 CLI、FFmpeg 与 5 模型初始化指南。",
            replacement="- `INSTALL.md`：macOS / Windows 解压安装 Skill、`cliphoop` 单文件 CLI、FFmpeg 与 5 模型初始化指南。",
        ),
    ),
}

# Forbidden leak patterns scanned across EVERY text entry in `skillpay` packages.
# Note: bare "免费" is intentionally NOT banned globally because SKILL.md legitimately uses
# "免费、零上传" / "不想上传 / 免费" to distinguish local offline detection ($0 cloud API fee)
# from cloud VLM modes. Instead, we ban all free-installation / free-distribution copy explicitly.
SKILLPAY_FORBIDDEN_PATTERNS: tuple[tuple[str, re.Pattern[str]], ...] = (
    ("skills.sh reference", re.compile(r"skills\.sh", re.IGNORECASE)),
    ("npx skills command", re.compile(r"\bnpx\s+(?:--yes\s+|-y\s+)?skills\b", re.IGNORECASE)),
    ("free skill install copy (免费安装)", re.compile(r"免费安装")),
    ("free skill description (免费跨平台)", re.compile(r"免费跨平台")),
    ("free quick install heading (快速安装（免费）)", re.compile(r"快速安装[（(]免费[）)]")),
    ("free download copy (免费下载)", re.compile(r"免费下载")),
    ("repo free skill path (skills/cliphoop-cli)", re.compile(r"(?<![/\\])\bskills/cliphoop-cli\b")),
    (
        "repo free skill GitHub URL",
        re.compile(r"github\.com/griftt/HighlightMoment/(?:tree|blob)/[^/\s]+/skills/", re.IGNORECASE),
    ),
    ("maintainer packaging script reference", re.compile(r"build_skillpay_package\.py")),
)

# Guardrails ensuring critical buyer-facing install pointers remain intact in `skillpay` packages.
SKILLPAY_REQUIRED_SNIPPETS: dict[str, tuple[str, ...]] = {
    "README.md": (
        "cliphoop-cli-skillpay.zip",
        "https://github.com/griftt/HighlightMoment/releases/latest/download/",
        "scripts/install_cliphoop.sh",
        "scripts/install_cliphoop.ps1",
        "INSTALL.md",
    ),
    "INSTALL.md": (
        "cliphoop-cli-skillpay.zip",
        "https://github.com/griftt/HighlightMoment/releases/latest/download/",
        "scripts/install_cliphoop.sh",
        "scripts/install_cliphoop.ps1",
        "cliphoop models download --json",
    ),
    "SKILL.md": (
        "INSTALL.md",
        "scripts/install_cliphoop.sh",
        "scripts/install_cliphoop.ps1",
        "cliphoop models download --json",
    ),
}

RELATIVE_DOC_REF_RE = re.compile(
    r"`((?:models|references|scripts)/[A-Za-z0-9._/-]+|(?:SKILL|INSTALL|README)\.md)`"
)


def _default_output_for_channel(channel: str) -> Path:
    if channel == CHANNEL_SKILLPAY:
        return DEFAULT_OUTPUT
    if channel == CHANNEL_FREE:
        return DEFAULT_FREE_OUTPUT
    raise ValueError(f"unsupported channel: {channel}")


def _validate_frontmatter_text(
    text: str,
    source_label: str,
    expected_name: str | None = EXPECTED_SKILL_NAME,
) -> tuple[str, str]:
    match = re.match(r"^---\s*\n(.*?)\n---(?:\s*\n|$)", text, re.S)
    if match is None:
        raise ValueError(f"{source_label} is missing YAML frontmatter (--- ... ---)")
    frontmatter = match.group(1)

    for lineno, raw_line in enumerate(frontmatter.splitlines(), start=1):
        stripped = raw_line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if raw_line.startswith((" ", "\t", "-")):
            continue
        if not re.match(r"^[A-Za-z0-9_-]+\s*:", raw_line):
            raise ValueError(
                f"{source_label} YAML frontmatter syntax error on line {lineno}: {raw_line!r}"
            )

    name_match = re.search(r"^name:\s*(\S+)\s*$", frontmatter, re.M)
    if name_match is None:
        raise ValueError(f"{source_label} YAML frontmatter is missing 'name'")
    name = name_match.group(1).strip()

    desc_match = re.search(r"^description:\s*(.+?)\s*$", frontmatter, re.M)
    if desc_match is None or not desc_match.group(1).strip():
        raise ValueError(f"{source_label} YAML frontmatter is missing non-empty 'description'")
    description = desc_match.group(1).strip()

    if expected_name is not None and name != expected_name:
        raise ValueError(
            f"{source_label} frontmatter name must be '{expected_name}', got '{name}'"
        )
    return name, description


def _validate_frontmatter(
    skill_md: Path,
    expected_name: str | None = EXPECTED_SKILL_NAME,
) -> tuple[str, str]:
    if not skill_md.is_file():
        raise ValueError(f"missing {skill_md}")
    text = skill_md.read_text(encoding="utf-8")
    return _validate_frontmatter_text(text, str(skill_md), expected_name=expected_name)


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


def _apply_anchor_transforms(arcname: str, text: str, rules: tuple[AnchorReplacement, ...]) -> str:
    updated = text
    for rule in rules:
        count = updated.count(rule.target)
        if count != rule.expected_count:
            raise ValueError(
                f"SkillPay transform anchor mismatch in {arcname} (rule '{rule.rule_id}'): "
                f"expected {rule.expected_count} match(es), found {count}. "
                f"Update SKILLPAY_TRANSFORMS in build_skillpay_package.py to match skills/cliphoop-cli/{arcname}."
            )
        updated = updated.replace(rule.target, rule.replacement, rule.expected_count)
    return updated


def _scan_text_for_skillpay_leaks(arcname: str, text: str) -> list[str]:
    violations: list[str] = []
    for lineno, line in enumerate(text.splitlines(), start=1):
        for label, pattern in SKILLPAY_FORBIDDEN_PATTERNS:
            if pattern.search(line):
                violations.append(
                    f"{arcname}:{lineno} matched forbidden pattern [{label}]: {line.strip()}"
                )
    return violations


def _validate_relative_doc_refs(entries: list[PackageEntry]) -> None:
    arcnames = {entry.arcname for entry in entries}
    for entry in entries:
        if not entry.arcname.endswith(".md"):
            continue
        text = entry.content.decode("utf-8")
        for match in RELATIVE_DOC_REF_RE.finditer(text):
            ref = match.group(1)
            if "..." in ref:
                continue
            if ref not in arcnames:
                raise ValueError(
                    f"broken relative reference in {entry.arcname}: '{ref}' is not in archive"
                )


def _prepare_entries(
    raw_entries: list[tuple[Path, str]],
    channel: str,
    expected_name: str | None = EXPECTED_SKILL_NAME,
) -> list[PackageEntry]:
    if channel not in VALID_CHANNELS:
        raise ValueError(
            f"unsupported channel '{channel}', expected one of: {', '.join(VALID_CHANNELS)}"
        )

    if channel == CHANNEL_SKILLPAY:
        present_arcs = {arc for _, arc in raw_entries}
        missing_transform_targets = [
            arc for arc in SKILLPAY_TRANSFORMS if arc not in present_arcs
        ]
        if missing_transform_targets:
            raise ValueError(
                f"missing transform target file(s) for SkillPay channel: {', '.join(missing_transform_targets)}"
            )

    prepared: list[PackageEntry] = []
    for src_path, arcname in raw_entries:
        raw_bytes = src_path.read_bytes()
        transformed = False
        if channel == CHANNEL_SKILLPAY and arcname in SKILLPAY_TRANSFORMS:
            text = raw_bytes.decode("utf-8")
            updated_text = _apply_anchor_transforms(arcname, text, SKILLPAY_TRANSFORMS[arcname])
            raw_bytes = updated_text.encode("utf-8")
            transformed = True
        if len(raw_bytes) > MAX_SINGLE_FILE_BYTES:
            raise ValueError(
                f"prepared file {arcname} is {len(raw_bytes)} bytes (> {MAX_SINGLE_FILE_BYTES} bytes single-file limit)"
            )
        prepared.append(
            PackageEntry(
                arcname=arcname,
                src_path=src_path,
                content=raw_bytes,
                transformed=transformed,
            )
        )

    _validate_relative_doc_refs(prepared)

    if channel == CHANNEL_SKILLPAY:
        skill_entry = next((e for e in prepared if e.arcname == "SKILL.md"), None)
        if skill_entry is None:
            raise ValueError("missing SKILL.md in prepared entries")
        _validate_frontmatter_text(
            skill_entry.content.decode("utf-8"),
            "packaged SKILL.md (skillpay)",
            expected_name=expected_name,
        )

        # Verify critical buyer-facing install pointers remain intact.
        for arcname, snippets in SKILLPAY_REQUIRED_SNIPPETS.items():
            entry = next((e for e in prepared if e.arcname == arcname), None)
            if entry is None:
                raise ValueError(f"missing required SkillPay entry: {arcname}")
            text = entry.content.decode("utf-8")
            for snippet in snippets:
                if snippet not in text:
                    raise ValueError(
                        f"SkillPay integrity check failed: {arcname} is missing expected snippet {snippet!r}"
                    )

        # Strict leak scan over every text entry in the archive.
        violations: list[str] = []
        for entry in prepared:
            if Path(entry.arcname).suffix.lower() in TEXT_SCAN_SUFFIXES:
                text = entry.content.decode("utf-8")
                violations.extend(_scan_text_for_skillpay_leaks(entry.arcname, text))
        if violations:
            detail = "\n  - ".join(violations)
            raise ValueError(
                f"SkillPay leak check failed ({len(violations)} forbidden match(es)):\n  - {detail}"
            )

    return prepared


def validate_package(
    skill_dir: Path = DEFAULT_SKILL_DIR,
    manifest_path: Path = DEFAULT_MANIFEST,
    expected_name: str | None = EXPECTED_SKILL_NAME,
    channel: str = DEFAULT_CHANNEL,
) -> tuple[str, list[PackageEntry]]:
    name, _description = _validate_frontmatter(skill_dir / "SKILL.md", expected_name=expected_name)
    _validate_manifest(manifest_path)
    raw_entries = _collect_entries(skill_dir, manifest_path)
    prepared = _prepare_entries(raw_entries, channel=channel, expected_name=expected_name)
    return name, prepared


def build_package(
    output: Path | None = None,
    skill_dir: Path = DEFAULT_SKILL_DIR,
    manifest_path: Path = DEFAULT_MANIFEST,
    expected_name: str | None = EXPECTED_SKILL_NAME,
    channel: str = DEFAULT_CHANNEL,
) -> tuple[Path, list[tuple[str, int]], int, str]:
    target_output = output if output is not None else _default_output_for_channel(channel)
    name, entries = validate_package(
        skill_dir=skill_dir,
        manifest_path=manifest_path,
        expected_name=expected_name,
        channel=channel,
    )

    target_output.parent.mkdir(parents=True, exist_ok=True)
    temp_output = target_output.with_name(target_output.name + ".tmp")
    packaged: list[tuple[str, int]] = []
    try:
        with zipfile.ZipFile(
            temp_output,
            "w",
            compression=zipfile.ZIP_DEFLATED,
            compresslevel=9,
        ) as archive:
            for entry in entries:
                info = zipfile.ZipInfo(entry.arcname)
                info.compress_type = zipfile.ZIP_DEFLATED
                # Preserve executable permission for shell scripts on macOS/Linux.
                if entry.arcname.endswith(".sh"):
                    info.external_attr = 0o100755 << 16
                else:
                    info.external_attr = 0o100644 << 16
                archive.writestr(info, entry.content)
                packaged.append((entry.arcname, len(entry.content)))

        # Post-verify zip integrity, uniqueness, size cap, and (for SkillPay) leak freedom.
        zip_size = temp_output.stat().st_size
        if zip_size >= MAX_ZIP_BYTES:
            raise ValueError(
                f"package is {zip_size} bytes, exceeds SkillPay limit of {MAX_ZIP_BYTES} bytes"
            )
        with zipfile.ZipFile(temp_output, "r") as verify_zip:
            bad_file = verify_zip.testzip()
            if bad_file is not None:
                raise ValueError(f"corrupt zip entry detected: {bad_file}")
            members = verify_zip.namelist()
            if len(members) != len(set(members)):
                raise ValueError(f"duplicate zip entries detected: {members}")
            post_violations: list[str] = []
            for member in members:
                lower = member.lower()
                if any(lower.endswith(suf) for suf in FORBIDDEN_SUFFIXES) or ".venv/" in lower:
                    raise ValueError(f"forbidden entry leaked into zip: {member}")
                if channel == CHANNEL_SKILLPAY and Path(member).suffix.lower() in TEXT_SCAN_SUFFIXES:
                    text = verify_zip.read(member).decode("utf-8")
                    post_violations.extend(_scan_text_for_skillpay_leaks(member, text))
            if post_violations:
                detail = "\n  - ".join(post_violations)
                raise ValueError(
                    f"post-write SkillPay leak check failed ({len(post_violations)} match(es)):\n  - {detail}"
                )
            if channel == CHANNEL_SKILLPAY:
                _validate_frontmatter_text(
                    verify_zip.read("SKILL.md").decode("utf-8"),
                    "zip:SKILL.md",
                    expected_name=expected_name,
                )

        temp_output.replace(target_output)
    finally:
        if temp_output.exists():
            temp_output.unlink()

    return target_output, packaged, zip_size, name


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--channel",
        choices=VALID_CHANNELS,
        default=DEFAULT_CHANNEL,
        help=(
            "distribution channel: 'skillpay' (default, strips skills.sh/npx free-install copy "
            "and enforces leak scan) or 'free' (raw skills/cliphoop-cli archive)"
        ),
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=None,
        help=(
            "output zip path (default: dist/cliphoop-cli-skillpay.zip for skillpay, "
            "dist/cliphoop-cli-free.zip for free)"
        ),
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
        help="validate skill frontmatter, files, manifest sync, and channel rules without writing a zip",
    )
    args = parser.parse_args(argv)
    if args.output is None:
        output = _default_output_for_channel(args.channel)
    else:
        output = args.output if args.output.is_absolute() else Path.cwd() / args.output

    try:
        if args.verify_only:
            name, entries = validate_package(
                skill_dir=args.skill_dir,
                manifest_path=args.manifest,
                channel=args.channel,
            )
            print(f"skill:   {name}")
            print(f"channel: {args.channel}")
            print(f"files:   {len(entries)}")
            print("status:  ok (verify-only)")
            for entry in entries:
                tag = " [transformed]" if entry.transformed else ""
                print(f"  - {entry.arcname} ({len(entry.content)} bytes){tag}")
            return 0
        path, entries, size, name = build_package(
            output=output,
            skill_dir=args.skill_dir,
            manifest_path=args.manifest,
            channel=args.channel,
        )
    except ValueError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1

    print(f"skill:   {name}")
    print(f"channel: {args.channel}")
    print(f"files:   {len(entries)}")
    print(f"size:    {size} bytes ({size / 1024:.2f} KiB, limit 3072 KiB)")
    print(f"output:  {path}")
    print("contents:")
    for arcname, raw_len in entries:
        print(f"  - {arcname} ({raw_len} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
