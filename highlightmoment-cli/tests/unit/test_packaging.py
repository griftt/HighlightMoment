import re
import subprocess
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BUILD_SCRIPT = ROOT / "scripts" / "build_skillpay_package.py"
MAX_BYTES = 3 * 1024 * 1024


def test_build_skillpay_package(tmp_path: Path) -> None:
    output = tmp_path / "highlightmoment-cli-skillpay.zip"
    result = subprocess.run(
        [sys.executable, str(BUILD_SCRIPT), "--output", str(output)],
        cwd=ROOT,
        capture_output=True,
        text=True,
        check=False,
    )
    assert result.returncode == 0, result.stderr
    assert output.exists()
    assert output.stat().st_size <= MAX_BYTES

    with zipfile.ZipFile(output) as archive:
        names = archive.namelist()
        assert "SKILL.md" in names
        assert "references/cli-reference.md" in names
        assert "references/ai-detection.md" in names
        assert "references/manual-rim-box.md" in names
        assert "hm.py" in names
        assert "src/highlightmoment_cli/cli.py" in names
        assert "models/manifest.json" in names
        assert not any(name.endswith(".onnx") for name in names)
        assert not any(".venv/" in name for name in names)
        assert not any("__pycache__" in name for name in names)
        assert not any(".pytest_cache" in name for name in names)

        skill_md = archive.read("SKILL.md").decode("utf-8")
        match = re.match(r"^---\s*\n(.*?)\n---(?:\s*\n|$)", skill_md, re.S)
        assert match is not None
        assert re.search(r"^name:\s*highlightmoment-cli\s*$", match.group(1), re.M)
