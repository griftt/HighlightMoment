#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
构建 4 类多角度篮球检测数据集（防“标签不对称互相惩罚”）：
  0: basketball
  1: rim         (纯铁圈，用于进球判定)
  2: person      (合并 player / referee)
  3: hoop        (铁圈 + 篮网，用于任意角度定位与兜底)

数据来源：
  - 底盘数据：~/HighlightMomentData/train/finetune-1213-mix (train=430, val=76)
      保留 GT: 0=basketball, 1=rim, 2=person
      补齐缺失: 3=hoop（基于 GT rim 按 E-BARD 真实 hoop 像素高宽比 1/0.87 向下延伸生成初稿）
  - 开源数据：~/HighlightMomentData/train/external/e-bard-detection/extracted/yolo (train=1440, val=180, test=180)
      保留 GT: 0=basketball, 2=person(player+referee), 3=hoop
      补齐缺失: 1=rim（先用 yolo26s_3cls_mix_20261213.pt 在 GT hoop 上半部匹配；
                       若未检出，则取 GT hoop 顶部比例作为兜底初稿并写入 review 清单）

输出目录：
  ~/HighlightMomentData/train/finetune-4cls-multiangle/
    ├── data.yaml
    ├── images/{train,val}/
    ├── labels/{train,val}/
    ├── review_samples/           (随机抽样画框图，供快速肉眼复核)
    └── fallback_rim_files.txt    (E-BARD 中未直接检出、走了几何兜底的 rim 图片清单)
"""

import argparse
import os
import random
import shutil
import statistics
from collections import Counter
from pathlib import Path
from typing import Dict, List, Optional, Tuple

import cv2

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_BASE_MODEL = REPO_ROOT / "models" / "yolo26s_3cls_mix_20261213.pt"
TRAIN_ROOT = Path.home() / "HighlightMomentData" / "train"
DEFAULT_BASE_DATASET = TRAIN_ROOT / "finetune-1213-mix"
DEFAULT_EBARD_DATASET = (
    TRAIN_ROOT / "external" / "e-bard-detection" / "extracted" / "yolo"
)
DEFAULT_OUT_DATASET = TRAIN_ROOT / "finetune-4cls-multiangle"

CLASS_NAMES = ["basketball", "rim", "person", "hoop"]
CLASS_COLORS = {
    0: (0, 140, 255),   # basketball - orange
    1: (0, 255, 0),     # rim - green
    2: (255, 0, 255),   # person - magenta
    3: (255, 200, 0),   # hoop - cyan/yellow-blue
}

Box = Tuple[int, float, float, float, float]


def clamp_box(cid: int, xc: float, yc: float, w: float, h: float) -> Optional[Box]:
    if w <= 1e-4 or h <= 1e-4:
        return None
    x1 = max(0.0, min(1.0, xc - w / 2.0))
    y1 = max(0.0, min(1.0, yc - h / 2.0))
    x2 = max(0.0, min(1.0, xc + w / 2.0))
    y2 = max(0.0, min(1.0, yc + h / 2.0))
    nw = x2 - x1
    nh = y2 - y1
    if nw <= 1e-4 or nh <= 1e-4:
        return None
    return (cid, (x1 + x2) / 2.0, (y1 + y2) / 2.0, nw, nh)


def read_yolo(lbl_path: Path) -> List[Box]:
    if not lbl_path.exists():
        return []
    boxes: List[Box] = []
    for raw in lbl_path.read_text(encoding="utf-8", errors="ignore").splitlines():
        parts = raw.strip().split()
        if len(parts) < 5:
            continue
        try:
            cid = int(float(parts[0]))
            xc, yc, w, h = map(float, parts[1:5])
        except ValueError:
            continue
        b = clamp_box(cid, xc, yc, w, h)
        if b is not None:
            boxes.append(b)
    return boxes


def write_yolo(lbl_path: Path, boxes: List[Box]) -> None:
    lbl_path.parent.mkdir(parents=True, exist_ok=True)
    with lbl_path.open("w", encoding="utf-8") as f:
        for cid, xc, yc, w, h in boxes:
            f.write(f"{cid} {xc:.6f} {yc:.6f} {w:.6f} {h:.6f}\n")


def derive_hoop_from_rim(
    rim: Box, img_w: int, img_h: int, px_h_over_w: float = 1.15, top_pad_ratio: float = 0.08
) -> Optional[Box]:
    """根据纯铁圈框推导铁圈+篮网框（像素高宽比默认 1.15 ≈ E-BARD 实测 1/0.87）。"""
    _, rx, ry, rw, rh = rim
    px_w = rw * img_w
    px_h = max(rh * img_h * 1.35, px_w * px_h_over_w)
    hh = px_h / img_h
    y1 = (ry - rh / 2.0) - rh * top_pad_ratio
    yc = y1 + hh / 2.0
    return clamp_box(3, rx, yc, rw, hh)


def derive_rim_from_hoop(
    hoop: Box, rim_h_frac: float = 0.38, rim_top_offset_frac: float = 0.02
) -> Optional[Box]:
    """当 E-BARD 的 hoop 内未直接检出 rim 时，取 hoop 顶部区域作为兜底初稿。"""
    _, hx, hy, hw, hh = hoop
    hy1 = hy - hh / 2.0
    rh = hh * rim_h_frac
    ry = hy1 + hh * rim_top_offset_frac + rh / 2.0
    return clamp_box(1, hx, ry, hw, rh)


def draw_preview(img_path: Path, boxes: List[Box], out_path: Path) -> None:
    img = cv2.imread(str(img_path))
    if img is None:
        return
    h, w = img.shape[:2]
    for cid, xc, yc, bw, bh in boxes:
        x1 = int((xc - bw / 2.0) * w)
        y1 = int((yc - bh / 2.0) * h)
        x2 = int((xc + bw / 2.0) * w)
        y2 = int((yc + bh / 2.0) * h)
        color = CLASS_COLORS.get(cid, (255, 255, 255))
        cv2.rectangle(img, (x1, y1), (x2, y2), color, 2)
        if cid in (0, 1, 3):
            cv2.putText(
                img,
                CLASS_NAMES[cid],
                (max(0, x1), max(16, y1 - 4)),
                cv2.FONT_HERSHEY_SIMPLEX,
                0.55,
                color,
                2,
            )
    out_path.parent.mkdir(parents=True, exist_ok=True)
    cv2.imwrite(str(out_path), img)


def process_base_dataset(base_dir: Path, out_dir: Path, preview_dir: Path) -> Dict[str, int]:
    stats = Counter()
    for split in ("train", "val"):
        img_dir = base_dir / "images" / split
        lbl_dir = base_dir / "labels" / split
        imgs = sorted(
            p for p in img_dir.iterdir() if p.is_file() and p.suffix.lower() in {".jpg", ".jpeg", ".png"}
        )
        preview_picks = set(random.Random(42).sample(range(len(imgs)), min(4, len(imgs)))) if split == "train" else set()
        for idx, img_path in enumerate(imgs):
            img = cv2.imread(str(img_path))
            if img is None:
                continue
            ih, iw = img.shape[:2]
            raw_boxes = read_yolo(lbl_dir / f"{img_path.stem}.txt")
            new_boxes: List[Box] = []
            for b in raw_boxes:
                if b[0] in (0, 1, 2):
                    new_boxes.append(b)
                    stats[f"{split}_cls{b[0]}"] += 1
                    if b[0] == 1:
                        hoop_b = derive_hoop_from_rim(b, iw, ih)
                        if hoop_b is not None:
                            new_boxes.append(hoop_b)
                            stats[f"{split}_cls3_derived"] += 1
            dst_stem = f"base_{img_path.stem}"
            shutil.copy2(img_path, out_dir / "images" / split / f"{dst_stem}{img_path.suffix.lower()}")
            write_yolo(out_dir / "labels" / split / f"{dst_stem}.txt", new_boxes)
            stats[f"{split}_imgs"] += 1
            if idx in preview_picks:
                draw_preview(img_path, new_boxes, preview_dir / f"base_{img_path.name}")
    return dict(stats)


def process_ebard_dataset(
    eb_dir: Path,
    out_dir: Path,
    preview_dir: Path,
    model_path: Path,
    device: str,
    rim_conf: float,
    imgsz: int,
    max_train: int,
    max_val: int,
    seed: int,
) -> Tuple[Dict[str, int], List[str]]:
    import torch
    from ultralytics import YOLO

    if device == "auto":
        device = "mps" if torch.backends.mps.is_available() else "cpu"

    print(f"\n📦 加载旧模型辅助补标 E-BARD 铁圈: {model_path} (device={device})")
    model = YOLO(str(model_path))

    # 注意：E-BARD 自带 data.yaml 里 val/test 写反，这里直接按目录名读取
    # train -> train，val -> val（test 可选并入 val）
    splits_cfg = [
        ("train", eb_dir / "train" / "images", eb_dir / "train" / "labels", max_train),
        ("val", eb_dir / "val" / "images", eb_dir / "val" / "labels", max_val),
    ]

    rng = random.Random(seed)
    stats = Counter()
    fallback_files: List[str] = []
    rim_ratios: List[float] = []

    for split, img_dir, lbl_dir, limit in splits_cfg:
        imgs = sorted(
            p for p in img_dir.iterdir() if p.is_file() and p.suffix.lower() in {".jpg", ".jpeg", ".png"}
        )
        if limit > 0 and len(imgs) > limit:
            imgs = sorted(rng.sample(imgs, limit))

        print(f"\n🔍 处理 E-BARD [{split}]: {len(imgs)} 张")
        preview_picks = set(rng.sample(range(len(imgs)), min(6, len(imgs)))) if split == "train" else set()

        for idx, img_path in enumerate(imgs, 1):
            raw_boxes = read_yolo(lbl_dir / f"{img_path.stem}.txt")
            new_boxes: List[Box] = []
            gt_hoops: List[Box] = []
            for cid, xc, yc, w, h in raw_boxes:
                if cid == 0:
                    new_boxes.append((0, xc, yc, w, h))
                    stats[f"{split}_cls0"] += 1
                elif cid == 1:
                    hb = (3, xc, yc, w, h)
                    new_boxes.append(hb)
                    gt_hoops.append(hb)
                    stats[f"{split}_cls3_gt"] += 1
                elif cid in (2, 3):
                    # player + referee -> person
                    new_boxes.append((2, xc, yc, w, h))
                    stats[f"{split}_cls2"] += 1

            # 仅在存在 GT hoop 时运行旧模型找精确 rim
            used_fallback = False
            if gt_hoops:
                res = model.predict(
                    str(img_path),
                    imgsz=imgsz,
                    conf=rim_conf,
                    classes=[1],
                    device=device,
                    verbose=False,
                )[0]
                preds = []
                if res.boxes is not None and len(res.boxes):
                    for xywhn, cf in zip(
                        res.boxes.xywhn.cpu().numpy(),
                        res.boxes.conf.cpu().numpy(),
                    ):
                        preds.append(
                            (
                                float(xywhn[0]),
                                float(xywhn[1]),
                                float(xywhn[2]),
                                float(xywhn[3]),
                                float(cf),
                            )
                        )
                for hb in gt_hoops:
                    _, hx, hy, hw, hh = hb
                    # 约束：rim 中心需落在 GT hoop 水平范围内且处于上半部
                    candidates = [
                        p
                        for p in preds
                        if abs(p[0] - hx) <= hw * 0.65
                        and (hy - hh * 0.65) <= p[1] <= (hy + hh * 0.15)
                    ]
                    if candidates:
                        best = max(candidates, key=lambda x: x[4])
                        rb = clamp_box(1, best[0], best[1], best[2], best[3])
                        if rb is not None:
                            new_boxes.append(rb)
                            stats[f"{split}_rim_model"] += 1
                            rim_ratios.append(best[3] / max(hh, 1e-6))
                    else:
                        fb = derive_rim_from_hoop(hb)
                        if fb is not None:
                            new_boxes.append(fb)
                            stats[f"{split}_rim_fallback"] += 1
                            used_fallback = True

            if used_fallback:
                fallback_files.append(f"{split}/{img_path.name}")

            dst_stem = f"ebard_{img_path.stem}"
            shutil.copy2(img_path, out_dir / "images" / split / f"{dst_stem}{img_path.suffix.lower()}")
            write_yolo(out_dir / "labels" / split / f"{dst_stem}.txt", new_boxes)
            stats[f"{split}_imgs"] += 1

            if (idx - 1) in preview_picks:
                draw_preview(img_path, new_boxes, preview_dir / f"ebard_{'fb_' if used_fallback else 'ok_'}{img_path.name}")

            if idx % 100 == 0 or idx == len(imgs):
                print(
                    f"   [{split}] {idx}/{len(imgs)} | model_rim={stats[f'{split}_rim_model']} "
                    f"| fallback_rim={stats[f'{split}_rim_fallback']}"
                )

    if rim_ratios:
        med_r = statistics.median(rim_ratios)
        print(f"\n📐 实测 E-BARD 检出 rim 高度 / GT hoop 高度 中位数 = {med_r:.3f}")

    return dict(stats), fallback_files


def main() -> None:
    p = argparse.ArgumentParser(description="构建 4 类多角度篮球检测数据集")
    p.add_argument("--base", default=str(DEFAULT_BASE_DATASET), help="底盘数据集目录")
    p.add_argument("--ebard", default=str(DEFAULT_EBARD_DATASET), help="E-BARD yolo 目录")
    p.add_argument("--model", default=str(DEFAULT_BASE_MODEL), help="用于给 E-BARD 补标 rim 的旧权重")
    p.add_argument("--output", default=str(DEFAULT_OUT_DATASET), help="输出目录")
    p.add_argument("--device", default="auto", choices=["auto", "mps", "cpu", "cuda"])
    p.add_argument("--imgsz", type=int, default=640)
    p.add_argument("--rim-conf", type=float, default=0.18, help="在 GT hoop 内匹配 rim 的置信度阈值")
    p.add_argument("--ebard-max-train", type=int, default=800, help="从 E-BARD train 中抽样张数（0=全部 1440）")
    p.add_argument("--ebard-max-val", type=int, default=120, help="从 E-BARD val 中抽样张数（0=全部 180）")
    p.add_argument("--seed", type=int, default=42)
    p.add_argument("--force", action="store_true", help="输出目录已存在时清空重建")
    args = p.parse_args()

    out_dir = Path(args.output).expanduser().resolve()
    if out_dir.exists():
        if not args.force:
            raise SystemExit(f"❌ 输出目录已存在: {out_dir}\n   如需重建请加 --force")
        shutil.rmtree(out_dir)

    for split in ("train", "val"):
        (out_dir / "images" / split).mkdir(parents=True, exist_ok=True)
        (out_dir / "labels" / split).mkdir(parents=True, exist_ok=True)
    preview_dir = out_dir / "review_samples"

    print("Step 1/3: 处理底盘数据 (finetune-1213-mix) -> 补齐 hoop")
    base_stats = process_base_dataset(Path(args.base).expanduser().resolve(), out_dir, preview_dir)
    print("  底盘统计:", base_stats)

    print("\nStep 2/3: 处理 E-BARD -> 合并 person，交叉补标 rim")
    eb_stats, fallback_files = process_ebard_dataset(
        eb_dir=Path(args.ebard).expanduser().resolve(),
        out_dir=out_dir,
        preview_dir=preview_dir,
        model_path=Path(args.model).expanduser().resolve(),
        device=args.device,
        rim_conf=args.rim_conf,
        imgsz=args.imgsz,
        max_train=args.ebard_max_train,
        max_val=args.ebard_max_val,
        seed=args.seed,
    )
    print("  E-BARD 统计:", eb_stats)

    if fallback_files:
        fb_path = out_dir / "fallback_rim_files.txt"
        fb_path.write_text("\n".join(fallback_files) + "\n", encoding="utf-8")
        print(f"\n⚠️ {len(fallback_files)} 张 E-BARD 图片使用了顶部几何兜底 rim，清单见: {fb_path}")

    print("\nStep 3/3: 生成 data.yaml")
    data_yaml = out_dir / "data.yaml"
    data_yaml.write_text(
        f"path: {out_dir}\n"
        f"train: images/train\n"
        f"val: images/val\n"
        f"nc: 4\n"
        f"names:\n"
        f"  0: basketball\n"
        f"  1: rim\n"
        f"  2: person\n"
        f"  3: hoop\n",
        encoding="utf-8",
    )
    print(f"✅ 全部完成！\n   数据集: {out_dir}\n   配置  : {data_yaml}\n   抽检图: {preview_dir}")


if __name__ == "__main__":
    main()
