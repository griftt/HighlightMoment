from pathlib import Path

import pytest

from highlightmoment_cli import jobs
from highlightmoment_cli.errors import HMError


def test_job_lifecycle(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(jobs, "jobs_dir", lambda: tmp_path / "jobs")
    job_id = jobs.new_job_id()
    rec = jobs.create_job(job_id, pid=12345)
    assert rec.status == "running"
    assert jobs.read_job(job_id).job_id == job_id
    jobs.update_job(job_id, progress=0.5)
    assert jobs.read_job(job_id).progress == 0.5
    jobs.update_job(job_id, status="completed", result_path=str(tmp_path / "result.json"))
    waited = jobs.wait_job(job_id, timeout=1.0, poll=0.05)
    assert waited.status == "completed"


def test_read_missing_job_raises(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(jobs, "jobs_dir", lambda: tmp_path / "jobs")
    with pytest.raises(HMError) as exc:
        jobs.read_job("nope")
    assert exc.value.code.value == "JOB_NOT_FOUND"


def test_failed_job_carries_error(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(jobs, "jobs_dir", lambda: tmp_path / "jobs")
    job_id = jobs.new_job_id()
    jobs.create_job(job_id)
    error = {"code": "MODEL_NOT_FOUND", "message": "missing", "stage": "model", "hint": "download"}
    jobs.update_job(job_id, status="failed", error=error)
    rec = jobs.wait_job(job_id, timeout=1.0, poll=0.05)
    assert rec.status == "failed"
    assert rec.error["code"] == "MODEL_NOT_FOUND"


def test_cancel_job_kills_pid(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(jobs, "jobs_dir", lambda: tmp_path / "jobs")
    killed = []
    monkeypatch.setattr(jobs, "_kill_pid", lambda pid: killed.append(pid))
    job_id = jobs.new_job_id()
    jobs.create_job(job_id, pid=4321)
    rec = jobs.cancel_job(job_id)
    assert rec.status == "cancelled"
    assert killed == [4321]
