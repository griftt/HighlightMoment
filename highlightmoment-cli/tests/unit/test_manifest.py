import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def test_manifest_schema():
    data = json.loads((ROOT / "models" / "manifest.json").read_text(encoding="utf-8"))
    assert "models" in data and data["models"]
    entry = data["models"][0]
    for key in ("name", "filename", "sha256", "url", "size_bytes"):
        assert key in entry
    assert entry["filename"].endswith(".onnx")
    assert len(entry["sha256"]) == 64
    assert entry["size_bytes"] > 0


def test_docs_exist():
    for name in ("SKILL.md", "INSTALL.md"):
        assert (ROOT / name).exists()
