from __future__ import annotations

import hashlib
import json
import threading
import uuid
from pathlib import Path
from typing import Optional

from ..runtime import cache_dir


def decision_cache_dir() -> Path:
    return cache_dir() / "decision"


def file_sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with Path(path).open("rb") as fp:
        for chunk in iter(lambda: fp.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def cache_key(
    clip_sha256: str,
    model: str,
    prompt_version: str,
    resolution: str,
) -> str:
    raw = json.dumps(
        {
            "clip": clip_sha256,
            "model": model,
            "prompt": prompt_version,
            "resolution": resolution,
        },
        sort_keys=True,
        separators=(",", ":"),
    )
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()


class DecisionCache:
    """Small JSON-backed cache keyed by clip content hash and decision settings."""

    def __init__(self, directory: Optional[Path] = None) -> None:
        self.directory = Path(directory) if directory is not None else decision_cache_dir()
        self.path = self.directory / "cache.json"
        self._lock = threading.Lock()
        self._data: dict[str, dict] = {}
        self._load()

    def _load(self) -> None:
        try:
            if not self.path.exists():
                return
            raw = json.loads(self.path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return
        if isinstance(raw, dict):
            self._data = {
                str(key): value
                for key, value in raw.items()
                if isinstance(value, dict)
            }

    def get(self, key: str) -> Optional[dict]:
        with self._lock:
            value = self._data.get(key)
            return dict(value) if value is not None else None

    def put(self, key: str, value: dict) -> None:
        with self._lock:
            self._data[key] = dict(value)
            self._save_locked()

    def _save_locked(self) -> None:
        try:
            self.directory.mkdir(parents=True, exist_ok=True)
            tmp = self.directory / f"cache.{uuid.uuid4().hex[:8]}.tmp"
            tmp.write_text(
                json.dumps(self._data, ensure_ascii=False),
                encoding="utf-8",
            )
            tmp.replace(self.path)
        except OSError:
            # Cache persistence is best-effort; never fail an analysis over it.
            pass
