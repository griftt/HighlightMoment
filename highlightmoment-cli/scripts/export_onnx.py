#!/usr/bin/env python3
"""把训练好的 YOLO .pt 导出为 CLI 使用的 ONNX 模型。

用法:
  python scripts/export_onnx.py --pt ../models/yolo26s_4cls_v2_20261222.pt
"""
from __future__ import annotations

import argparse
import hashlib
import json
import shutil
import tempfile
from pathlib import Path

import numpy as np

EXPECTED_CLASS_NAMES_3CLS = {0: "basketball", 1: "rim", 2: "person"}
EXPECTED_CLASS_NAMES_4CLS = {0: "basketball", 1: "rim", 2: "person", 3: "hoop"}
SUPPORTED_CLASS_NAMES = (EXPECTED_CLASS_NAMES_4CLS, EXPECTED_CLASS_NAMES_3CLS)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--pt", required=True, help="训练权重 .pt 路径")
    parser.add_argument("--out-dir", default=str(Path(__file__).resolve().parent.parent / "models"))
    parser.add_argument("--imgsz", type=int, default=640)
    parser.add_argument("--url", default="")
    args = parser.parse_args()

    from ultralytics import YOLO

    pt = Path(args.pt).resolve()
    if not pt.exists():
        raise SystemExit(f"pt not found: {pt}")
    model = YOLO(str(pt))
    names = {int(k): str(v) for k, v in model.names.items()}
    if names not in SUPPORTED_CLASS_NAMES:
        raise SystemExit(
            f"unexpected class names/order: {names} (expected {EXPECTED_CLASS_NAMES_4CLS} or {EXPECTED_CLASS_NAMES_3CLS})"
        )
    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    dest = out_dir / f"{pt.stem}.onnx"
    with tempfile.TemporaryDirectory(prefix="hm-export-") as tmp:
        # ultralytics writes the ONNX next to the .pt; export from a copy so the
        # source models/ directory is never modified.
        tmp_pt = Path(tmp) / pt.name
        shutil.copy2(pt, tmp_pt)
        tmp_model = YOLO(str(tmp_pt))
        # nms=False: the CLI runs its own NMS in postprocess. Baking ONNX NMS
        # introduces dynamic GatherND ops that the CoreML EP cannot execute on
        # frames with zero detections, which would force macOS to fall back to CPU.
        exported = Path(
            tmp_model.export(
                format="onnx",
                imgsz=args.imgsz,
                nms=False,
                simplify=True,
                opset=12,
                dynamic=False,
            )
        )
        shutil.copy2(exported, dest)

    import onnxruntime as ort
    session = ort.InferenceSession(str(dest), providers=["CPUExecutionProvider"])
    out_shape = session.get_outputs()[0].shape
    if len(out_shape) != 3 or out_shape[-1] != 6:
        raise SystemExit(f"unexpected ONNX output shape: {out_shape} (expected [1, N, 6])")
    session.run(None, {session.get_inputs()[0].name: np.zeros((1, 3, args.imgsz, args.imgsz), dtype=np.float32)})

    sha = hashlib.sha256(dest.read_bytes()).hexdigest()
    manifest_path = out_dir / "manifest.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8")) if manifest_path.exists() else {"models": []}
    entry = {
        "name": pt.stem,
        "filename": dest.name,
        "sha256": sha,
        "url": args.url or f"https://github.com/griftt/HighlightMoment/releases/download/models-v1/{dest.name}",
        "size_bytes": dest.stat().st_size,
    }
    manifest["models"] = [entry] + [m for m in manifest["models"] if m["name"] != entry["name"]]
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(entry, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
