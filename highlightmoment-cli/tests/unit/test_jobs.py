from pathlib import Path
import subprocess
import sys

import pytest

from highlightmoment_cli import cli, jobs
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


def test_cancel_terminal_job_is_noop(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(jobs, "jobs_dir", lambda: tmp_path / "jobs")
    killed = []
    monkeypatch.setattr(jobs, "_kill_pid", lambda pid: killed.append(pid))
    job_id = jobs.new_job_id()
    jobs.create_job(job_id, pid=4321)
    jobs.update_job(job_id, status="completed", result_path="/tmp/r.json")
    rec = jobs.cancel_job(job_id)
    assert rec.status == "completed"
    assert killed == []


@pytest.mark.skipif(sys.platform.startswith("win"), reason="os.killpg is POSIX-only")
def test_kill_pid_treats_missing_process_as_gone(monkeypatch):
    def missing(*_args, **_kwargs):
        raise ProcessLookupError()

    monkeypatch.setattr(jobs.os, "killpg", missing)
    jobs._kill_pid(999999)


def test_kill_pid_windows_treats_taskkill_not_found_as_gone(monkeypatch):
    monkeypatch.setattr(jobs.sys, "platform", "win32")
    calls = []

    def run(cmd, **kwargs):
        calls.append(cmd)
        return subprocess.CompletedProcess(
            cmd, 1, "", "ERROR: The process 999999 not found."
        )

    monkeypatch.setattr(jobs.subprocess, "run", run)
    jobs._kill_pid(999999)
    assert calls and calls[0][:2] == ["taskkill", "/PID"]


def test_update_job_does_not_override_terminal_status(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(jobs, "jobs_dir", lambda: tmp_path / "jobs")
    job_id = jobs.new_job_id()
    jobs.create_job(job_id)
    jobs.update_job(job_id, status="cancelled")
    rec = jobs.update_job(job_id, progress=0.5, status="running")
    assert rec.status == "cancelled"
    assert jobs.read_job(job_id).status == "cancelled"


def test_wait_marks_dead_worker_failed(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(jobs, "jobs_dir", lambda: tmp_path / "jobs")
    monkeypatch.setattr(jobs, "_pid_alive", lambda pid: False)
    job_id = jobs.new_job_id()
    jobs.create_job(job_id, pid=4321)
    rec = jobs.wait_job(job_id, timeout=1.0, poll=0.01)
    assert rec.status == "failed"
    assert rec.error["code"] == "INTERNAL_ERROR"


def test_wait_timeout_does_not_mark_running_job_failed(tmp_path: Path, monkeypatch, capsys):
    monkeypatch.setattr(jobs, "jobs_dir", lambda: tmp_path / "jobs")
    job_id = jobs.new_job_id()
    jobs.create_job(job_id)
    code = cli.main(["wait", job_id, "--timeout", "0", "--json"])
    assert code == 4
    assert jobs.read_job(job_id).status == "running"
    capsys.readouterr()


def test_job_tracks_stage_activity_and_wait_callback(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(jobs, "jobs_dir", lambda: tmp_path / "jobs")
    job_id = jobs.new_job_id()
    jobs.create_job(job_id, log_path=str(tmp_path / "jobs" / job_id / "worker.log"))
    jobs.update_job(job_id, progress=0.25, stage="analyzing", activity="detecting goals")
    rec = jobs.read_job(job_id)
    assert rec.stage == "analyzing"
    assert rec.activity == "detecting goals"
    assert rec.log_path and rec.log_path.endswith("worker.log")

    seen = []
    result = jobs.wait_job(
        job_id,
        timeout=0,
        poll=0.01,
        on_update=lambda r: seen.append((r.status, r.stage, r.activity)),
    )
    assert result.status == "running"
    assert seen and seen[0][1] == "analyzing"
