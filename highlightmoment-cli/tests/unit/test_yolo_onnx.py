import numpy as np
import pytest

from highlightmoment_cli.config import InferenceConfig
from highlightmoment_cli.models.yolo_onnx import (
    CLASS_NAMES,
    letterbox,
    postprocess,
)


def test_letterbox_metadata():
    frame = np.zeros((720, 1280, 3), dtype=np.uint8)
    blob, scale, pad_x, pad_y = letterbox(frame, 640)
    assert blob.shape == (1, 3, 640, 640)
    assert blob.dtype == np.float32
    assert scale == pytest.approx(0.5)
    assert pad_x == pytest.approx(0.0)
    assert pad_y == pytest.approx((640 - 360) / 2)


def test_postprocess_maps_boxes_to_normalized_coords_and_filters():
    # 原图 1280x720 -> scale 0.5, pad_y 140
    scale, pad_x, pad_y = 0.5, 0.0, 140.0
    output = np.zeros((1, 300, 6), dtype=np.float32)
    # 球：原图中心 (640, 360) 归一化 (0.5, 0.5) -> letterbox 输入中心 (320, 320)
    output[0, 0] = [260, 260, 380, 380, 0.9, 0]
    # 篮筐：低置信度应被过滤
    output[0, 1] = [260, 260, 380, 380, 0.05, 1]
    objs = postprocess(
        output,
        scale=scale,
        pad_x=pad_x,
        pad_y=pad_y,
        orig_w=1280,
        orig_h=720,
        config=InferenceConfig(),
        label_filter={"ball", "basketball"},
    )
    assert len(objs) == 1
    obj = objs[0]
    assert obj.label == "basketball"
    assert obj.confidence == pytest.approx(0.9)
    assert obj.bbox.center_x == pytest.approx(0.5, abs=1e-3)
    assert obj.bbox.center_y == pytest.approx(0.5, abs=1e-3)
    assert CLASS_NAMES == {0: "basketball", 1: "rim", 2: "person", 3: "hoop"}


def test_postprocess_applies_per_class_nms():
    scale, pad_x, pad_y = 1.0, 0.0, 0.0
    output = np.zeros((1, 300, 6), dtype=np.float32)
    output[0, 0] = [100, 100, 200, 200, 0.9, 0]
    output[0, 1] = [105, 105, 205, 205, 0.8, 0]
    output[0, 2] = [100, 100, 200, 200, 0.7, 1]
    objs = postprocess(
        output, scale, pad_x, pad_y, 640, 640,
        InferenceConfig(), label_filter=None,
    )
    assert len(objs) == 2
    assert {o.label for o in objs} == {"basketball", "rim"}
