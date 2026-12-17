from __future__ import annotations

import re
import subprocess
import threading
from collections import deque
from pathlib import Path
from typing import Iterator, Optional

import numpy as np

from .clipper import ffmpeg_path

_SHOWINFO_RE = re.compile(
    r"Parsed_showinfo.*\bn:\s*\d+.*\bpts_time:\s*(-?[0-9]+(?:\.[0-9]+)?)"
)
_FRAME_READ_TIMEOUT_SECONDS = 5.0


class FfmpegUnavailable(Exception):
    """Raised when the ffmpeg pipe cannot be started or yields no frames."""


class _PtsStream:
    def __init__(self, stream) -> None:
        self._stream = stream
        self._pts: deque[float] = deque()
        self._condition = threading.Condition()
        self._done = False
        self._thread = threading.Thread(target=self._run, daemon=True)
        self._thread.start()

    def _run(self) -> None:
        try:
            for raw in iter(self._stream.readline, b""):
                line = raw.decode("utf-8", "replace")
                match = _SHOWINFO_RE.search(line)
                if match:
                    with self._condition:
                        self._pts.append(float(match.group(1)))
                        self._condition.notify_all()
        finally:
            with self._condition:
                self._done = True
                self._condition.notify_all()

    def next(self) -> Optional[float]:
        with self._condition:
            while not self._pts and not self._done:
                self._condition.wait(timeout=_FRAME_READ_TIMEOUT_SECONDS)
            if self._pts:
                return self._pts.popleft()
            return None

    def join(self) -> None:
        self._thread.join(timeout=5.0)


def _read_exact(stream, size: int) -> Optional[bytes]:
    first = stream.read(size)
    if not first:
        return None
    if len(first) == size:
        return first
    parts = [first]
    total = len(first)
    while total < size:
        chunk = stream.read(size - total)
        if not chunk:
            return None
        parts.append(chunk)
        total += len(chunk)
    return b"".join(parts)


def _rotation_filters(rotation: int, rotate180: bool) -> list[str]:
    effective = (int(rotation) + (180 if rotate180 else 0)) % 360
    if effective == 90:
        return ["transpose=1"]
    if effective == 180:
        return ["hflip", "vflip"]
    if effective == 270:
        return ["transpose=2"]
    return []


def iter_ffmpeg_frames(
    path: Path,
    *,
    start_time: float,
    end_time: float,
    duration: float,
    fps: float,
    rotation: int,
    rotate180: bool,
    decode_w: int,
    decode_h: int,
    max_fps: Optional[float] = None,
) -> Iterator[tuple[float, np.ndarray]]:
    """Decode frames through ffmpeg VideoToolbox on macOS.

    Frames are scaled and oriented in ffmpeg so Python never handles full
    resolution 4K frames. PTS values are read from showinfo so timestamps stay
    aligned with the source video.
    """
    try:
        exe = ffmpeg_path()
    except Exception as exc:  # noqa: BLE001
        raise FfmpegUnavailable(str(exc)) from exc

    filters = [f"scale={decode_w}:{decode_h}"]
    filters.extend(_rotation_filters(rotation, rotate180))
    if max_fps is not None and max_fps > 0 and fps > max_fps + 0.5:
        filters.append(f"fps={max_fps:g}")
    filters.append("showinfo")

    cmd = [
        exe,
        "-hide_banner",
        "-loglevel",
        "info",
        "-nostdin",
        "-noautorotate",
        "-hwaccel",
        "videotoolbox",
    ]
    if start_time > 0:
        cmd += ["-ss", f"{start_time:.6f}"]
    cmd += ["-i", str(path)]
    if end_time < duration - 1e-3:
        clip_len = max(0.001, end_time - start_time) + max(
            0.05, 1.0 / max(fps, 1.0)
        )
        cmd += ["-t", f"{clip_len:.6f}"]
    cmd += [
        "-vf",
        ",".join(filters),
        "-f",
        "rawvideo",
        "-pix_fmt",
        "bgr24",
        "pipe:1",
    ]

    try:
        proc = subprocess.Popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            bufsize=0,
        )
    except OSError as exc:
        raise FfmpegUnavailable(str(exc)) from exc

    effective_rotation = (int(rotation) + (180 if rotate180 else 0)) % 360
    if effective_rotation in (90, 270):
        out_h, out_w = decode_w, decode_h
    else:
        out_h, out_w = decode_h, decode_w
    frame_bytes = out_h * out_w * 3

    pts_stream = _PtsStream(proc.stderr)
    yielded = False
    stopped_by_range = False
    try:
        while True:
            buf = _read_exact(proc.stdout, frame_bytes)
            if buf is None:
                break
            pts = pts_stream.next()
            if pts is None:
                break
            timestamp = start_time + pts
            if timestamp < start_time - 1e-6:
                continue
            if timestamp > end_time + 1e-6:
                stopped_by_range = True
                break
            yielded = True
            frame = np.frombuffer(buf, dtype=np.uint8).reshape(out_h, out_w, 3)
            yield timestamp, frame
    finally:
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=3.0)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=3.0)
        pts_stream.join()
        proc.stdout.close()
        proc.stderr.close()

    if (
        not yielded
        and not stopped_by_range
        and proc.returncode not in (0, None)
    ):
        raise FfmpegUnavailable(f"ffmpeg exited with {proc.returncode}")
