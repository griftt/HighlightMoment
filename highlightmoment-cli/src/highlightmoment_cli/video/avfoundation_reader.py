from __future__ import annotations

import math
from pathlib import Path
from typing import Iterator, Optional

import cv2
import numpy as np


class AVFoundationUnavailable(Exception):
    """Raised when PyObjC / AVFoundation cannot decode the video."""


def _load_frameworks():
    try:
        import AVFoundation
        import CoreMedia
        import Foundation
        import Quartz
        import objc
    except Exception as exc:  # noqa: BLE001
        raise AVFoundationUnavailable(f"PyObjC unavailable: {exc}") from exc
    return AVFoundation, CoreMedia, Foundation, Quartz, objc


def _pixel_buffer_to_bgr(image, Quartz) -> Optional[np.ndarray]:
    width = int(Quartz.CVPixelBufferGetWidth(image))
    height = int(Quartz.CVPixelBufferGetHeight(image))
    bytes_per_row = int(Quartz.CVPixelBufferGetBytesPerRow(image))
    if width <= 0 or height <= 0 or bytes_per_row < width * 4:
        return None
    Quartz.CVPixelBufferLockBaseAddress(image, Quartz.kCVPixelBufferLock_ReadOnly)
    try:
        base = Quartz.CVPixelBufferGetBaseAddress(image)
        if base is None:
            return None
        buffer = base.as_buffer(bytes_per_row * height)
        rows = np.frombuffer(buffer, dtype=np.uint8).reshape(height, bytes_per_row)
        bgra = rows[:, : width * 4].reshape(height, width, 4)
        return cv2.cvtColor(bgra, cv2.COLOR_BGRA2BGR)
    finally:
        Quartz.CVPixelBufferUnlockBaseAddress(
            image, Quartz.kCVPixelBufferLock_ReadOnly
        )


def iter_avfoundation_frames(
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
    """Decode frames through AVAssetReader / VideoToolbox via PyObjC.

    The reader asks AVFoundation to output BGRA frames at the target decode
    size directly, so Python never receives 4K frames. Frame orientation is
    applied with the same rules as the OpenCV path.
    """
    AVFoundation, CoreMedia, Foundation, Quartz, objc = _load_frameworks()
    effective_end = min(float(end_time), float(duration))
    if effective_end <= start_time:
        return

    try:
        url = Foundation.NSURL.fileURLWithPath_(str(path))
        asset = AVFoundation.AVURLAsset.alloc().initWithURL_options_(url, None)
        tracks = asset.tracksWithMediaType_(AVFoundation.AVMediaTypeVideo)
        if not tracks:
            raise AVFoundationUnavailable("no video track")
        track = tracks[0]
        reader_result = AVFoundation.AVAssetReader.alloc().initWithAsset_error_(
            asset, None
        )
        if isinstance(reader_result, tuple):
            reader, error = reader_result
        else:
            reader, error = reader_result, None
        if reader is None:
            raise AVFoundationUnavailable(f"cannot create asset reader: {error}")
        settings = {
            Quartz.kCVPixelBufferPixelFormatTypeKey: Quartz.kCVPixelFormatType_32BGRA,
            Quartz.kCVPixelBufferWidthKey: int(decode_w),
            Quartz.kCVPixelBufferHeightKey: int(decode_h),
        }
        output = (
            AVFoundation.AVAssetReaderTrackOutput.alloc()
            .initWithTrack_outputSettings_(track, settings)
        )
        if output is None:
            raise AVFoundationUnavailable("cannot create track output")
        output.setAlwaysCopiesSampleData_(False)
        reader.addOutput_(output)
        start_cm = CoreMedia.CMTimeMakeWithSeconds(float(start_time), 600)
        length_cm = CoreMedia.CMTimeMakeWithSeconds(
            float(max(0.001, effective_end - start_time)), 600
        )
        reader.setTimeRange_(CoreMedia.CMTimeRangeMake(start_cm, length_cm))
        if not reader.startReading():
            raise AVFoundationUnavailable(
                f"AVAssetReader failed to start: {reader.error()}"
            )
    except AVFoundationUnavailable:
        raise
    except Exception as exc:  # noqa: BLE001
        raise AVFoundationUnavailable(str(exc)) from exc

    min_interval = 0.0
    if max_fps is not None and max_fps > 0 and fps > max_fps + 0.5:
        min_interval = 1.0 / max_fps
    last_yielded: Optional[float] = None
    yielded = False
    try:
        while True:
            item: Optional[tuple[float, np.ndarray]] = None
            with objc.autorelease_pool():
                sample_buffer = output.copyNextSampleBuffer()
                if sample_buffer is None:
                    break
                timestamp = float(
                    CoreMedia.CMTimeGetSeconds(
                        CoreMedia.CMSampleBufferGetPresentationTimeStamp(
                            sample_buffer
                        )
                    )
                )
                if not math.isfinite(timestamp):
                    continue
                if timestamp < start_time - 1e-6:
                    continue
                if timestamp > effective_end + 1e-6:
                    break
                if min_interval > 0:
                    if (
                        last_yielded is not None
                        and timestamp - last_yielded < min_interval - 1e-6
                    ):
                        continue
                    last_yielded = timestamp
                image = CoreMedia.CMSampleBufferGetImageBuffer(sample_buffer)
                if image is None:
                    continue
                frame = _pixel_buffer_to_bgr(image, Quartz)
                if frame is None:
                    continue
                effective_rotation = (
                    int(rotation) + (180 if rotate180 else 0)
                ) % 360
                if effective_rotation == 90:
                    frame = cv2.rotate(frame, cv2.ROTATE_90_CLOCKWISE)
                elif effective_rotation == 180:
                    frame = cv2.rotate(frame, cv2.ROTATE_180)
                elif effective_rotation == 270:
                    frame = cv2.rotate(frame, cv2.ROTATE_90_COUNTERCLOCKWISE)
                item = (timestamp, frame)
            if item is not None:
                yielded = True
                yield item
    finally:
        try:
            reader.cancelReading()
        except Exception:  # noqa: BLE001
            pass

    if not yielded:
        status = reader.status()
        error = reader.error()
        failed_status = getattr(
            AVFoundation, "AVAssetReaderStatusFailed", None
        )
        if error is not None or (failed_status is not None and status == failed_status):
            raise AVFoundationUnavailable(
                f"AVAssetReader failed: {error or status}"
            )
