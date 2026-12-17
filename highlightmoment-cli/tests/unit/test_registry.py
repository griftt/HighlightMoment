import hashlib
import json
from pathlib import Path

import pytest

from highlightmoment_cli.errors import HMError
from highlightmoment_cli.models import registry


def make_cli_root(tmp_path: Path, content: bytes = b"fake-onnx") -> tuple[Path, str]:
    root = tmp_path / "cli"
    (root / "models").mkdir(parents=True)
    sha = hashlib.sha256(content).hexdigest()
    manifest = {
        "models": [
            {
                "name": "yolo26s_3cls_mix_20261213",
                "filename": "yolo26s_3cls_mix_20261213.onnx",
                "sha256": sha,
                "url": "https://example.invalid/model.onnx",
                "size_bytes": len(content),
            }
        ]
    }
    (root / "models" / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
    return root, sha


def test_load_manifest(tmp_path: Path):
    root, sha = make_cli_root(tmp_path)
    entries = registry.load_manifest(root)
    assert len(entries) == 1
    assert entries[0].name == "yolo26s_3cls_mix_20261213"
    assert entries[0].sha256 == sha


def test_ensure_model_uses_local_override_and_verifies(tmp_path: Path):
    root, sha = make_cli_root(tmp_path)
    local = tmp_path / "local.onnx"
    local.write_bytes(b"fake-onnx")
    path, entry = registry.ensure_model(root, model_override=str(local), allow_download=False)
    assert path == local
    assert entry.sha256 == sha


def test_ensure_model_checksum_mismatch_raises(tmp_path: Path):
    root, _ = make_cli_root(tmp_path)
    bad = tmp_path / "bad.onnx"
    bad.write_bytes(b"corrupt")
    with pytest.raises(HMError) as exc:
        registry.ensure_model(root, model_override=str(bad), allow_download=False)
    assert exc.value.code.value == "MODEL_CHECKSUM_MISMATCH"


def test_ensure_model_missing_without_download_raises(tmp_path: Path, monkeypatch):
    root, _ = make_cli_root(tmp_path)
    monkeypatch.setattr(registry, "models_cache_dir", lambda: tmp_path / "cache")
    with pytest.raises(HMError) as exc:
        registry.ensure_model(root, allow_download=False)
    assert exc.value.code.value == "MODEL_NOT_FOUND"


def test_ensure_model_downloads_into_cache(tmp_path: Path, monkeypatch):
    root, _ = make_cli_root(tmp_path)
    cache = tmp_path / "cache"
    monkeypatch.setattr(registry, "models_cache_dir", lambda: cache)

    def fake_download(entry, dest: Path):
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(b"fake-onnx")

    monkeypatch.setattr(registry, "_download_file", fake_download)
    path, entry = registry.ensure_model(root, allow_download=True)
    assert path == cache / entry.filename
    assert path.read_bytes() == b"fake-onnx"


def test_ensure_model_logs_cache_and_download_activity(tmp_path: Path, monkeypatch):
    from highlightmoment_cli.logging_utils import HMLogger

    root, _ = make_cli_root(tmp_path)
    cache = tmp_path / "cache"
    monkeypatch.setattr(registry, "models_cache_dir", lambda: cache)

    def fake_download(entry, dest: Path):
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(b"fake-onnx")

    monkeypatch.setattr(registry, "_download_file", fake_download)
    logger = HMLogger(tmp_path / "model.log")
    registry.ensure_model(root, allow_download=True, logger=logger)
    first = (tmp_path / "model.log").read_text(encoding="utf-8")
    assert "model cache check" in first
    assert "model download started" in first
    assert "model checksum verified" in first

    logger2 = HMLogger(tmp_path / "model2.log")
    registry.ensure_model(root, allow_download=True, logger=logger2)
    logger2.close()
    second = (tmp_path / "model2.log").read_text(encoding="utf-8")
    assert "model cache hit" in second
    logger.close()
