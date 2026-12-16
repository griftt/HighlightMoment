from __future__ import annotations

import platform as _platform
import shutil
import subprocess
import sys
import time
from pathlib import Path
from typing import Optional

import numpy as np

from .models.registry import load_manifest, models_cache_dir, sha256_file
from .runtime import current_platform, resolve_provider


def _nvidia_gpu() -> Optional[str]:
    exe = shutil.which("nvidia-smi")
    if not exe:
        return None
    try:
        proc = subprocess.run(
            [exe, "--query-gpu=name", "--format=csv,noheader"],
            capture_output=True,
            text=True,
            timeout=3,
        )
        if proc.returncode == 0 and proc.stdout.strip():
            return proc.stdout.strip().splitlines()[0]
    except Exception:  # noqa: BLE001
        pass
    return None


def _measure_provider(model_path: Path, available: list[str], plat: str) -> tuple[Optional[str], Optional[float]]:
    import onnxruntime as ort

    timing: dict[str, Optional[float]] = {"ms": None}

    def warmup(candidate) -> None:
        providers: list = [(candidate.ort_name, dict(candidate.options))]
        if candidate.ort_name != "CPUExecutionProvider":
            providers.append("CPUExecutionProvider")
        session = ort.InferenceSession(str(model_path), providers=providers)
        actual = session.get_providers()
        if not actual or actual[0] != candidate.ort_name:
            raise RuntimeError(
                f"requested {candidate.ort_name}, but session initialized with {actual}"
            )
        input_name = session.get_inputs()[0].name
        zeros = np.zeros((1, 3, 640, 640), dtype=np.float32)
        started = time.perf_counter()
        session.run(None, {input_name: zeros})
        timing["ms"] = (time.perf_counter() - started) * 1000.0

    chosen = resolve_provider(
        "auto",
        available,
        warmup,
        platform_name=plat,
    )
    inference_ms = (
        round(timing["ms"], 2) if timing["ms"] is not None else None
    )
    return chosen, inference_ms


def run_doctor(cli_root: Path, json_mode: bool = False) -> tuple[int, dict]:
    checks: list[dict] = []
    warnings: list[dict] = []
    plat = current_platform()

    py_ok = sys.version_info >= (3, 10)
    checks.append(
        {"name": "python", "ok": py_ok, "detail": sys.version.split()[0]}
    )
    checks.append(
        {
            "name": "platform",
            "ok": plat in {"macos", "windows"},
            "detail": f"{plat} / {_platform.machine()}",
        }
    )

    try:
        import imageio_ffmpeg

        ffmpeg = imageio_ffmpeg.get_ffmpeg_exe()
        checks.append(
            {"name": "ffmpeg", "ok": Path(ffmpeg).exists(), "detail": ffmpeg}
        )
    except Exception as exc:  # noqa: BLE001
        checks.append({"name": "ffmpeg", "ok": False, "detail": str(exc)})

    deps_ok = True
    dep_details = []
    for mod in ("onnxruntime", "numpy", "cv2", "imageio_ffmpeg"):
        try:
            imported = __import__(mod)
            dep_details.append(f"{mod}={getattr(imported, '__version__', 'ok')}")
        except Exception as exc:  # noqa: BLE001
            deps_ok = False
            dep_details.append(f"{mod}=MISSING({exc})")
    checks.append(
        {
            "name": "dependencies",
            "ok": deps_ok,
            "detail": ", ".join(dep_details),
        }
    )

    providers_detail = ""
    chosen: Optional[str] = None
    inference_ms: Optional[float] = None
    try:
        import onnxruntime as ort

        available = ort.get_available_providers()
        providers_detail = ",".join(available)
    except Exception as exc:  # noqa: BLE001
        available = []
        providers_detail = f"onnxruntime unavailable: {exc}"
    checks.append(
        {"name": "providers", "ok": bool(available), "detail": providers_detail}
    )

    model_ok = False
    model_detail = "not downloaded"
    model_code = 0
    model_path: Optional[Path] = None
    try:
        entries = load_manifest(cli_root)
        entry = entries[0]
        path = models_cache_dir() / entry.filename
        if path.exists() and sha256_file(path) == entry.sha256:
            model_ok = True
            model_detail = f"{entry.name} sha256 ok"
            model_path = path
        else:
            model_detail = f"{entry.name} missing or checksum mismatch ({path})"
            model_code = 3
    except Exception as exc:  # noqa: BLE001
        model_detail = str(exc)
        model_code = 3
    checks.append({"name": "model", "ok": model_ok, "detail": model_detail})

    if model_ok and model_path is not None and available:
        try:
            chosen, inference_ms = _measure_provider(model_path, available, plat)
        except Exception as exc:  # noqa: BLE001
            warnings.append(
                {
                    "message": f"provider warmup failed: {exc}",
                }
            )

    report = {
        "platform": plat,
        "gpu": _nvidia_gpu(),
        "checks": checks,
        "warnings": warnings,
        "chosenProvider": chosen,
        "inferenceMs": inference_ms,
    }
    ok = all(
        c["ok"]
        for c in checks
        if c["name"] in {"python", "platform", "dependencies", "providers"}
    )
    if not ok:
        return 4, report
    if not model_ok:
        return model_code or 3, report
    return 0, report
