from __future__ import annotations

import hashlib
import json
import urllib.request
from dataclasses import dataclass
from pathlib import Path
from typing import Optional

from ..errors import ErrorCode, HMError
from ..runtime import models_cache_dir


@dataclass(frozen=True)
class ModelEntry:
    name: str
    filename: str
    sha256: str
    url: str
    size_bytes: int


def load_manifest(cli_root: Path) -> list[ModelEntry]:
    path = Path(cli_root) / "models" / "manifest.json"
    if not path.exists():
        raise HMError(ErrorCode.MODEL_NOT_FOUND, f"manifest not found: {path}")
    data = json.loads(path.read_text(encoding="utf-8"))
    return [ModelEntry(**item) for item in data["models"]]


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as fp:
        for chunk in iter(lambda: fp.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _download_file(entry: ModelEntry, dest: Path) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(dest.suffix + ".part")
    try:
        urllib.request.urlretrieve(entry.url, tmp)
        tmp.replace(dest)
    except Exception as exc:  # noqa: BLE001
        tmp.unlink(missing_ok=True)
        raise HMError(
            ErrorCode.MODEL_DOWNLOAD_FAILED,
            f"failed to download {entry.filename}: {exc}",
            cause=exc,
        ) from exc


def ensure_model(
    cli_root: Path,
    name: Optional[str] = None,
    allow_download: bool = True,
    model_override: Optional[str] = None,
    logger=None,
    warnings: Optional[list[dict]] = None,
) -> tuple[Path, ModelEntry]:
    entries = load_manifest(cli_root)
    if name is not None:
        entries = [e for e in entries if e.name == name]
        if not entries:
            raise HMError(ErrorCode.MODEL_NOT_FOUND, f"model not in manifest: {name}")
    entry = entries[0]

    if model_override:
        path = Path(model_override)
        if logger is not None:
            logger.info(
                "models",
                "model override",
                name=entry.name,
                path=str(path),
            )
        if not path.exists():
            raise HMError(ErrorCode.MODEL_NOT_FOUND, f"model file not found: {path}")
        actual = sha256_file(path)
        if actual != entry.sha256:
            raise HMError(
                ErrorCode.MODEL_CHECKSUM_MISMATCH,
                f"sha256 mismatch for {path}: expected {entry.sha256}, got {actual}",
            )
        if logger is not None:
            logger.info(
                "models",
                "model checksum verified",
                name=entry.name,
                path=str(path),
            )
        return path, entry

    path = models_cache_dir() / entry.filename
    if logger is not None:
        logger.info(
            "models",
            "model cache check",
            name=entry.name,
            path=str(path),
        )
    if path.exists():
        actual = sha256_file(path)
        if actual == entry.sha256:
            if logger is not None:
                logger.info(
                    "models",
                    "model cache hit",
                    name=entry.name,
                    path=str(path),
                )
            return path, entry
        path.unlink()
        if not allow_download:
            raise HMError(
                ErrorCode.MODEL_CHECKSUM_MISMATCH,
                f"cached model checksum mismatch: {path}",
            )
        if logger is not None:
            logger.warn(
                "models",
                "cached model checksum mismatch, redownloading",
                path=str(path),
            )

    if not allow_download:
        raise HMError(
            ErrorCode.MODEL_NOT_FOUND,
            f"model not found in cache: {path}",
            hint="运行 hm.py models download，或用 --model 指定本地 ONNX 文件",
        )

    if logger is not None:
        logger.info(
            "models",
            "model download started",
            name=entry.name,
            url=entry.url,
            size_bytes=entry.size_bytes,
        )
    _download_file(entry, path)
    if logger is not None:
        logger.info(
            "models",
            "model download complete",
            name=entry.name,
            path=str(path),
        )
    actual = sha256_file(path)
    if actual != entry.sha256:
        path.unlink(missing_ok=True)
        raise HMError(
            ErrorCode.MODEL_CHECKSUM_MISMATCH,
            f"downloaded model checksum mismatch: expected {entry.sha256}, got {actual}",
        )
    if logger is not None:
        logger.info(
            "models",
            "model checksum verified",
            name=entry.name,
            sha256=actual,
        )
        logger.info("models", "model ready", name=entry.name, path=str(path))
    return path, entry
