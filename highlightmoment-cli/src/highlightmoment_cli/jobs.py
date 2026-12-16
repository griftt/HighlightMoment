from __future__ import annotations

import json
import os
import re
import signal
import subprocess
import sys
import time
import uuid
from dataclasses import asdict, dataclass, fields, replace
from pathlib import Path
from typing import Optional

from .errors import ErrorCode, HMError
from .runtime import jobs_dir

TERMINAL_STATUSES = {"completed", "failed", "cancelled"}
_JOB_ID_PATTERN = re.compile(r"^[A-Za-z0-9_-]+$")


@dataclass(frozen=True)
class JobRecord:
    job_id: str
    status: str = "running"
    progress: float = 0.0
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


def _write(job_id: str, record: JobRecord) -> None:
    path = _job_path(job_id)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(
        json.dumps(record.to_dict(), ensure_ascii=False),
        encoding="utf-8",
    )
    tmp.replace(path)


def create_job(job_id: str, pid: Optional[int] = None) -> JobRecord:
    now = time.time()
    record = JobRecord(
        job_id=job_id,
        status="running",
        progress=0.0,
        pid=pid,
        result_path=None,
        error=None,
        created_at=now,
        updated_at=now,
    )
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
    record = read_job(job_id)
    allowed = {
        field.name for field in fields(JobRecord)
    } - {"job_id", "created_at", "updated_at"}
    unknown = set(fields_to_update) - allowed
    if unknown:
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            f"unknown job fields: {sorted(unknown)}",
        )
    updated = replace(
        record,
        **fields_to_update,
        updated_at=time.time(),
    )
    _write(job_id, updated)
    return updated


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
                raise HMError(
                    ErrorCode.JOB_CANCEL_FAILED,
                    f"taskkill failed for pid {pid}: {proc.stderr.strip()}",
                )
        else:
            os.kill(pid, signal.SIGTERM)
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
    if record.pid is not None:
        _kill_pid(record.pid)
    return update_job(job_id, status="cancelled")


def wait_job(
    job_id: str,
    timeout: Optional[float] = None,
    poll: float = 0.5,
) -> JobRecord:
    deadline = None if timeout is None else time.monotonic() + max(0.0, timeout)
    while True:
        record = read_job(job_id)
        if record.status in TERMINAL_STATUSES:
            return record
        if deadline is not None and time.monotonic() >= deadline:
            return record
        sleep_for = max(0.01, poll)
        if deadline is not None:
            sleep_for = min(sleep_for, max(0.0, deadline - time.monotonic()))
        time.sleep(sleep_for)
