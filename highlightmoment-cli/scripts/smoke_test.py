#!/usr/bin/env python3
"""Cross-platform end-to-end smoke test for highlightmoment-cli."""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import tempfile
from pathlib import Path

import cv2
import numpy as np

ROOT = Path(__file__).resolve().parents[1]


def _make_video(path: Path, frames: int = 20, fps: float = 10.0) -> None:
    width, height = 160, 90
    writer = cv2.VideoWriter(
        str(path),
        cv2.VideoWriter_fourcc(*"mp4v"),
        fps,
        (width, height),
    )
    if not writer.isOpened():
        raise RuntimeError(f"cannot open video writer for {path}")
    try:
        for index in range(frames):
            frame = np.full(
                (height, width, 3), (index * 10) % 255, dtype=np.uint8
            )
            frame[:, : width // 2, 1] = 200
            writer.write(frame)
    finally:
        writer.release()


def _run(args: list[str]) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run(
        [sys.executable, str(ROOT / "hm.py"), *args],
        cwd=ROOT,
        capture_output=True,
        text=True,
        encoding="utf-8",
    )
    if proc.returncode != 0:
        print(f"command failed ({proc.returncode}): {' '.join(args)}")
        print(proc.stdout)
        print(proc.stderr, file=sys.stderr)
        raise SystemExit(proc.returncode)
    return proc


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--no-job",
        action="store_true",
        help="skip the background job smoke test",
    )
    args = parser.parse_args(argv)

    with tempfile.TemporaryDirectory(prefix="hm-smoke-") as temp_dir:
        tmp = Path(temp_dir)
        video = tmp / "smoke.mp4"
        _make_video(video)

        out_dir = tmp / "analyze"
        proc = _run(
            [
                "analyze",
                str(video),
                "--out",
                str(out_dir),
                "--no-clip",
                "--no-thumbs",
                "--provider",
                "cpu",
                "--json",
            ]
        )
        result = json.loads(proc.stdout)
        assert result["summary"]["goals"] == 0, result
        assert result["events"] == [], result
        calibration_warnings = [
            item
            for item in result["warnings"]
            if item.get("code") == "CALIBRATION_LOW_CONFIDENCE"
        ]
        assert len(calibration_warnings) == 1, result["warnings"]
        assert Path(calibration_warnings[0]["frame"]).is_file()
        assert (out_dir / "result.json").is_file()
        print(f"foreground analyze ok ({result['summary']['elapsedSec']}s)")

        manual_out = tmp / "manual"
        proc = _run(
            [
                "analyze",
                str(video),
                "--out",
                str(manual_out),
                "--no-clip",
                "--no-thumbs",
                "--provider",
                "cpu",
                "--rim-box",
                "0.40,0.10,0.20,0.10",
                "--json",
            ]
        )
        manual = json.loads(proc.stdout)
        assert manual["summary"]["goals"] == 0, manual
        assert manual["warnings"] == [], manual["warnings"]
        assert abs(manual["config"]["rimBox"]["x"] - 0.40) < 1e-6, manual
        print("manual rim box analyze ok")

        frame_out = tmp / "frame"
        proc = _run(
            [
                "frame",
                str(video),
                "--out",
                str(frame_out),
                "--time",
                "0.5",
                "--rim-box",
                "0.40,0.10,0.20,0.10",
                "--json",
            ]
        )
        frame = json.loads(proc.stdout)
        assert frame["width"] == 1280 and frame["height"] == 720, frame
        assert Path(frame["frame"]).is_file()
        assert Path(frame["grid"]).is_file()
        assert Path(frame["marked"]).is_file()
        print("reference frame extraction ok")

        events_path = tmp / "events.json"
        events_path.write_text(
            json.dumps({"events": [{"index": 1, "timestamp": 1.0}]}),
            encoding="utf-8",
        )
        clips_dir = tmp / "clips"
        proc = _run(
            [
                "clip",
                str(video),
                "--events",
                str(events_path),
                "--out",
                str(clips_dir),
                "--lead",
                "0.5",
                "--trail",
                "0.5",
                "--json",
            ]
        )
        clips = json.loads(proc.stdout)["clips"]
        assert len(clips) == 1 and clips[0]["ok"], clips
        assert Path(clips[0]["path"]).is_file()
        print("clip export ok")

        if not args.no_job:
            job_out = tmp / "job"
            proc = _run(
                [
                    "analyze",
                    str(video),
                    "--out",
                    str(job_out),
                    "--no-clip",
                    "--no-thumbs",
                    "--provider",
                    "cpu",
                    "--job",
                    "--json",
                ]
            )
            job = json.loads(proc.stdout)
            proc = _run(["wait", job["jobId"], "--timeout", "120", "--json"])
            job_result = json.loads(proc.stdout)
            assert job_result["summary"]["goals"] == 0, job_result
            assert (job_out / "result.json").is_file()
            print(f"background job ok ({job['jobId']})")

    print("smoke test passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
