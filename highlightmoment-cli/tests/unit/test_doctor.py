from pathlib import Path

from highlightmoment_cli import doctor


def test_doctor_reports_checks(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(doctor.shutil, "which", lambda name: None)
    code, report = doctor.run_doctor(tmp_path, json_mode=True)
    assert "checks" in report
    names = {c["name"] for c in report["checks"]}
    assert {"python", "platform", "ffmpeg", "providers", "model"} <= names
    assert report["platform"] in {"macos", "windows", "other"}
    assert code in (0, 3, 4)
