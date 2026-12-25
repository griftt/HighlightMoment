from __future__ import annotations

import os
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Optional

from .errors import ErrorCode, HMError, WarningCode


def current_platform() -> str:
    if sys.platform == "darwin":
        return "macos"
    if sys.platform.startswith("win"):
        return "windows"
    return "other"


def cache_dir() -> Path:
    plat = current_platform()
    if plat == "macos":
        return Path.home() / "Library" / "Caches" / "highlightmoment"
    if plat == "windows":
        base = os.environ.get("LOCALAPPDATA")
        return (
            Path(base) if base else Path.home() / "AppData" / "Local"
        ) / "highlightmoment"
    return Path.home() / ".cache" / "highlightmoment"


def models_cache_dir() -> Path:
    return cache_dir() / "models"


def jobs_dir() -> Path:
    return cache_dir() / "jobs"


@dataclass(frozen=True)
class ProviderCandidate:
    name: str
    ort_name: str
    options: dict[str, str] = field(default_factory=dict)


def provider_chain(platform_name: Optional[str] = None) -> list[ProviderCandidate]:
    plat = platform_name or current_platform()
    if plat == "macos":
        return [
            ProviderCandidate(
                "mps",
                "CoreMLExecutionProvider",
                {"MLComputeUnits": "ALL"},
            ),
            ProviderCandidate("coreml", "CoreMLExecutionProvider"),
            ProviderCandidate("cpu", "CPUExecutionProvider"),
        ]
    if plat == "windows":
        return [
            ProviderCandidate("cuda", "CUDAExecutionProvider"),
            ProviderCandidate("dml", "DmlExecutionProvider"),
            ProviderCandidate("cpu", "CPUExecutionProvider"),
        ]
    return [ProviderCandidate("cpu", "CPUExecutionProvider")]


def resolve_provider(
    requested: str,
    available: list[str],
    warmup: Callable[[ProviderCandidate], None],
    warnings: Optional[list[dict]] = None,
    logger=None,
    platform_name: Optional[str] = None,
) -> str:
    plat = platform_name or current_platform()
    chain = provider_chain(plat)
    available_set = set(available)

    if requested != "auto":
        matches = [item for item in chain if item.name == requested]
        if not matches:
            raise HMError(
                ErrorCode.PROVIDER_UNAVAILABLE,
                f"unknown provider: {requested}",
            )
        candidate = matches[0]
        if candidate.ort_name not in available_set:
            raise HMError(
                ErrorCode.PROVIDER_UNAVAILABLE,
                f"provider {candidate.name} is not available "
                f"(installed: {sorted(available_set)})",
            )
        try:
            warmup(candidate)
        except HMError as exc:
            if exc.code is ErrorCode.MODEL_LOAD_FAILED:
                raise
            raise HMError(
                ErrorCode.PROVIDER_INIT_FAILED,
                f"provider {candidate.name} warmup failed: {exc}",
                cause=exc,
            ) from exc
        except Exception as exc:  # noqa: BLE001
            raise HMError(
                ErrorCode.PROVIDER_INIT_FAILED,
                f"provider {candidate.name} warmup failed: {exc}",
                cause=exc,
            ) from exc
        return candidate.name

    errors: list[str] = []
    attempted = 0
    model_load_failures = 0
    last_model_load_error: Optional[HMError] = None
    for candidate in chain:
        if candidate.ort_name not in available_set:
            continue
        attempted += 1
        try:
            warmup(candidate)
        except HMError as exc:
            if exc.code is ErrorCode.MODEL_LOAD_FAILED:
                # 某些 provider（如 macOS CoreML EP）在运行不支持的算子图时
                # 也会包装成 MODEL_LOAD_FAILED；auto 模式继续尝试下一后端，
                # 只有全部后端都加载失败才按模型加载失败上报。
                model_load_failures += 1
                last_model_load_error = exc
            errors.append(f"{candidate.name}: {exc}")
            continue
        except Exception as exc:  # noqa: BLE001
            errors.append(f"{candidate.name}: {exc}")
            continue
        if errors:
            msg = f"provider fallback to {candidate.name}"
            if logger is not None:
                logger.warn("runtime", msg)
            if warnings is not None:
                warnings.append(
                    {
                        "code": WarningCode.PROVIDER_FALLBACK.value,
                        "message": msg,
                        "detail": "; ".join(errors),
                    }
                )
        return candidate.name
    if attempted > 0 and model_load_failures == attempted and last_model_load_error is not None:
        raise last_model_load_error
    raise HMError(
        ErrorCode.PROVIDER_INIT_FAILED,
        "all available providers failed warmup: " + "; ".join(errors or ["none available"]),
    )
