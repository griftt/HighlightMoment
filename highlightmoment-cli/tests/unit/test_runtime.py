import pytest

from highlightmoment_cli.errors import ErrorCode, HMError, WarningCode
from highlightmoment_cli.runtime import provider_chain, resolve_provider


def test_provider_chain_macos():
    macos = provider_chain("macos")
    assert [c.name for c in macos] == ["mps", "coreml", "cpu"]
    assert macos[0].ort_name == "CoreMLExecutionProvider"
    assert macos[0].options == {"MLComputeUnits": "ALL"}
    assert macos[1].ort_name == "CoreMLExecutionProvider"
    assert macos[1].options == {}
    assert macos[2].ort_name == "CPUExecutionProvider"
    assert [c.name for c in provider_chain("windows")] == ["cuda", "dml", "cpu"]


def test_resolve_provider_auto_picks_mps_gpu_on_macos():
    warnings = []
    seen = []
    chosen = resolve_provider(
        "auto",
        available=["CoreMLExecutionProvider", "CPUExecutionProvider"],
        warmup=lambda c: seen.append((c.name, c.options)),
        warnings=warnings,
        platform_name="macos",
    )
    assert chosen == "mps"
    assert seen == [("mps", {"MLComputeUnits": "ALL"})]
    assert warnings == []


def test_resolve_provider_auto_falls_back_and_warns():
    warnings = []

    def warmup(candidate):
        if candidate.name == "mps":
            raise RuntimeError("gpu broken")

    chosen = resolve_provider(
        "auto",
        available=["CoreMLExecutionProvider", "CPUExecutionProvider"],
        warmup=warmup,
        warnings=warnings,
        platform_name="macos",
    )
    assert chosen == "coreml"
    assert warnings[0]["code"] == WarningCode.PROVIDER_FALLBACK.value


def test_resolve_provider_auto_picks_first_available():
    warnings = []
    calls = []
    chosen = resolve_provider(
        "auto",
        available=["CPUExecutionProvider"],
        warmup=lambda c: calls.append(c.ort_name),
        warnings=warnings,
    )
    assert chosen == "cpu"
    assert calls == ["CPUExecutionProvider"]
    assert warnings == []


def test_resolve_provider_forced_missing_raises():
    with pytest.raises(HMError) as exc:
        resolve_provider("cuda", ["CPUExecutionProvider"], lambda c: None, platform_name="windows")
    assert exc.value.code.value == "PROVIDER_UNAVAILABLE"


def test_resolve_provider_all_failed_raises():
    def warmup(candidate):
        raise RuntimeError("boom")

    with pytest.raises(HMError) as exc:
        resolve_provider("auto", ["CPUExecutionProvider"], warmup, platform_name="macos")
    assert exc.value.code.value == "PROVIDER_INIT_FAILED"


def test_resolve_provider_preserves_model_load_failure_auto():
    calls = []

    def warmup(candidate):
        calls.append(candidate.name)
        raise HMError(ErrorCode.MODEL_LOAD_FAILED, "bad model")

    with pytest.raises(HMError) as exc:
        resolve_provider(
            "auto",
            ["CoreMLExecutionProvider", "CPUExecutionProvider"],
            warmup,
            platform_name="macos",
        )
    assert exc.value.code is ErrorCode.MODEL_LOAD_FAILED
    assert calls == ["mps", "coreml", "cpu"]


def test_resolve_provider_auto_falls_back_on_provider_model_load_failure():
    warnings = []
    calls = []

    def warmup(candidate):
        calls.append(candidate.name)
        if candidate.name in {"mps", "coreml"}:
            raise HMError(ErrorCode.MODEL_LOAD_FAILED, "coreml unsupported node")

    chosen = resolve_provider(
        "auto",
        ["CoreMLExecutionProvider", "CPUExecutionProvider"],
        warmup,
        warnings=warnings,
        platform_name="macos",
    )
    assert chosen == "cpu"
    assert calls == ["mps", "coreml", "cpu"]
    assert warnings[0]["code"] == WarningCode.PROVIDER_FALLBACK.value


def test_resolve_provider_preserves_model_load_failure_forced():
    def warmup(candidate):
        raise HMError(ErrorCode.MODEL_LOAD_FAILED, "bad model")

    with pytest.raises(HMError) as exc:
        resolve_provider("cpu", ["CPUExecutionProvider"], warmup)
    assert exc.value.code is ErrorCode.MODEL_LOAD_FAILED
