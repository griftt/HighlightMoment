from __future__ import annotations

import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Iterator, Optional

import cv2
import numpy as np

from ..errors import ErrorCode, HMError


@dataclass(frozen=True)
class VideoMeta:
    path: Path
    duration: float
    fps: float
    width: int
    height: int
    rotation: int = 0
    swaps_axes: bool = False


def _disable_auto_rotation(cap) -> None:
    if hasattr(cv2, "CAP_PROP_ORIENTATION_AUTO"):
        cap.set(cv2.CAP_PROP_ORIENTATION_AUTO, 0)


def _read_rotation(cap) -> int:
    if not hasattr(cv2, "CAP_PROP_ORIENTATION_META"):
        return 0
    raw = float(cap.get(cv2.CAP_PROP_ORIENTATION_META) or 0.0)
    if raw == 0.0:
        return 0
    return int(round(raw / 90.0) * 90) % 360


def probe_video(path: Path) -> VideoMeta:
    path = Path(path)
    if not path.exists():
        raise HMError(ErrorCode.VIDEO_NOT_FOUND, f"video not found: {path}")
    cap = cv2.VideoCapture(str(path))
    try:
        if not cap.isOpened():
            raise HMError(ErrorCode.VIDEO_UNREADABLE, f"cannot open video: {path}")
        _disable_auto_rotation(cap)
        fps = float(cap.get(cv2.CAP_PROP_FPS) or 0.0)
        frame_count = float(cap.get(cv2.CAP_PROP_FRAME_COUNT) or 0.0)
        raw_width = int(cap.get(cv2.CAP_PROP_FRAME_WIDTH) or 0)
        raw_height = int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT) or 0)
        rotation = _read_rotation(cap)
        if fps <= 0 or raw_width <= 0 or raw_height <= 0:
            raise HMError(ErrorCode.VIDEO_UNREADABLE, f"invalid video metadata: {path}")
        duration = frame_count / fps if frame_count > 0 else 0.0
        if duration <= 0:
            try:
                import imageio_ffmpeg

                _frames, seconds = imageio_ffmpeg.count_frames_and_secs(str(path))
                duration = float(seconds or 0.0)
            except Exception:  # noqa: BLE001
                duration = 0.0
        swaps = rotation in (90, 270)
        width, height = (raw_height, raw_width) if swaps else (raw_width, raw_height)
        return VideoMeta(
            path=path,
            duration=duration,
            fps=fps,
            width=width,
            height=height,
            rotation=rotation,
            swaps_axes=swaps,
        )
    finally:
        cap.release()


def apply_orientation(
    frame_bgr: np.ndarray,
    rotation: int,
    rotate180: bool = False,
) -> np.ndarray:
    effective = (int(rotation) + (180 if rotate180 else 0)) % 360
    if effective == 90:
        return cv2.rotate(frame_bgr, cv2.ROTATE_90_CLOCKWISE)
    if effective == 180:
        return cv2.rotate(frame_bgr, cv2.ROTATE_180)
    if effective == 270:
        return cv2.rotate(frame_bgr, cv2.ROTATE_90_COUNTERCLOCKWISE)
    return frame_bgr


class VideoReader:
    def __init__(
        self,
        path: Path,
        start_time: Optional[float] = None,
        end_time: Optional[float] = None,
        rotate180: bool = False,
        max_fps: Optional[float] = None,
        logger=None,
    ) -> None:
        self.path = Path(path)
        self.meta = probe_video(self.path)
        self.logger = logger
        self.start_time = 0.0 if start_time is None else float(start_time)
        self.end_time = self.meta.duration if end_time is None else float(end_time)
        self.rotate180 = rotate180
        self.max_fps = float(max_fps) if max_fps is not None else None
        self.swaps_axes = self.meta.swaps_axes
        if (
            self.start_time < 0
            or self.end_time <= self.start_time
            or self.end_time > self.meta.duration + 1e-3
        ):
            raise HMError(
                ErrorCode.INVALID_TIME_RANGE,
                f"invalid time range: start={self.start_time}, end={self.end_time}, "
                f"duration={self.meta.duration}",
            )

    def _decode_size(self) -> tuple[int, int]:
        raw_w = self.meta.height if self.meta.swaps_axes else self.meta.width
        raw_h = self.meta.width if self.meta.swaps_axes else self.meta.height
        if raw_h > raw_w:
            return 720, 1280
        return 1280, 720

    def _log_decoder(self, backend: str, decode_w: int, decode_h: int) -> None:
        if self.logger is not None:
            self.logger.info(
                "reader",
                "decoder selected",
                backend=backend,
                path=str(self.path),
                size=f"{decode_w}x{decode_h}",
                max_fps=self.max_fps,
            )

    def frames(self) -> Iterator[tuple[float, np.ndarray]]:
        if sys.platform == "darwin":
            decode_w, decode_h = self._decode_size()
            from . import avfoundation_reader

            self._log_decoder("avfoundation", decode_w, decode_h)
            try:
                yield from avfoundation_reader.iter_avfoundation_frames(
                    self.path,
                    start_time=self.start_time,
                    end_time=self.end_time,
                    duration=self.meta.duration,
                    fps=self.meta.fps,
                    rotation=self.meta.rotation,
                    rotate180=self.rotate180,
                    decode_w=decode_w,
                    decode_h=decode_h,
                    max_fps=self.max_fps,
                )
                return
            except avfoundation_reader.AVFoundationUnavailable as exc:
                if self.logger is not None:
                    self.logger.warn(
                        "reader",
                        "decoder fallback",
                        backend="avfoundation",
                        next="ffmpeg",
                        error=str(exc),
                    )

            from .ffmpeg_pipe import FfmpegUnavailable, iter_ffmpeg_frames

            self._log_decoder("ffmpeg", decode_w, decode_h)
            try:
                yield from iter_ffmpeg_frames(
                    self.path,
                    start_time=self.start_time,
                    end_time=self.end_time,
                    duration=self.meta.duration,
                    fps=self.meta.fps,
                    rotation=self.meta.rotation,
                    rotate180=self.rotate180,
                    decode_w=decode_w,
                    decode_h=decode_h,
                    max_fps=self.max_fps,
                )
                return
            except FfmpegUnavailable as exc:
                if self.logger is not None:
                    self.logger.warn(
                        "reader",
                        "decoder fallback",
                        backend="ffmpeg",
                        next="opencv",
                        error=str(exc),
                    )
        decode_w, decode_h = self._decode_size()
        self._log_decoder("opencv", decode_w, decode_h)
        yield from self._opencv_frames()

    def _opencv_frames(self) -> Iterator[tuple[float, np.ndarray]]:
        cap = cv2.VideoCapture(str(self.path))
        try:
            if not cap.isOpened():
                raise HMError(ErrorCode.VIDEO_UNREADABLE, f"cannot open video: {self.path}")
            _disable_auto_rotation(cap)
            if self.start_time > 0:
                cap.set(cv2.CAP_PROP_POS_MSEC, self.start_time * 1000.0)
            fps = self.meta.fps
            decode_w, decode_h = self._decode_size()
            frame_index = 0
            last_yielded: Optional[float] = None
            while True:
                ok, frame = cap.read()
                if not ok:
                    break
                pos_ms = float(cap.get(cv2.CAP_PROP_POS_MSEC) or 0.0)
                if pos_ms > 0 or (frame_index == 0 and self.start_time == 0):
                    timestamp = pos_ms / 1000.0
                else:
                    timestamp = self.start_time + frame_index / fps
                frame_index += 1
                if timestamp < self.start_time - 1e-6:
                    continue
                if timestamp > self.end_time + 1e-6:
                    break
                if self.max_fps is not None and self.max_fps > 0:
                    if (
                        last_yielded is not None
                        and timestamp - last_yielded < 1.0 / self.max_fps - 1e-6
                    ):
                        continue
                    last_yielded = timestamp
                if frame.shape[1] != decode_w or frame.shape[0] != decode_h:
                    frame = cv2.resize(
                        frame, (decode_w, decode_h), interpolation=cv2.INTER_LINEAR
                    )
                frame = apply_orientation(frame, self.meta.rotation, self.rotate180)
                yield timestamp, frame
        finally:
            cap.release()


def read_frame_at(
    path: Path,
    timestamp: float,
    rotate180: bool = False,
) -> Optional[np.ndarray]:
    meta = probe_video(path)
    cap = cv2.VideoCapture(str(path))
    try:
        if not cap.isOpened():
            return None
        _disable_auto_rotation(cap)
        cap.set(cv2.CAP_PROP_POS_MSEC, max(0.0, timestamp) * 1000.0)
        ok, frame = cap.read()
        if not ok:
            return None
        raw_w = meta.height if meta.swaps_axes else meta.width
        raw_h = meta.width if meta.swaps_axes else meta.height
        decode_w, decode_h = (720, 1280) if raw_h > raw_w else (1280, 720)
        if frame.shape[1] != decode_w or frame.shape[0] != decode_h:
            frame = cv2.resize(frame, (decode_w, decode_h), interpolation=cv2.INTER_LINEAR)
        return apply_orientation(frame, meta.rotation, rotate180)
    finally:
        cap.release()
