#!/usr/bin/env python3
"""ClipHoop cross-platform static-graph ONNX export & parity verification tool.

Exports all 5 on-device models required by `cliphoop-core` (Windows DirectML +
Android NNAPI/XNNPACK + macOS CoreML/CPU) with zero dynamic NMS/GatherND/NonZero
operators, records SHA-256 & preprocessing contracts into `cross/models/manifest.json`,
and verifies numerical parity against the existing macOS CoreML `.mlpackage` baselines.

Usage:
  # Export all models (FP32 + FP16) and run full verification
  /opt/anaconda3/envs/ballyolo/bin/python cross/scripts/export_models.py --all --verify

  # Export a single model
  /opt/anaconda3/envs/ballyolo/bin/python cross/scripts/export_models.py --model dinov2_vits14 --verify

  # Verify existing artifacts only
  /opt/anaconda3/envs/ballyolo/bin/python cross/scripts/export_models.py --verify
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import sys
import tempfile
import warnings
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

import numpy as np

# Silence noisy protobuf / TF / torchreid warnings during CLI runs.
warnings.filterwarnings("ignore", category=FutureWarning)
warnings.filterwarnings("ignore", category=UserWarning)

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_OUT_DIR = REPO_ROOT / "cross" / "models" / "artifacts"
DEFAULT_MANIFEST = REPO_ROOT / "cross" / "models" / "manifest.json"
COREML_RESOURCES_DIR = REPO_ROOT / "HighlightMoment" / "Resources"
YOLO26S_PT_DEFAULT = REPO_ROOT / "models" / "yolo26s_4cls_v2_20261222.pt"

MODEL_NAMES = (
    "yolo26s_4cls_v2",
    "dinov2_vits14",
    "osnet_x1_0_msmt17",
    "yolo11n-pose",
    "yolo11n-seg",
)

FORBIDDEN_OPS = frozenset({"NonZero", "NonMaxSuppression", "GatherND", "ScatterND"})

# Exact MSMT17 checkpoint matching HighlightMoment/Resources/osnet_x1_0_msmt17.mlpackage
# (verified cosine > 0.9999 against CoreML CPU_ONLY).
OSNET_MSMT17_GDRIVE_URL = "https://drive.google.com/uc?id=112EMUfBPYeYg70w-syK6V6Mx8-Qb9Q1M"

DEFAULT_SAMPLE_VIDEOS = [
    Path.home() / "HighlightMomentData/clips/TC01_far_front_1080p_0211/clip_10_301s.mp4",
    Path.home() / "IdeaProjects/HighlightMoment/VideoAnalysisSDK/Benchmarks/ShooterGrouping1124/clips/clip_1_6s.mp4",
    Path.home() / "HighlightMomentData/goal-regression/mine-核对/clips/ev01_22.94.mp4",
]

DEFAULT_SEG_IMGSZ = 384
DEFAULT_OPSET = 17


# ---------------------------------------------------------------------------
# Helpers: Hashing, ONNX Graph Inspection, FP16 Conversion
# ---------------------------------------------------------------------------


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def inspect_onnx_graph(path: Path) -> dict[str, Any]:
    import onnx
    import onnxruntime as ort

    model = onnx.load(str(path))
    onnx.checker.check_model(model)

    ops = Counter(n.op_type for n in model.graph.node)
    forbidden = {op: ops[op] for op in sorted(FORBIDDEN_OPS) if ops.get(op, 0) > 0}
    opsets = {o.domain: o.version for o in model.opset_import}

    sess = ort.InferenceSession(str(path), providers=["CPUExecutionProvider"])
    inputs = [
        {"name": i.name, "shape": list(i.shape), "type": i.type}
        for i in sess.get_inputs()
    ]
    outputs = [
        {"name": o.name, "shape": list(o.shape), "type": o.type}
        for o in sess.get_outputs()
    ]

    # Smoke run with zeros to verify static shapes and finite outputs.
    feed = {}
    for inp in sess.get_inputs():
        shape = [int(d) if isinstance(d, int) else 1 for d in inp.shape]
        dtype = np.float16 if inp.type == "tensor(float16)" else np.float32
        feed[inp.name] = np.zeros(shape, dtype=dtype)
    outs = sess.run(None, feed)
    for arr in outs:
        if not np.all(np.isfinite(arr)):
            raise RuntimeError(f"Non-finite output in smoke test for {path.name}")

    return {
        "opset": opsets.get("", opsets.get("ai.onnx", DEFAULT_OPSET)),
        "ir_version": model.ir_version,
        "node_count": len(model.graph.node),
        "forbidden_ops": forbidden,
        "inputs": inputs,
        "outputs": outputs,
        "size_bytes": path.stat().st_size,
        "sha256": sha256_file(path),
    }


def slim_onnx_inplace(path: Path) -> None:
    try:
        import onnx
        import onnxslim

        slimmed = onnxslim.slim(str(path))
        onnx.save(slimmed, str(path))
    except Exception as exc:
        print(f"  [warn] onnxslim skipped for {path.name}: {exc}")


def _toposort_graph(model) -> None:
    """Topologically sort ONNX graph nodes in-place.

    `onnxruntime.transformers.float16.convert_float_to_float16(..., keep_io_types=True)`
    appends `graph_input_cast_*` nodes at the tail of the node list, which fails
    `onnx.checker.check_model` topological-order validation.
    """
    nodes = list(model.graph.node)
    known = {i.name for i in model.graph.input} | {i.name for i in model.graph.initializer}
    producer: dict[str, int] = {}
    for idx, node in enumerate(nodes):
        for out in node.output:
            if out:
                producer[out] = idx

    in_deg = [0] * len(nodes)
    dependents: list[list[int]] = [[] for _ in range(len(nodes))]
    for idx, node in enumerate(nodes):
        seen_deps = set()
        for inp in node.input:
            if not inp or inp in known:
                continue
            src = producer.get(inp)
            if src is not None and src != idx and src not in seen_deps:
                seen_deps.add(src)
                dependents[src].append(idx)
                in_deg[idx] += 1

    ready = [i for i, d in enumerate(in_deg) if d == 0]
    ordered = []
    while ready:
        cur = ready.pop(0)
        ordered.append(nodes[cur])
        for nxt in dependents[cur]:
            in_deg[nxt] -= 1
            if in_deg[nxt] == 0:
                ready.append(nxt)

    if len(ordered) != len(nodes):
        raise RuntimeError("Cycle detected while topologically sorting ONNX graph")

    del model.graph.node[:]
    model.graph.node.extend(ordered)


def convert_to_fp16(
    fp32_path: Path,
    fp16_path: Path,
    extra_op_block_list: list[str] | None = None,
) -> Path:
    import onnx
    from onnxruntime.transformers import float16 as ort_fp16

    model = onnx.load(str(fp32_path))
    block_list = list(ort_fp16.DEFAULT_OP_BLOCK_LIST)
    # Keep sensitive normalization/reduction ops in FP32 to preserve >0.999 cosine
    # parity on ViT/ReID models and avoid FP16 overflow on DirectML/XNNPACK.
    for op in ("LayerNormalization", "ReduceMean", "ReduceL2", "Sqrt", "Pow", "Softmax"):
        if op not in block_list:
            block_list.append(op)
    if extra_op_block_list:
        for op in extra_op_block_list:
            if op not in block_list:
                block_list.append(op)

    model_fp16 = ort_fp16.convert_float_to_float16(
        model,
        keep_io_types=True,
        op_block_list=block_list,
        disable_shape_infer=False,
    )
    _toposort_graph(model_fp16)
    onnx.checker.check_model(model_fp16)
    onnx.save(model_fp16, str(fp16_path))
    return fp16_path


def legacy_torch_onnx_export(
    module,
    dummy,
    out_path: Path,
    input_names: list[str],
    output_names: list[str],
    opset: int = DEFAULT_OPSET,
) -> None:
    import inspect
    import torch

    kwargs: dict[str, Any] = dict(
        export_params=True,
        opset_version=opset,
        do_constant_folding=True,
        input_names=input_names,
        output_names=output_names,
    )
    sig = inspect.signature(torch.onnx.export)
    if "dynamo" in sig.parameters:
        kwargs["dynamo"] = False
    torch.onnx.export(module, dummy, str(out_path), **kwargs)


# ---------------------------------------------------------------------------
# Per-Model Exporters
# ---------------------------------------------------------------------------


def export_yolo26s_4cls_v2(out_dir: Path, pt_path: Path, opset: int = DEFAULT_OPSET) -> Path:
    """Export YOLO26s 4-class detector from .pt using the one-to-many Detect head
    (matching best.mlpackage) with nms=False -> static output [1, 8, 8400].
    """
    import torch
    from ultralytics import YOLO

    if not pt_path.exists():
        raise FileNotFoundError(f"YOLO26s checkpoint not found: {pt_path}")

    yolo = YOLO(str(pt_path))
    names = {int(k): str(v) for k, v in yolo.names.items()}
    expected = {0: "basketball", 1: "rim", 2: "person", 3: "hoop"}
    if names != expected:
        raise RuntimeError(f"Unexpected class names {names}, expected {expected}")

    net = yolo.model
    net.eval()
    net.float()

    head = net.model[-1]
    # Strip unused one2one head BEFORE net.fuse() so Ultralytics 8.4.2 treats the
    # model as end2end=False (matching best.mlpackage's one-to-many Detect head
    # [1, 8, 8400]) and does not discard cv2/cv3 during fuse().
    for attr in ("one2one_cv2", "one2one_cv3"):
        if hasattr(head, attr):
            delattr(head, attr)

    net.fuse()
    head.export = True

    if hasattr(head, "one2many") and hasattr(head, "forward_head"):
        def _one2many_forward(x, _h=head):
            preds = _h.forward_head(x, **_h.one2many)
            return _h._inference(preds)

        head.forward = _one2many_forward

    dummy = torch.zeros(1, 3, 640, 640, dtype=torch.float32)
    with torch.no_grad():
        sample_out = net(dummy)
    if isinstance(sample_out, (list, tuple)):
        sample_out = sample_out[0]
    if tuple(sample_out.shape) != (1, 8, 8400):
        raise RuntimeError(
            f"Unexpected YOLO26s raw output shape {tuple(sample_out.shape)}, expected (1, 8, 8400)"
        )

    dest = out_dir / "yolo26s_4cls_v2_fp32.onnx"
    legacy_torch_onnx_export(
        net,
        dummy,
        dest,
        input_names=["images"],
        output_names=["output0"],
        opset=opset,
    )
    slim_onnx_inplace(dest)
    return dest


def export_dinov2_vits14(out_dir: Path, opset: int = DEFAULT_OPSET) -> Path:
    """Export facebook/dinov2-small with baked ImageNet norm, fixed 224x224 pos
    embeddings, and L2-normalized 768-d [CLS || MeanPatch] output.
    """
    import torch
    import torch.nn as nn
    import torch.nn.functional as F
    from transformers import AutoModel

    class DINOv2ReIDWrapper(nn.Module):
        def __init__(self, backbone: nn.Module):
            super().__init__()
            self.backbone = backbone
            mean = torch.tensor([0.485, 0.456, 0.406], dtype=torch.float32).view(1, 3, 1, 1)
            std = torch.tensor([0.229, 0.224, 0.225], dtype=torch.float32).view(1, 3, 1, 1)
            self.register_buffer("mean", mean)
            self.register_buffer("std", std)

        def forward(self, image: torch.Tensor) -> torch.Tensor:
            x = (image - self.mean) / self.std
            outputs = self.backbone(pixel_values=x, return_dict=False)
            tokens = outputs[0]  # [1, 257, 384]
            cls_token = F.normalize(tokens[:, 0, :], p=2, dim=1)
            patch_mean = F.normalize(tokens[:, 1:, :].mean(dim=1), p=2, dim=1)
            fused = torch.cat([cls_token, patch_mean], dim=1)  # [1, 768]
            return F.normalize(fused, p=2, dim=1)

    def bake_fixed_pos_embeddings(backbone: nn.Module, height: int = 224, width: int = 224) -> None:
        emb = backbone.embeddings
        with torch.no_grad():
            dummy_patches = torch.zeros(
                1, 1 + (height // 14) * (width // 14), backbone.config.hidden_size
            )
            fixed_pos = emb.interpolate_pos_encoding(dummy_patches, height, width).detach().clone()
        emb.position_embeddings = nn.Parameter(fixed_pos, requires_grad=False)

        def _fixed_interpolate(embeddings: torch.Tensor, h: int, w: int) -> torch.Tensor:
            return emb.position_embeddings

        emb.interpolate_pos_encoding = _fixed_interpolate

    model_id = "facebook/dinov2-small"
    try:
        backbone = AutoModel.from_pretrained(
            model_id, local_files_only=True, attn_implementation="eager"
        )
    except Exception:
        backbone = AutoModel.from_pretrained(model_id, attn_implementation="eager")
    backbone.eval()
    bake_fixed_pos_embeddings(backbone, 224, 224)

    wrapper = DINOv2ReIDWrapper(backbone)
    wrapper.eval()

    dummy = torch.rand(1, 3, 224, 224, dtype=torch.float32)
    with torch.no_grad():
        ref = wrapper(dummy)
    if tuple(ref.shape) != (1, 768):
        raise RuntimeError(f"Unexpected DINOv2 output shape {tuple(ref.shape)}")

    dest = out_dir / "dinov2_vits14_fp32.onnx"
    legacy_torch_onnx_export(
        wrapper,
        dummy,
        dest,
        input_names=["image"],
        output_names=["embedding"],
        opset=opset,
    )
    slim_onnx_inplace(dest)
    return dest


def export_osnet_x1_0_msmt17(out_dir: Path, opset: int = DEFAULT_OPSET) -> Path:
    """Export OSNet x1.0 (MSMT17) with baked ImageNet norm and L2-normalized 512-d
    embedding, matching HighlightMoment/Resources/osnet_x1_0_msmt17.mlpackage.
    """
    import gdown
    import torch
    import torch.nn as nn
    import torch.nn.functional as F
    from torchreid.reid.models import build_model
    from torchreid.reid.utils import load_pretrained_weights

    weights_dir = out_dir / "weights"
    weights_dir.mkdir(parents=True, exist_ok=True)
    ckpt_path = weights_dir / "osnet_x1_0_msmt17.pt"
    if not ckpt_path.exists():
        print(f"  Downloading OSNet MSMT17 checkpoint -> {ckpt_path}")
        gdown.download(OSNET_MSMT17_GDRIVE_URL, str(ckpt_path), quiet=False)
    if not ckpt_path.exists() or ckpt_path.stat().st_size < 1_000_000:
        raise RuntimeError(f"Failed to download OSNet MSMT17 checkpoint to {ckpt_path}")

    class OSNetReIDWrapper(nn.Module):
        def __init__(self, backbone: nn.Module):
            super().__init__()
            self.backbone = backbone
            mean = torch.tensor([0.485, 0.456, 0.406], dtype=torch.float32).view(1, 3, 1, 1)
            std = torch.tensor([0.229, 0.224, 0.225], dtype=torch.float32).view(1, 3, 1, 1)
            self.register_buffer("mean", mean)
            self.register_buffer("std", std)

        def forward(self, image: torch.Tensor) -> torch.Tensor:
            x = (image - self.mean) / self.std
            feat = self.backbone(x)
            return F.normalize(feat, p=2, dim=1)

    backbone = build_model("osnet_x1_0", num_classes=1041, pretrained=False)
    load_pretrained_weights(backbone, str(ckpt_path))
    backbone.eval()

    wrapper = OSNetReIDWrapper(backbone)
    wrapper.eval()

    dummy = torch.rand(1, 3, 256, 128, dtype=torch.float32)
    with torch.no_grad():
        ref = wrapper(dummy)
    if tuple(ref.shape) != (1, 512):
        raise RuntimeError(f"Unexpected OSNet output shape {tuple(ref.shape)}")

    dest = out_dir / "osnet_x1_0_msmt17_fp32.onnx"
    legacy_torch_onnx_export(
        wrapper,
        dummy,
        dest,
        input_names=["image"],
        output_names=["embedding"],
        opset=opset,
    )
    slim_onnx_inplace(dest)
    return dest


def _export_ultralytics_pretrained(
    model_filename: str,
    dest: Path,
    weights_dir: Path,
    imgsz: int,
    opset: int = DEFAULT_OPSET,
) -> Path:
    from ultralytics import YOLO

    weights_dir.mkdir(parents=True, exist_ok=True)
    local_pt = weights_dir / model_filename
    cwd_before = Path.cwd()
    try:
        # Run inside weights_dir so Ultralytics downloads .pt there instead of repo root.
        os.chdir(weights_dir)
        model = YOLO(str(local_pt) if local_pt.exists() else model_filename)
        with tempfile.TemporaryDirectory(prefix="cliphoop-yolo-") as tmp:
            tmp_pt = Path(tmp) / model_filename
            src_pt = Path(model.ckpt_path) if getattr(model, "ckpt_path", None) else local_pt
            shutil.copy2(src_pt, tmp_pt)
            tmp_model = YOLO(str(tmp_pt))
            exported = Path(
                tmp_model.export(
                    format="onnx",
                    imgsz=imgsz,
                    nms=False,
                    simplify=True,
                    opset=opset,
                    dynamic=False,
                )
            )
            shutil.copy2(exported, dest)
    finally:
        os.chdir(cwd_before)
    return dest


def export_yolo11n_pose(out_dir: Path, opset: int = DEFAULT_OPSET) -> Path:
    dest = out_dir / "yolo11n_pose_fp32.onnx"
    return _export_ultralytics_pretrained(
        "yolo11n-pose.pt", dest, out_dir / "weights", imgsz=640, opset=opset
    )


def export_yolo11n_seg(
    out_dir: Path, seg_imgsz: int = DEFAULT_SEG_IMGSZ, opset: int = DEFAULT_OPSET
) -> Path:
    dest = out_dir / f"yolo11n_seg_{seg_imgsz}_fp32.onnx"
    return _export_ultralytics_pretrained(
        "yolo11n-seg.pt", dest, out_dir / "weights", imgsz=seg_imgsz, opset=opset
    )


# ---------------------------------------------------------------------------
# Manifest Metadata Definitions
# ---------------------------------------------------------------------------


def model_metadata(name: str, seg_imgsz: int) -> dict[str, Any]:
    if name == "yolo26s_4cls_v2":
        return {
            "role": "goal_detector",
            "source": "models/yolo26s_4cls_v2_20261222.pt",
            "classes": {0: "basketball", 1: "rim", 2: "person", 3: "hoop"},
            "preprocessing": {
                "color_space": "RGB",
                "layout": "NCHW",
                "resize": "letterbox_black_center",
                "input_size": [640, 640],
                "scale": "1/255.0",
                "mean": None,
                "std": None,
            },
            "postprocessing": {
                "format": "yolo_detect_raw",
                "layout": "[1, 4+num_classes, 8400] (cx, cy, w, h in 0..640 + 4 class probs)",
                "nms": "class_aware_nms_in_rust",
                "default_conf": 0.15,
                "default_iou": 0.45,
            },
            "coreml_reference": "HighlightMoment/Resources/best.mlpackage",
            "serial_stage": "stage_1_goal_detection",
        }
    if name == "dinov2_vits14":
        return {
            "role": "player_reid_foundation",
            "source": "facebook/dinov2-small (via DINOv2ReIDWrapper + baked 224x224 pos_emb)",
            "preprocessing": {
                "color_space": "RGB",
                "layout": "NCHW",
                "resize": "stretch",
                "input_size": [224, 224],
                "scale": "1/255.0",
                "mean": [0.485, 0.456, 0.406],
                "std": [0.229, 0.224, 0.225],
                "norm_baked_in_graph": True,
            },
            "postprocessing": {
                "format": "l2_normalized_embedding",
                "dim": 768,
                "composition": "L2([L2(CLS_384) || L2(MeanPatch_384)])",
            },
            "coreml_reference": "HighlightMoment/Resources/dinov2_vits14.mlpackage",
            "serial_stage": "stage_2c_reid_dinov2",
        }
    if name == "osnet_x1_0_msmt17":
        return {
            "role": "player_reid_person",
            "source": f"torchreid osnet_x1_0 MSMT17 ({OSNET_MSMT17_GDRIVE_URL})",
            "preprocessing": {
                "color_space": "RGB",
                "layout": "NCHW",
                "resize": "stretch",
                "input_size": [128, 256],  # [W, H] -> tensor [1, 3, 256, 128]
                "scale": "1/255.0",
                "mean": [0.485, 0.456, 0.406],
                "std": [0.229, 0.224, 0.225],
                "norm_baked_in_graph": True,
                "tta": "horizontal_flip_average_and_l2_normalize",
            },
            "postprocessing": {
                "format": "l2_normalized_embedding",
                "dim": 512,
            },
            "coreml_reference": "HighlightMoment/Resources/osnet_x1_0_msmt17.mlpackage",
            "serial_stage": "stage_2b_reid_osnet",
        }
    if name == "yolo11n-pose":
        return {
            "role": "shooter_pose_estimation",
            "source": "ultralytics/yolo11n-pose.pt (COCO-Pose 17 keypoints)",
            "preprocessing": {
                "color_space": "RGB",
                "layout": "NCHW",
                "resize": "stretch",
                "input_size": [640, 640],
                "scale": "1/255.0",
                "mean": None,
                "std": None,
            },
            "postprocessing": {
                "format": "yolo_pose_raw",
                "layout": "[1, 56, 8400] (cx, cy, w, h, conf + 17*(kx, ky, kconf) in 0..640)",
                "nms": "person_nms_in_rust",
                "default_conf": 0.20,
                "default_iou": 0.45,
            },
            "coreml_reference": "HighlightMoment/Resources/yolo11n-pose.mlpackage",
            "serial_stage": "stage_2a_shooter_pose",
        }
    if name == "yolo11n-seg":
        return {
            "role": "person_instance_segmentation",
            "source": "ultralytics/yolo11n-seg.pt (COCO class 0 = person)",
            "replaces": "Apple Vision VNGeneratePersonInstanceMaskRequest (PersonMaskHelper.swift)",
            "preprocessing": {
                "color_space": "RGB",
                "layout": "NCHW",
                "resize": "letterbox_black_center",
                "input_size": [seg_imgsz, seg_imgsz],
                "scale": "1/255.0",
                "mean": None,
                "std": None,
            },
            "postprocessing": {
                "format": "yolo_seg_raw",
                "layout": f"output0 [1, 116, N] (filter cls==0 person) + output1 [1, 32, {seg_imgsz//4}, {seg_imgsz//4}] proto masks",
                "mask_selection": "selectCenterInstance: minimize hypot(cx-0.5, cy-0.5) - min(0.15, areaRatio*0.35), fill background with RGB(115,115,115)",
                "default_conf": 0.25,
                "default_iou": 0.45,
            },
            "coreml_reference": None,
            "serial_stage": "stage_2a_person_mask",
        }
    raise ValueError(f"Unknown model name: {name}")


# ---------------------------------------------------------------------------
# Verification: Real Frame/Crop Extraction & CoreML Parity
# ---------------------------------------------------------------------------


def letterbox_rgb(frame_rgb: np.ndarray, size: int) -> tuple[np.ndarray, float, int, int]:
    import cv2

    h, w = frame_rgb.shape[:2]
    scale = min(size / w, size / h)
    nw, nh = max(1, round(w * scale)), max(1, round(h * scale))
    resized = cv2.resize(frame_rgb, (nw, nh), interpolation=cv2.INTER_LINEAR)
    canvas = np.zeros((size, size, 3), dtype=np.uint8)
    px = round((size - nw) / 2)
    py = round((size - nh) / 2)
    canvas[py : py + nh, px : px + nw] = resized
    return canvas, scale, px, py


def box_iou_xyxy(a: np.ndarray, b: np.ndarray) -> float:
    x1 = max(float(a[0]), float(b[0]))
    y1 = max(float(a[1]), float(b[1]))
    x2 = min(float(a[2]), float(b[2]))
    y2 = min(float(a[3]), float(b[3]))
    inter = max(0.0, x2 - x1) * max(0.0, y2 - y1)
    area_a = max(0.0, float(a[2] - a[0])) * max(0.0, float(a[3] - a[1]))
    area_b = max(0.0, float(b[2] - b[0])) * max(0.0, float(b[3] - b[1]))
    denom = area_a + area_b - inter
    return inter / denom if denom > 1e-9 else 0.0


def decode_yolo_detect(
    out: np.ndarray, conf_thresh: float = 0.25, iou_thresh: float = 0.45, size: float = 640.0
) -> list[dict[str, Any]]:
    # out: [1, 4+C, N]
    arr = out[0]
    boxes_xywh = arr[:4, :]
    scores = arr[4:, :]
    cls_ids = np.argmax(scores, axis=0)
    confs = np.max(scores, axis=0)
    keep_idx = np.where(confs >= conf_thresh)[0]
    if len(keep_idx) == 0:
        return []
    order = keep_idx[np.argsort(-confs[keep_idx])]
    selected: list[dict[str, Any]] = []
    for idx in order:
        cx, cy, w, h = boxes_xywh[:, idx] / size
        xyxy = np.array([cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2], dtype=np.float32)
        cls_id = int(cls_ids[idx])
        conf = float(confs[idx])
        if any(s["cls"] == cls_id and box_iou_xyxy(xyxy, s["xyxy"]) > iou_thresh for s in selected):
            continue
        selected.append({"cls": cls_id, "conf": conf, "xyxy": xyxy})
    return selected


def decode_yolo_pose(
    out: np.ndarray, conf_thresh: float = 0.20, iou_thresh: float = 0.45, size: float = 640.0
) -> list[dict[str, Any]]:
    # out: [1, 56, 8400]
    arr = out[0]
    confs = arr[4, :]
    keep_idx = np.where(confs >= conf_thresh)[0]
    if len(keep_idx) == 0:
        return []
    order = keep_idx[np.argsort(-confs[keep_idx])]
    selected: list[dict[str, Any]] = []
    for idx in order:
        cx, cy, w, h = arr[:4, idx] / size
        xyxy = np.array([cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2], dtype=np.float32)
        if any(box_iou_xyxy(xyxy, s["xyxy"]) > iou_thresh for s in selected):
            continue
        kpts = arr[5:56, idx].reshape(17, 3).copy()
        kpts[:, 0] /= size
        kpts[:, 1] /= size
        selected.append({"conf": float(confs[idx]), "xyxy": xyxy, "kpts": kpts})
    return selected


def decode_yolo_seg_center_person_mask(
    out0: np.ndarray,
    out1: np.ndarray,
    imgsz: int,
    conf_thresh: float = 0.25,
    iou_thresh: float = 0.45,
) -> tuple[np.ndarray | None, dict[str, Any]]:
    """Decode COCO class 0 (person) instance masks and pick the single centermost
    instance matching PersonMaskHelper.selectCenterInstance.
    """
    arr = out0[0]  # [116, N] -> 4 box + 80 cls + 32 mask coeffs
    protos = out1[0]  # [32, mh, mw]
    person_scores = arr[4, :]  # COCO class 0 = person
    keep_idx = np.where(person_scores >= conf_thresh)[0]
    if len(keep_idx) == 0:
        return None, {"person_instances": 0, "coverage": 0.0, "center_offset": 1.0}

    order = keep_idx[np.argsort(-person_scores[keep_idx])]
    cands = []
    for idx in order:
        cx, cy, w, h = arr[:4, idx] / imgsz
        xyxy = np.array([cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2], dtype=np.float32)
        if any(box_iou_xyxy(xyxy, c["xyxy"]) > iou_thresh for c in cands):
            continue
        cands.append(
            {
                "conf": float(person_scores[idx]),
                "xyxy": np.clip(xyxy, 0.0, 1.0),
                "coeffs": arr[84:116, idx],
            }
        )

    mh, mw = protos.shape[1], protos.shape[2]
    protos_flat = protos.reshape(32, -1)
    best_mask = None
    best_score = float("inf")
    best_stats = {"person_instances": len(cands), "coverage": 0.0, "center_offset": 1.0}

    ys, xs = np.mgrid[0:mh, 0:mw]
    xs_n = (xs + 0.5) / mw
    ys_n = (ys + 0.5) / mh

    for c in cands:
        logits = (c["coeffs"] @ protos_flat).reshape(mh, mw)
        probs = 1.0 / (1.0 + np.exp(-np.clip(logits, -20.0, 20.0)))
        x1, y1, x2, y2 = c["xyxy"]
        in_box = (xs_n >= x1) & (xs_n <= x2) & (ys_n >= y1) & (ys_n <= y2)
        mask = (probs >= 0.5) & in_box
        cnt = int(mask.sum())
        area_ratio = cnt / float(mh * mw)
        if area_ratio < 0.03:
            continue
        cx_m = float(xs_n[mask].mean())
        cy_m = float(ys_n[mask].mean())
        offset = float(np.hypot(cx_m - 0.5, cy_m - 0.5))
        score = offset - min(0.15, area_ratio * 0.35)
        if score < best_score:
            best_score = score
            best_mask = mask
            best_stats = {
                "person_instances": len(cands),
                "coverage": round(area_ratio, 4),
                "center_offset": round(offset, 4),
                "conf": round(c["conf"], 4),
            }

    return best_mask, best_stats


def load_real_test_frames(video_override: Path | None) -> tuple[list[np.ndarray], list[str]]:
    import cv2

    paths: list[Path] = []
    if video_override is not None:
        paths.append(video_override)
    else:
        for p in DEFAULT_SAMPLE_VIDEOS:
            if p.exists():
                paths.append(p)

    frames: list[np.ndarray] = []
    sources: list[str] = []
    for vp in paths:
        cap = cv2.VideoCapture(str(vp))
        if not cap.isOpened():
            continue
        total = int(cap.get(cv2.CAP_PROP_FRAME_COUNT)) or 90
        sample_indices = sorted({max(1, int(total * r)) for r in (0.25, 0.55)})
        for fi in sample_indices:
            cap.set(cv2.CAP_PROP_POS_FRAMES, fi)
            ok, bgr = cap.read()
            if ok and bgr is not None:
                frames.append(bgr[:, :, ::-1].copy())  # RGB
                sources.append(f"{vp.name}#f{fi}")
        cap.release()

    if not frames:
        # Deterministic synthetic fallback for CI environments without local videos.
        rng = np.random.default_rng(20261230)
        frames.append(rng.integers(0, 256, (720, 1280, 3), dtype=np.uint8))
        sources.append("synthetic_720p")
    return frames, sources


def extract_player_crops(
    frames: list[np.ndarray], yolo_onnx: Path | None, max_crops: int = 8
) -> list[np.ndarray]:
    import onnxruntime as ort

    crops: list[np.ndarray] = []
    if yolo_onnx is not None and yolo_onnx.exists():
        sess = ort.InferenceSession(str(yolo_onnx), providers=["CPUExecutionProvider"])
        inp_name = sess.get_inputs()[0].name
        for frame in frames:
            lb, scale, px, py = letterbox_rgb(frame, 640)
            blob = np.ascontiguousarray(lb.astype(np.float32).transpose(2, 0, 1)[None] / 255.0)
            out = sess.run(None, {inp_name: blob})[0]
            dets = decode_yolo_detect(out, conf_thresh=0.40, iou_thresh=0.45)
            h, w = frame.shape[:2]
            for d in dets:
                if d["cls"] != 2:  # person
                    continue
                x1, y1, x2, y2 = d["xyxy"] * 640.0
                ox1 = max(0, int(round((x1 - px) / scale)))
                oy1 = max(0, int(round((y1 - py) / scale)))
                ox2 = min(w, int(round((x2 - px) / scale)))
                oy2 = min(h, int(round((y2 - py) / scale)))
                if (ox2 - ox1) >= 24 and (oy2 - oy1) >= 48:
                    crops.append(frame[oy1:oy2, ox1:ox2].copy())
                if len(crops) >= max_crops:
                    return crops

    if not crops:
        for frame in frames[:2]:
            h, w = frame.shape[:2]
            crops.append(frame[int(h * 0.25) : int(h * 0.85), int(w * 0.35) : int(w * 0.55)].copy())
    return crops


def verify_all(
    out_dir: Path,
    manifest_path: Path,
    seg_imgsz: int,
    video_override: Path | None = None,
) -> dict[str, Any]:
    import cv2
    import onnxruntime as ort
    from PIL import Image

    has_coreml = False
    ct = None
    if sys.platform == "darwin":
        try:
            import coremltools as _ct

            ct = _ct
            has_coreml = True
        except Exception:
            has_coreml = False

    manifest: dict[str, Any] = {}
    if manifest_path.exists():
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))

    onnx_files = sorted(out_dir.glob("*.onnx"))
    if not onnx_files:
        raise SystemExit(f"No .onnx files found in {out_dir}")

    print("\n=== 1. Static ONNX Graph & Operator Verification ===")
    graph_reports: dict[str, dict[str, Any]] = {}
    manifest_sha_map = {
        e["filename"]: e.get("sha256") for e in manifest.get("models", []) if "filename" in e
    }
    for f in onnx_files:
        info = inspect_onnx_graph(f)
        graph_reports[f.name] = info
        if info["forbidden_ops"]:
            raise AssertionError(
                f"FORBIDDEN dynamic ops in {f.name}: {info['forbidden_ops']}"
            )
        expected_sha = manifest_sha_map.get(f.name)
        if expected_sha and expected_sha != info["sha256"]:
            raise AssertionError(
                f"SHA-256 mismatch for {f.name}: disk={info['sha256']} manifest={expected_sha}"
            )
        size_mb = info["size_bytes"] / (1024 * 1024)
        print(
            f"  [PASS] {f.name:34s} | {size_mb:6.2f} MB | opset={info['opset']} "
            f"| nodes={info['node_count']:4d} | forbidden=0 "
            f"| in={info['inputs'][0]['shape']} -> out={[o['shape'] for o in info['outputs']]}"
        )

    print("\n=== 2. Real-Frame / Crop Parity Verification ===")
    frames, sources = load_real_test_frames(video_override)
    yolo_fp32 = out_dir / "yolo26s_4cls_v2_fp32.onnx"
    crops = extract_player_crops(frames, yolo_fp32 if yolo_fp32.exists() else None, max_crops=8)
    print(f"  Loaded {len(frames)} frames ({', '.join(sources)}) and {len(crops)} real player crops.")

    parity: dict[str, Any] = {}

    # --- 2.1 YOLO26s vs best.mlpackage ---
    cm_best_path = COREML_RESOURCES_DIR / "best.mlpackage"
    if has_coreml and cm_best_path.exists():
        cm_best = ct.models.MLModel(str(cm_best_path), compute_units=ct.ComputeUnit.CPU_ONLY)
        cm_frame_dets = []
        lb_frames = []
        for fr in frames:
            lb, _, _, _ = letterbox_rgb(fr, 640)
            lb_frames.append(lb)
            co = cm_best.predict(
                {"image": Image.fromarray(lb), "iouThreshold": 0.45, "confidenceThreshold": 0.25}
            )
            coords = co["coordinates"]
            confs = co["confidence"]
            dets = []
            for i in range(len(coords)):
                cx, cy, bw, bh = coords[i]
                cls_id = int(np.argmax(confs[i]))
                conf = float(confs[i][cls_id])
                if conf < 0.25:
                    continue
                xyxy = np.array(
                    [cx - bw / 2, cy - bh / 2, cx + bw / 2, cy + bh / 2], dtype=np.float32
                )
                dets.append({"cls": cls_id, "conf": conf, "xyxy": xyxy})
            cm_frame_dets.append(dets)

        for prec in ("fp32", "fp16"):
            p = out_dir / f"yolo26s_4cls_v2_{prec}.onnx"
            if not p.exists():
                continue
            sess = ort.InferenceSession(str(p), providers=["CPUExecutionProvider"])
            inp_name = sess.get_inputs()[0].name
            ious, conf_diffs = [], []
            total_ref, total_matched = 0, 0
            for lb, ref_dets in zip(lb_frames, cm_frame_dets):
                blob = np.ascontiguousarray(lb.astype(np.float32).transpose(2, 0, 1)[None] / 255.0)
                out = sess.run(None, {inp_name: blob})[0]
                onnx_dets = decode_yolo_detect(out, conf_thresh=0.25, iou_thresh=0.45)
                used = set()
                for rd in ref_dets:
                    total_ref += 1
                    best_i, best_iou = -1, 0.0
                    for j, od in enumerate(onnx_dets):
                        if j in used or od["cls"] != rd["cls"]:
                            continue
                        v = box_iou_xyxy(rd["xyxy"], od["xyxy"])
                        if v > best_iou:
                            best_iou, best_i = v, j
                    if best_i >= 0 and best_iou >= 0.5:
                        used.add(best_i)
                        total_matched += 1
                        ious.append(best_iou)
                        conf_diffs.append(abs(rd["conf"] - onnx_dets[best_i]["conf"]))
            res = {
                "ref_boxes": total_ref,
                "matched_boxes": total_matched,
                "match_rate": round(total_matched / max(1, total_ref), 4),
                "mean_iou": round(float(np.mean(ious)) if ious else 0.0, 4),
                "min_iou": round(float(np.min(ious)) if ious else 0.0, 4),
                "mean_conf_diff": round(float(np.mean(conf_diffs)) if conf_diffs else 0.0, 4),
            }
            parity[p.name] = res
            print(
                f"  [YOLO26s {prec.upper()}] matched={res['matched_boxes']}/{res['ref_boxes']} "
                f"({res['match_rate']*100:.1f}%) | mean_IoU={res['mean_iou']:.4f} "
                f"| min_IoU={res['min_iou']:.4f} | mean_conf_diff={res['mean_conf_diff']:.4f}"
            )

    # --- 2.2 YOLO11n-Pose vs yolo11n-pose.mlpackage ---
    cm_pose_path = COREML_RESOURCES_DIR / "yolo11n-pose.mlpackage"
    if has_coreml and cm_pose_path.exists():
        cm_pose = ct.models.MLModel(str(cm_pose_path), compute_units=ct.ComputeUnit.CPU_ONLY)
        stretched_frames = [cv2.resize(fr, (640, 640), interpolation=cv2.INTER_LINEAR) for fr in frames]
        cm_pose_dets = []
        for sf in stretched_frames:
            co = cm_pose.predict({"image": Image.fromarray(sf)})
            out_arr = np.array(next(iter(co.values())), dtype=np.float32)
            cm_pose_dets.append(decode_yolo_pose(out_arr, conf_thresh=0.20, iou_thresh=0.45))

        for prec in ("fp32", "fp16"):
            p = out_dir / f"yolo11n_pose_{prec}.onnx"
            if not p.exists():
                continue
            sess = ort.InferenceSession(str(p), providers=["CPUExecutionProvider"])
            inp_name = sess.get_inputs()[0].name
            box_ious, kpt_px_errs = [], []
            total_ref, total_matched = 0, 0
            for sf, ref_dets in zip(stretched_frames, cm_pose_dets):
                blob = np.ascontiguousarray(sf.astype(np.float32).transpose(2, 0, 1)[None] / 255.0)
                out = sess.run(None, {inp_name: blob})[0]
                onnx_dets = decode_yolo_pose(out, conf_thresh=0.20, iou_thresh=0.45)
                used = set()
                for rd in ref_dets:
                    total_ref += 1
                    best_i, best_iou = -1, 0.0
                    for j, od in enumerate(onnx_dets):
                        if j in used:
                            continue
                        v = box_iou_xyxy(rd["xyxy"], od["xyxy"])
                        if v > best_iou:
                            best_iou, best_i = v, j
                    if best_i >= 0 and best_iou >= 0.5:
                        used.add(best_i)
                        total_matched += 1
                        box_ious.append(best_iou)
                        rk = rd["kpts"]
                        ok = onnx_dets[best_i]["kpts"]
                        vis = (rk[:, 2] >= 0.3) & (ok[:, 2] >= 0.3)
                        if np.any(vis):
                            dists = np.linalg.norm((rk[vis, :2] - ok[vis, :2]) * 640.0, axis=1)
                            kpt_px_errs.extend(dists.tolist())
            res = {
                "ref_persons": total_ref,
                "matched_persons": total_matched,
                "mean_box_iou": round(float(np.mean(box_ious)) if box_ious else 0.0, 4),
                "mean_kpt_err_px_640": round(float(np.mean(kpt_px_errs)) if kpt_px_errs else 0.0, 4),
                "max_kpt_err_px_640": round(float(np.max(kpt_px_errs)) if kpt_px_errs else 0.0, 4),
            }
            parity[p.name] = res
            print(
                f"  [YOLO11n-Pose {prec.upper()}] matched={res['matched_persons']}/{res['ref_persons']} "
                f"| mean_box_IoU={res['mean_box_iou']:.4f} "
                f"| mean_kpt_err={res['mean_kpt_err_px_640']:.3f}px (@640)"
            )

    # --- 2.3 OSNet vs osnet_x1_0_msmt17.mlpackage ---
    cm_osnet_path = COREML_RESOURCES_DIR / "osnet_x1_0_msmt17.mlpackage"
    if has_coreml and cm_osnet_path.exists():
        cm_osnet_cpu = ct.models.MLModel(str(cm_osnet_path), compute_units=ct.ComputeUnit.CPU_ONLY)
        cm_osnet_all = ct.models.MLModel(str(cm_osnet_path), compute_units=ct.ComputeUnit.ALL)
        osnet_imgs = [cv2.resize(c, (128, 256), interpolation=cv2.INTER_LINEAR) for c in crops]
        ref_cpu_vecs, ref_all_vecs = [], []
        for img in osnet_imgs:
            v_cpu = np.array(cm_osnet_cpu.predict({"image": Image.fromarray(img)})["embedding"]).reshape(-1).astype(np.float32)
            v_cpu /= max(1e-9, np.linalg.norm(v_cpu))
            ref_cpu_vecs.append(v_cpu)
            v_all = np.array(cm_osnet_all.predict({"image": Image.fromarray(img)})["embedding"]).reshape(-1).astype(np.float32)
            v_all /= max(1e-9, np.linalg.norm(v_all))
            ref_all_vecs.append(v_all)

        for prec in ("fp32", "fp16"):
            p = out_dir / f"osnet_x1_0_msmt17_{prec}.onnx"
            if not p.exists():
                continue
            sess = ort.InferenceSession(str(p), providers=["CPUExecutionProvider"])
            inp_name = sess.get_inputs()[0].name
            cos_cpu, cos_all = [], []
            for img, vc, va in zip(osnet_imgs, ref_cpu_vecs, ref_all_vecs):
                blob = np.ascontiguousarray(img.astype(np.float32).transpose(2, 0, 1)[None] / 255.0)
                v = sess.run(None, {inp_name: blob})[0].reshape(-1).astype(np.float32)
                v /= max(1e-9, np.linalg.norm(v))
                cos_cpu.append(float(np.dot(v, vc)))
                cos_all.append(float(np.dot(v, va)))
            res = {
                "crops": len(osnet_imgs),
                "mean_cosine_vs_coreml_cpu": round(float(np.mean(cos_cpu)), 6),
                "min_cosine_vs_coreml_cpu": round(float(np.min(cos_cpu)), 6),
                "mean_cosine_vs_coreml_ane": round(float(np.mean(cos_all)), 6),
            }
            parity[p.name] = res
            print(
                f"  [OSNet {prec.upper()}] crops={res['crops']} "
                f"| cosine(CPU_ONLY) mean={res['mean_cosine_vs_coreml_cpu']:.6f} "
                f"min={res['min_cosine_vs_coreml_cpu']:.6f} "
                f"| cosine(ANE) mean={res['mean_cosine_vs_coreml_ane']:.6f}"
            )
            if res["min_cosine_vs_coreml_cpu"] < 0.999:
                raise AssertionError(
                    f"OSNet {prec} cosine below 0.999 threshold: {res['min_cosine_vs_coreml_cpu']}"
                )

    # --- 2.4 DINOv2 vs dinov2_vits14.mlpackage ---
    cm_dino_path = COREML_RESOURCES_DIR / "dinov2_vits14.mlpackage"
    if has_coreml and cm_dino_path.exists():
        cm_dino_cpu = ct.models.MLModel(str(cm_dino_path), compute_units=ct.ComputeUnit.CPU_ONLY)
        cm_dino_all = ct.models.MLModel(str(cm_dino_path), compute_units=ct.ComputeUnit.ALL)
        dino_imgs = [cv2.resize(c, (224, 224), interpolation=cv2.INTER_LINEAR) for c in crops]
        ref_cpu_vecs, ref_all_vecs = [], []
        for img in dino_imgs:
            v_cpu = np.array(cm_dino_cpu.predict({"image": Image.fromarray(img)})["embedding"]).reshape(-1).astype(np.float32)
            v_cpu /= max(1e-9, np.linalg.norm(v_cpu))
            ref_cpu_vecs.append(v_cpu)
            v_all = np.array(cm_dino_all.predict({"image": Image.fromarray(img)})["embedding"]).reshape(-1).astype(np.float32)
            v_all /= max(1e-9, np.linalg.norm(v_all))
            ref_all_vecs.append(v_all)

        for prec in ("fp32", "fp16"):
            p = out_dir / f"dinov2_vits14_{prec}.onnx"
            if not p.exists():
                continue
            sess = ort.InferenceSession(str(p), providers=["CPUExecutionProvider"])
            inp_name = sess.get_inputs()[0].name
            cos_cpu, cos_all = [], []
            for img, vc, va in zip(dino_imgs, ref_cpu_vecs, ref_all_vecs):
                blob = np.ascontiguousarray(img.astype(np.float32).transpose(2, 0, 1)[None] / 255.0)
                v = sess.run(None, {inp_name: blob})[0].reshape(-1).astype(np.float32)
                v /= max(1e-9, np.linalg.norm(v))
                cos_cpu.append(float(np.dot(v, vc)))
                cos_all.append(float(np.dot(v, va)))
            res = {
                "crops": len(dino_imgs),
                "mean_cosine_vs_coreml_cpu": round(float(np.mean(cos_cpu)), 6),
                "min_cosine_vs_coreml_cpu": round(float(np.min(cos_cpu)), 6),
                "mean_cosine_vs_coreml_ane": round(float(np.mean(cos_all)), 6),
            }
            parity[p.name] = res
            print(
                f"  [DINOv2 {prec.upper()}] crops={res['crops']} "
                f"| cosine(CPU_ONLY) mean={res['mean_cosine_vs_coreml_cpu']:.6f} "
                f"min={res['min_cosine_vs_coreml_cpu']:.6f} "
                f"| cosine(ANE) mean={res['mean_cosine_vs_coreml_ane']:.6f}"
            )
            if res["min_cosine_vs_coreml_cpu"] < 0.999:
                raise AssertionError(
                    f"DINOv2 {prec} cosine below 0.999 threshold: {res['min_cosine_vs_coreml_cpu']}"
                )

    # --- 2.5 YOLO11n-Seg real player crop center-instance segmentation check ---
    seg_fp32_path = out_dir / f"yolo11n_seg_{seg_imgsz}_fp32.onnx"
    seg_fp16_path = out_dir / f"yolo11n_seg_{seg_imgsz}_fp16.onnx"
    seg_masks_fp32: list[np.ndarray | None] = []
    for prec, p in (("fp32", seg_fp32_path), ("fp16", seg_fp16_path)):
        if not p.exists():
            continue
        sess = ort.InferenceSession(str(p), providers=["CPUExecutionProvider"])
        inp_name = sess.get_inputs()[0].name
        hits, coverages, offsets, mask_ious = 0, [], [], []
        for idx, crop in enumerate(crops):
            lb, _, _, _ = letterbox_rgb(crop, seg_imgsz)
            blob = np.ascontiguousarray(lb.astype(np.float32).transpose(2, 0, 1)[None] / 255.0)
            out0, out1 = sess.run(None, {inp_name: blob})
            mask, st = decode_yolo_seg_center_person_mask(out0, out1, seg_imgsz)
            if prec == "fp32":
                seg_masks_fp32.append(mask)
            if mask is not None:
                hits += 1
                coverages.append(st["coverage"])
                offsets.append(st["center_offset"])
                if prec == "fp16" and idx < len(seg_masks_fp32) and seg_masks_fp32[idx] is not None:
                    inter = np.logical_and(mask, seg_masks_fp32[idx]).sum()
                    union = np.logical_or(mask, seg_masks_fp32[idx]).sum()
                    if union > 0:
                        mask_ious.append(float(inter) / float(union))
        res = {
            "crops": len(crops),
            "center_person_hits": hits,
            "mean_coverage": round(float(np.mean(coverages)) if coverages else 0.0, 4),
            "mean_center_offset": round(float(np.mean(offsets)) if offsets else 0.0, 4),
        }
        if prec == "fp16":
            res["mean_mask_iou_vs_fp32"] = round(float(np.mean(mask_ious)) if mask_ious else 0.0, 4)
        parity[p.name] = res
        extra = f" | mask_IoU_vs_FP32={res['mean_mask_iou_vs_fp32']:.4f}" if prec == "fp16" else ""
        print(
            f"  [YOLO11n-Seg-{seg_imgsz} {prec.upper()}] hits={hits}/{len(crops)} "
            f"| mean_cov={res['mean_coverage']:.4f} | mean_offset={res['mean_center_offset']:.4f}{extra}"
        )

    # --- 3. Bundle size summary ---
    fp32_total = sum(v["size_bytes"] for k, v in graph_reports.items() if k.endswith("_fp32.onnx"))
    fp16_total = sum(v["size_bytes"] for k, v in graph_reports.items() if k.endswith("_fp16.onnx"))
    print("\n=== 3. Total Model Bundle Size Summary ===")
    print(f"  All 5 models FP32 total: {fp32_total / (1024 * 1024):.2f} MB ({fp32_total:,} bytes)")
    print(f"  All 5 models FP16 total: {fp16_total / (1024 * 1024):.2f} MB ({fp16_total:,} bytes)")

    return {
        "graph_reports": graph_reports,
        "parity": parity,
        "fp32_total_bytes": fp32_total,
        "fp16_total_bytes": fp16_total,
        "sample_sources": sources,
    }


# ---------------------------------------------------------------------------
# Manifest Writer & CLI Main
# ---------------------------------------------------------------------------


def build_manifest_entry(
    name: str,
    precision: str,
    onnx_path: Path,
    seg_imgsz: int,
    graph_info: dict[str, Any],
    parity_info: dict[str, Any] | None = None,
) -> dict[str, Any]:
    meta = model_metadata(name, seg_imgsz)
    entry = {
        "name": name,
        "precision": precision,
        "bundled": precision == "fp16",
        "filename": onnx_path.name,
        "role": meta["role"],
        "serial_stage": meta["serial_stage"],
        "source": meta["source"],
        "opset": graph_info["opset"],
        "node_count": graph_info["node_count"],
        "forbidden_ops_count": sum(graph_info["forbidden_ops"].values()),
        "inputs": graph_info["inputs"],
        "outputs": graph_info["outputs"],
        "preprocessing": meta["preprocessing"],
        "postprocessing": meta["postprocessing"],
        "size_bytes": graph_info["size_bytes"],
        "size_mb": round(graph_info["size_bytes"] / (1024 * 1024), 2),
        "sha256": graph_info["sha256"],
    }
    if meta.get("classes"):
        entry["classes"] = meta["classes"]
    if meta.get("replaces"):
        entry["replaces"] = meta["replaces"]
    if meta.get("coreml_reference"):
        entry["coreml_reference"] = meta["coreml_reference"]
    if parity_info is not None:
        entry["verification"] = parity_info
    return entry


def update_manifest(
    manifest_path: Path,
    out_dir: Path,
    seg_imgsz: int,
    verify_report: dict[str, Any] | None = None,
) -> None:
    file_to_model = {
        "yolo26s_4cls_v2_fp32.onnx": ("yolo26s_4cls_v2", "fp32"),
        "yolo26s_4cls_v2_fp16.onnx": ("yolo26s_4cls_v2", "fp16"),
        "dinov2_vits14_fp32.onnx": ("dinov2_vits14", "fp32"),
        "dinov2_vits14_fp16.onnx": ("dinov2_vits14", "fp16"),
        "osnet_x1_0_msmt17_fp32.onnx": ("osnet_x1_0_msmt17", "fp32"),
        "osnet_x1_0_msmt17_fp16.onnx": ("osnet_x1_0_msmt17", "fp16"),
        "yolo11n_pose_fp32.onnx": ("yolo11n-pose", "fp32"),
        "yolo11n_pose_fp16.onnx": ("yolo11n-pose", "fp16"),
        f"yolo11n_seg_{seg_imgsz}_fp32.onnx": ("yolo11n-seg", "fp32"),
        f"yolo11n_seg_{seg_imgsz}_fp16.onnx": ("yolo11n-seg", "fp16"),
    }

    graph_reports = verify_report["graph_reports"] if verify_report else {}
    parity_reports = verify_report["parity"] if verify_report else {}

    entries: list[dict[str, Any]] = []
    for fname, (mname, prec) in file_to_model.items():
        fpath = out_dir / fname
        if not fpath.exists():
            continue
        ginfo = graph_reports.get(fname) or inspect_onnx_graph(fpath)
        pinfo = parity_reports.get(fname)
        entries.append(build_manifest_entry(mname, prec, fpath, seg_imgsz, ginfo, pinfo))

    bundled_entries = [e for e in entries if e["bundled"]]
    fp32_entries = [e for e in entries if e["precision"] == "fp32"]
    manifest_doc = {
        "schema_version": 1,
        "generated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "artifacts_dir": "cross/models/artifacts",
        "forbidden_ops_policy": sorted(FORBIDDEN_OPS),
        "bundle_policy": {
            "default_precision": "fp16",
            "io_tensor_dtype": "float32",
            "bundled_filenames": [e["filename"] for e in bundled_entries],
            "bundled_total_bytes": sum(e["size_bytes"] for e in bundled_entries),
            "bundled_total_mb": round(
                sum(e["size_bytes"] for e in bundled_entries) / (1024 * 1024), 2
            ),
            "fp32_total_bytes": sum(e["size_bytes"] for e in fp32_entries),
            "fp32_total_mb": round(
                sum(e["size_bytes"] for e in fp32_entries) / (1024 * 1024), 2
            ),
            "android_serial_loading_order": [
                "yolo26s_4cls_v2_fp16.onnx",
                "yolo11n_pose_fp16.onnx",
                f"yolo11n_seg_{seg_imgsz}_fp16.onnx",
                "osnet_x1_0_msmt17_fp16.onnx",
                "dinov2_vits14_fp16.onnx",
            ],
        },
        "models": entries,
    }
    manifest_path.parent.mkdir(parents=True, exist_ok=True)
    manifest_path.write_text(
        json.dumps(manifest_doc, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    print(f"\nUpdated manifest -> {manifest_path}")


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Export and verify ClipHoop cross-platform static ONNX models."
    )
    parser.add_argument("--all", action="store_true", help="Export all 5 models.")
    parser.add_argument(
        "--model",
        action="append",
        choices=MODEL_NAMES,
        help="Specific model(s) to export (repeatable).",
    )
    parser.add_argument(
        "--precision",
        choices=("both", "fp32", "fp16"),
        default="both",
        help="Precision variants to produce (default: both).",
    )
    parser.add_argument(
        "--seg-imgsz",
        type=int,
        default=DEFAULT_SEG_IMGSZ,
        help=f"Input size for yolo11n-seg crop segmentation (default: {DEFAULT_SEG_IMGSZ}).",
    )
    parser.add_argument("--opset", type=int, default=DEFAULT_OPSET)
    parser.add_argument("--yolo26s-pt", type=Path, default=YOLO26S_PT_DEFAULT)
    parser.add_argument("--out-dir", type=Path, default=DEFAULT_OUT_DIR)
    parser.add_argument("--manifest", type=Path, default=DEFAULT_MANIFEST)
    parser.add_argument("--verify", action="store_true", help="Run op + CoreML parity verification.")
    parser.add_argument("--video", type=Path, default=None, help="Optional real video for parity test.")
    args = parser.parse_args()

    targets: list[str] = []
    if args.all:
        targets = list(MODEL_NAMES)
    elif args.model:
        targets = list(dict.fromkeys(args.model))

    if not targets and not args.verify:
        parser.error("Specify --all, --model <name>, and/or --verify.")

    args.out_dir.mkdir(parents=True, exist_ok=True)

    for name in targets:
        print(f"\n>>> Exporting [{name}] (opset={args.opset}, precision={args.precision}) ...")
        if name == "yolo26s_4cls_v2":
            fp32_path = export_yolo26s_4cls_v2(args.out_dir, args.yolo26s_pt, opset=args.opset)
        elif name == "dinov2_vits14":
            fp32_path = export_dinov2_vits14(args.out_dir, opset=args.opset)
        elif name == "osnet_x1_0_msmt17":
            fp32_path = export_osnet_x1_0_msmt17(args.out_dir, opset=args.opset)
        elif name == "yolo11n-pose":
            fp32_path = export_yolo11n_pose(args.out_dir, opset=args.opset)
        elif name == "yolo11n-seg":
            fp32_path = export_yolo11n_seg(args.out_dir, seg_imgsz=args.seg_imgsz, opset=args.opset)
        else:
            raise ValueError(f"Unsupported model: {name}")

        print(f"  [OK] FP32 saved: {fp32_path} ({fp32_path.stat().st_size / (1024*1024):.2f} MB)")

        if args.precision in ("both", "fp16"):
            fp16_path = fp32_path.with_name(fp32_path.name.replace("_fp32.onnx", "_fp16.onnx"))
            convert_to_fp16(fp32_path, fp16_path)
            print(f"  [OK] FP16 saved: {fp16_path} ({fp16_path.stat().st_size / (1024*1024):.2f} MB)")
            if args.precision == "fp16":
                fp32_path.unlink(missing_ok=True)

    verify_report = None
    if args.verify:
        verify_report = verify_all(args.out_dir, args.manifest, args.seg_imgsz, args.video)

    if targets or (args.verify and verify_report is not None):
        update_manifest(args.manifest, args.out_dir, args.seg_imgsz, verify_report)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
