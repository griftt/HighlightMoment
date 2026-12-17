from __future__ import annotations

import json
import os
import re
import signal
import subprocess
import sys
import time
import uuid
from contextlib import contextmanager
from dataclasses import asdict, dataclass, fields, replace
from pathlib import Path
from typing import Callable, Iterator, Optional

from .errors import ErrorCode, HMError
from .runtime import jobs_dir

TERMINAL_STATUSES = {"completed", "failed", "cancelled"}
_JOB_ID_PATTERN = re.compile(r"^[A-Za-z0-9_-]+$")


@dataclass(frozen=True)
class JobRecord:
    job_id: str
    status: str = "running"
    progress: float = 0.0
    stage: Optional[str] = None
    activity: Optional[str] = None
    log_path: Optional[str] = None
    pid: Optional[int] = None
    result_path: Optional[str] = None
    error: Optional[dict] = None
    created_at: float = 0.0
    updated_at: float = 0.0

    def to_dict(self) -> dict:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict) -> "JobRecord":
        known = {field.name for field in fields(cls)}
        filtered = {key: value for key, value in data.items() if key in known}
        return cls(**filtered)


def new_job_id() -> str:
    return str(uuid.uuid4())


def _job_path(job_id: str) -> Path:
    if not job_id or not _JOB_ID_PATTERN.match(job_id):
        raise HMError(ErrorCode.JOB_NOT_FOUND, f"invalid job id: {job_id}")
    return jobs_dir() / job_id / "job.json"


def worker_log_path(job_id: str) -> Path:
    return _job_path(job_id).with_name("worker.log")


@contextmanager
def _job_lock(job_id: str) -> Iterator[None]:
    path = _job_path(job_id).with_name("job.lock")
    path.parent.mkdir(parents=True, exist_ok=True)
    fp = path.open("a+")
    try:
        if sys.platform.startswith("win"):
            import msvcrt

            fp.seek(0)
            msvcrt.locking(fp.fileno(), msvcrt.LK_LOCK, 1)
        else:
            import fcntl

            fcntl.flock(fp.fileno(), fcntl.LOCK_EX)
        yield
    finally:
        try:
            if sys.platform.startswith("win"):
                import msvcrt

                fp.seek(0)
                msvcrt.locking(fp.fileno(), msvcrt.LK_UNLCK, 1)
            else:
                import fcntl

                fcntl.flock(fp.fileno(), fcntl.LOCK_UN)
        finally:
            fp.close()


def _write(job_id: str, record: JobRecord) -> None:
    path = _job_path(job_id)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f"{path.name}.{os.getpid()}.{uuid.uuid4().hex}.tmp")
    try:
        tmp.write_text(
            json.dumps(record.to_dict(), ensure_ascii=False),
            encoding="utf-8",
        )
        tmp.replace(path)
    finally:
        tmp.unlink(missing_ok=True)


def create_job(
    job_id: str,
    pid: Optional[int] = None,
    log_path: Optional[str] = None,
    stage: Optional[str] = None,
    activity: Optional[str] = None,
) -> JobRecord:
    now = time.time()
    record = JobRecord(
        job_id=job_id,
        status="running",
        progress=0.0,
        stage=stage,
        activity=activity,
        log_path=log_path,
        pid=pid,
        result_path=None,
        error=None,
        created_at=now,
        updated_at=now,
    )
    with _job_lock(job_id):
        _write(job_id, record)
    return record


def read_job(job_id: str) -> JobRecord:
    path = _job_path(job_id)
    if not path.exists():
        raise HMError(ErrorCode.JOB_NOT_FOUND, f"job not found: {job_id}")
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise HMError(
            ErrorCode.JOB_NOT_FOUND,
            f"cannot read job record for {job_id}: {exc}",
            cause=exc,
        ) from exc
    return JobRecord.from_dict(data)


def update_job(job_id: str, **fields_to_update) -> JobRecord:
    allowed = {
        field.name for field in fields(JobRecord)
    } - {"job_id", "created_at", "updated_at"}
    unknown = set(fields_to_update) - allowed
    if unknown:
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            f"unknown job fields: {sorted(unknown)}",
        )
    with _job_lock(job_id):
        record = read_job(job_id)
        if record.status in TERMINAL_STATUSES:
            return record
        updated = replace(
            record,
            **fields_to_update,
            updated_at=time.time(),
        )
        _write(job_id, updated)
        return updated


def _pid_alive(pid: int) -> bool:
    if pid <= 0:
        return False
    if sys.platform.startswith("win"):
        try:
            proc = subprocess.run(
                ["tasklist", "/FI", f"PID eq {pid}", "/NH"],
                capture_output=True,
                text=True,
                timeout=5,
            )
            return str(pid) in proc.stdout
        except Exception:  # noqa: BLE001
            return True
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def _kill_pid(pid: int) -> None:
    try:
        if sys.platform.startswith("win"):
            proc = subprocess.run(
                ["taskkill", "/PID", str(pid), "/T", "/F"],
                capture_output=True,
                text=True,
                timeout=10,
            )
            if proc.returncode != 0:
                stderr = proc.stderr.strip()
                if "not found" in stderr.lower():
                    return
                raise HMError(
                    ErrorCode.JOB_CANCEL_FAILED,
                    f"taskkill failed for pid {pid}: {stderr}",
                )
        else:
            try:
                pgid = os.getpgid(pid)
                os.killpg(pgid, signal.SIGTERM)
            except ProcessLookupError:
                try:
                    os.kill(pid, signal.SIGTERM)
                except ProcessLookupError:
                    return
    except HMError:
        raise
    except Exception as exc:  # noqa: BLE001
        raise HMError(
            ErrorCode.JOB_CANCEL_FAILED,
            f"failed to kill pid {pid}: {exc}",
            cause=exc,
        ) from exc


def cancel_job(job_id: str) -> JobRecord:
    record = read_job(job_id)
    if record.status in TERMINAL_STATUSES:
        return record
    if record.pid is not None:
        _kill_pid(record.pid)
    return update_job(job_id, status="cancelled")


def wait_job(
    job_id: str,
    timeout: Optional[float] = None,
    poll: float = 0.5,
    on_update: Optional[Callable[[JobRecord], None]] = None,
    notify_interval: float = 1.0,
) -> JobRecord:
    deadline = None if timeout is None else time.monotonic() + max(0.0, timeout)
    last_key = None
    last_notified = 0.0
    while True:
        record = read_job(job_id)
        now = time.monotonic()
        if on_update is not None:
            key = (record.status, record.progress, record.stage, record.activity)
            if key != last_key or now - last_notified >= notify_interval:
                try:
                    on_update(record)
                except Exception:  # noqa: BLE001
                    pass
                last_key = key
                last_notified = now
        if record.status in TERMINAL_STATUSES:
            return record
        if record.pid is not None and not _pid_alive(record.pid):
            error = HMError(
                ErrorCode.INTERNAL_ERROR,
                f"job worker process {record.pid} exited without updating status",
            )
            return update_job(job_id, status="failed", error=error.to_dict())
        if deadline is not None and time.monotonic() >= deadline:
            return record
        sleep_for = max(0.01, poll)
        if deadline is not None:
            sleep_for = min(sleep_for, max(0.0, deadline - time.monotonic()))
        time.sleep(sleep_for)
