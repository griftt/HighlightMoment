import json
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HM = ROOT / "hm.py"


def run_cli(*args: str):
    env = dict(os.environ)
    env["PYTHONPATH"] = str(ROOT / "src")
    return subprocess.run(
        [sys.executable, str(HM), *args],
        capture_output=True,
        text=True,
        encoding="utf-8",
        env=env,
    )


def test_version_json():
    proc = run_cli("version", "--json")
    assert proc.returncode == 0
    payload = json.loads(proc.stdout)
    assert payload["name"] == "highlightmoment-cli"
    assert payload["version"] == "0.1.0"


def test_invalid_argument_returns_code_2_with_json_error():
    proc = run_cli("analyze", "--not-a-flag", "--json")
    assert proc.returncode == 2
    payload = json.loads(proc.stdout)
    assert payload["ok"] is False
    assert payload["error"]["code"] == "INVALID_ARGUMENT"
    assert payload["error"]["stage"] == "validate"
    assert proc.stderr.strip()


def test_missing_command_returns_code_2():
    proc = run_cli("--json")
    assert proc.returncode == 2
    assert json.loads(proc.stdout)["error"]["code"] == "INVALID_ARGUMENT"


def test_docs_describe_manual_rim_box_workflow():
    skill = (ROOT / "SKILL.md").read_text(encoding="utf-8")
    install = (ROOT / "INSTALL.md").read_text(encoding="utf-8")
    for text in (skill, install):
        assert "--rim-box" in text
        assert "CALIBRATION_LOW_CONFIDENCE" in text
        assert "frame" in text
    assert "hm.py frame" in skill
    assert "非篮下视角" in skill
    assert "非篮下视角" in install
