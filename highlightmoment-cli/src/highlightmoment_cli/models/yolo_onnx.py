from __future__ import annotations

from pathlib import Path
from typing import Optional

import numpy as np

from ..config import InferenceConfig
from ..domain import BoundingBox, DetectedObject
from ..errors import ErrorCode, HMError
from ..runtime import resolve_provider

CLASS_NAMES = {0: "basketball", 1: "rim", 2: "person", 3: "hoop"}
INPUT_SIZE = 640


def letterbox(
    frame_bgr: np.ndarray,
    size: int = INPUT_SIZE,
) -> tuple[np.ndarray, float, float, float]:
    import cv2

    h, w = frame_bgr.shape[:2]
    scale = min(size / w, size / h)
    scaled_w, scaled_h = w * scale, h * scale
    new_w = max(1, int(round(scaled_w)))
    new_h = max(1, int(round(scaled_h)))
    resized = cv2.resize(frame_bgr, (new_w, new_h), interpolation=cv2.INTER_LINEAR)
    pad_x = (size - scaled_w) / 2.0
    pad_y = (size - scaled_h) / 2.0
    canvas = np.zeros((size, size, 3), dtype=np.uint8)
    x0 = int(round(pad_x))
    y0 = int(round(pad_y))
    canvas[y0 : y0 + new_h, x0 : x0 + new_w] = resized
    rgb = canvas[:, :, ::-1].astype(np.float32) / 255.0
    blob = np.ascontiguousarray(rgb.transpose(2, 0, 1)[None, ...])
    return blob, scale, pad_x, pad_y


def postprocess(
    output: np.ndarray,
    scale: float,
    pad_x: float,
    pad_y: float,
    orig_w: int,
    orig_h: int,
    config: InferenceConfig,
    label_filter: Optional[set[str]] = None,
) -> list[DetectedObject]:
    rows = output.reshape(-1, output.shape[-1])
    candidates: list[DetectedObject] = []
    allowed = None if label_filter is None else {label.lower() for label in label_filter}
    scaled_w = max(1e-6, orig_w * scale)
    scaled_h = max(1e-6, orig_h * scale)
    for row in rows:
        x1, y1, x2, y2, conf, cls_id = (float(v) for v in row[:6])
        if conf < config.confidence_threshold:
            continue
        label = CLASS_NAMES.get(int(cls_id), f"class_{int(cls_id)}")
        if allowed is not None and label.lower() not in allowed:
            continue
        nx1 = (x1 - pad_x) / scaled_w
        ny1 = (y1 - pad_y) / scaled_h
        nx2 = (x2 - pad_x) / scaled_w
        ny2 = (y2 - pad_y) / scaled_h
        candidates.append(
            DetectedObject(
                label=label,
                confidence=conf,
                bbox=BoundingBox(
                    nx1,
                    ny1,
                    max(0.0, nx2 - nx1),
                    max(0.0, ny2 - ny1),
                ),
            )
        )
    if len(candidates) > config.max_detections:
        candidates = candidates[: config.max_detections]
    candidates.sort(key=lambda obj: obj.confidence, reverse=True)
    selected: list[DetectedObject] = []
    for obj in candidates:
        if any(
            obj.label.lower() == kept.label.lower()
            and obj.bbox.iou(kept.bbox) > config.nms_threshold
            for kept in selected
        ):
            continue
        selected.append(obj)
    return selected


class YoloOnnxInference:
    def __init__(
        self,
        model_path: Path,
        config: InferenceConfig,
        provider: str = "auto",
        logger=None,
        warnings: Optional[list[dict]] = None,
    ) -> None:
        import onnxruntime as ort

        self._config = config
        self._logger = logger
        self._warnings = warnings if warnings is not None else []
        self._model_path = Path(model_path)
        self._input_name = ""
        self._session = None

        available = ort.get_available_providers()
        self._ort = ort
        chosen: list[str] = []

        def warmup(candidate) -> None:
            if logger is not None:
                logger.info(
                    "runtime",
                    "warming up provider",
                    provider=candidate.name,
                    ort=candidate.ort_name,
                )
            providers: list = [(candidate.ort_name, dict(candidate.options))]
            if candidate.ort_name != "CPUExecutionProvider":
                providers.append("CPUExecutionProvider")
            try:
                session = ort.InferenceSession(
                    str(self._model_path), providers=providers
                )
                actual_providers = session.get_providers()
                if (
                    not actual_providers
                    or actual_providers[0] != candidate.ort_name
                ):
                    raise RuntimeError(
                        f"requested {candidate.ort_name}, but session initialized "
                        f"with {actual_providers}"
                    )
                input_name = session.get_inputs()[0].name
                session.run(
                    None,
                    {
                        input_name: np.zeros(
                            (1, 3, INPUT_SIZE, INPUT_SIZE), dtype=np.float32
                        )
                    },
                )
            except Exception as exc:  # noqa: BLE001
                raise HMError(
                    ErrorCode.MODEL_LOAD_FAILED,
                    f"model load failed: {exc}",
                    cause=exc,
                ) from exc
            self._session = session
            self._input_name = input_name
            chosen.append(candidate.name)
            if logger is not None:
                logger.info(
                    "runtime",
                    "provider ready",
                    provider=candidate.name,
                    ort=candidate.ort_name,
                    input=input_name,
                )

        self.provider = resolve_provider(
            provider,
            available,
            warmup,
            warnings=self._warnings,
            logger=logger,
        )
        self._ort_name = chosen[-1]
        if logger is not None:
            logger.info("runtime", "inference ready", provider=self.provider)

    def detect(
        self,
        frame_bgr: np.ndarray,
        label_filter: Optional[set[str]] = None,
    ) -> list[DetectedObject]:
        if self._session is None:
            raise HMError(
                ErrorCode.MODEL_LOAD_FAILED,
                "inference session is not initialized",
            )
        h, w = frame_bgr.shape[:2]
        blob, scale, pad_x, pad_y = letterbox(frame_bgr)
        try:
            outputs = self._session.run(None, {self._input_name: blob})
        except Exception as exc:  # noqa: BLE001
            raise HMError(
                ErrorCode.MODEL_INFERENCE_FAILED,
                f"inference failed: {exc}",
                cause=exc,
            ) from exc
        return postprocess(
            outputs[0], scale, pad_x, pad_y, w, h, self._config, label_filter
        )
