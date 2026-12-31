#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
构建 4 类多尺度/多角度篮球检测数据集 v2 (~/HighlightMomentData/train/finetune-4cls-v2)：
  0: basketball
  1: rim         (纯铁圈)
  2: person      (player / referee)
  3: hoop        (铁圈 + 篮网)

数据来源（Download.mp4 与 抖音篮球视频.mp4 严格不进入训练）：
  1. 底盘：~/HighlightMomentData/train/finetune-1213-mix              (430 train / 76 val)   [GT: 0,1,2 -> 推导 3]
  2. 开源：E-BARD-detection (全量)                       (1440 train / 180 val) [GT: 0,2,3 -> 推导 1]
  3. 开源：coco-20260416 (1080p 全量)                    (464 train / 96 val)   [GT: 0,1,2 -> 推导 3]
  4. 开源：coco-2025-04-02 (1080p 全量)                  (1140 train / 32 val)  [GT: 0,2,3 -> 推导 1]
  5. 开源：coco-player-detection (精选, 恢复 16:9 比例)   (600 train / 100 val)  [GT: 0,1,2 -> 推导 3]
  6. 增强：自动围绕 GT rim/hoop 做多尺度放大/贴边裁剪     (~800 train)           [专治 Download 特写 & ROI 放大]

注：对 2 个数据集（player-detection）原始为 576x576 压扁图，写入时恢复为 1024x576 (16:9)，
    归一化 YOLO 坐标保持不变。
"""

import argparse
import json
import random
import shutil
import statistics
from collections import Counter
from pathlib import Path
from typing import Dict, List, Optional, Tuple

import cv2

TRAIN_ROOT = Path.home() / "HighlightMomentData" / "train"
EXT_DIR = TRAIN_ROOT / "external"
BASE_DIR = TRAIN_ROOT / "finetune-1213-mix"
OUT_DIR = TRAIN_ROOT / "finetune-4cls-v2"

CLASS_NAMES = ["basketball", "rim", "person", "hoop"]
CLASS_COLORS = {
    0: (0, 140, 255),
    1: (0, 255, 0),
    2: (255, 0, 255),
    3: (255, 200, 0),
}

Box = Tuple[int, float, float, float, float]


def clamp_box(cid: int, xc: float, yc: float, w: float, h: float) -> Optional[Box]:
    if w <= 1e-4 or h <= 1e-4:
        return None
    x1 = max(0.0, min(1.0, xc - w / 2.0))
    y1 = max(0.0, min(1.0, yc - h / 2.0))
    x2 = max(0.0, min(1.0, xc + w / 2.0))
    y2 = max(0.0, min(1.0, yc + h / 2.0))
    nw, nh = x2 - x1, y2 - y1
    if nw <= 1e-4 or nh <= 1e-4:
        return None
    return (cid, (x1 + x2) / 2.0, (y1 + y2) / 2.0, nw, nh)


def read_yolo(lbl_path: Path) -> List[Box]:
    if not lbl_path.exists():
        return []
    out: List[Box] = []
    for raw in lbl_path.read_text(encoding="utf-8", errors="ignore").splitlines():
        parts = raw.strip().split()
        if len(parts) < 5:
            continue
        try:
            b = clamp_box(int(float(parts[0])), *map(float, parts[1:5]))
        except ValueError:
            continue
        if b is not None:
            out.append(b)
    return out


def write_yolo(lbl_path: Path, boxes: List[Box]) -> None:
    lbl_path.parent.mkdir(parents=True, exist_ok=True)
    with lbl_path.open("w", encoding="utf-8") as f:
        for cid, xc, yc, w, h in boxes:
            f.write(f"{cid} {xc:.6f} {yc:.6f} {w:.6f} {h:.6f}\n")


def derive_hoop_from_rim(
    rim: Box, img_w: int, img_h: int, px_h_over_w: float = 1.12, top_pad_ratio: float = 0.08
) -> Optional[Box]:
    _, rx, ry, rw, rh = rim
    px_w = rw * img_w
    px_h = max(rh * img_h * 1.35, px_w * px_h_over_w)
    hh = px_h / max(1, img_h)
    y1 = (ry - rh / 2.0) - rh * top_pad_ratio
    return clamp_box(3, rx, y1 + hh / 2.0, rw, hh)


def derive_rim_from_hoop(
    hoop: Box, rim_h_frac: float = 0.36, rim_top_offset_frac: float = 0.02
) -> Optional[Box]:
    _, hx, hy, hw, hh = hoop
    hy1 = hy - hh / 2.0
    rh = hh * rim_h_frac
    return clamp_box(1, hx, hy1 + hh * rim_top_offset_frac + rh / 2.0, hw, rh)


def draw_preview(img, boxes: List[Box], out_path: Path) -> None:
    vis = img.copy()
    h, w = vis.shape[:2]
    for cid, xc, yc, bw, bh in boxes:
        x1, y1 = int((xc - bw / 2) * w), int((yc - bh / 2) * h)
        x2, y2 = int((xc + bw / 2) * w), int((yc + bh / 2) * h)
        c = CLASS_COLORS.get(cid, (255, 255, 255))
        cv2.rectangle(vis, (x1, y1), (x2, y2), c, 2)
        if cid in (0, 1, 3):
            cv2.putText(vis, CLASS_NAMES[cid], (max(0, x1), max(16, y1 - 4)), cv2.FONT_HERSHEY_SIMPLEX, 0.55, c, 2)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    cv2.imwrite(str(out_path), vis, [cv2.IMWRITE_JPEG_QUALITY, 90])


def make_closeup_crop(
    img,
    boxes: List[Box],
    rng: random.Random,
    target_hoop_w_range: Tuple[float, float] = (0.14, 0.32),
) -> Optional[Tuple[object, List[Box]]]:
    """
    围绕一张图里的 GT hoop/rim 做放大裁剪（含随机偏移模拟贴边/偏左上/偏右上特写）。
    """
    anchors = [b for b in boxes if b[0] == 3] or [b for b in boxes if b[0] == 1]
    if not anchors:
        return None
    _, ax, ay, aw, ah = rng.choice(anchors)
    ih, iw = img.shape[:2]

    # 选择放大后锚点目标宽度占比
    tgt_w = rng.uniform(*target_hoop_w_range)
    crop_w_norm = aw / max(tgt_w, 1e-4)
    if crop_w_norm >= 0.85:
        return None  # 原图已经够大了，不用再放大
    # 偏竖屏/正方形随机宽高比，覆盖手机竖屏 + ROI 方框 + 横屏中景
    crop_aspect = rng.choice([0.5625, 0.65, 1.0, 1.33])  # W/H
    cw = max(160, min(iw, int(round(crop_w_norm * iw))))
    ch = max(160, min(ih, int(round(cw / crop_aspect))))
    if ch >= ih * 0.95 and cw >= iw * 0.95:
        return None

    ax_px, ay_px = ax * iw, ay * ih
    # 允许篮筐偏离中心，覆盖左上/右上/上部近景（如 Download.mp4）
    offset_x = rng.uniform(-0.28, 0.28) * cw
    offset_y = rng.uniform(-0.34, 0.12) * ch
    x1 = int(round(ax_px - cw / 2.0 + offset_x))
    y1 = int(round(ay_px - ch / 2.0 + offset_y))
    x1 = max(0, min(iw - cw, x1))
    y1 = max(0, min(ih - ch, y1))
    x2, y2 = x1 + cw, y1 + ch

    new_boxes: List[Box] = []
    has_anchor = False
    for cid, xc, yc, bw, bh in boxes:
        bx1 = (xc - bw / 2.0) * iw
        by1 = (yc - bh / 2.0) * ih
        bx2 = (xc + bw / 2.0) * iw
        by2 = (yc + bh / 2.0) * ih
        orig_area = max(1.0, (bx2 - bx1) * (by2 - by1))
        ix1, iy1 = max(x1, bx1), max(y1, by1)
        ix2, iy2 = min(x2, bx2), min(y2, by2)
        if ix2 <= ix1 or iy2 <= iy1:
            continue
        inter = (ix2 - ix1) * (iy2 - iy1)
        # 锚点类要求保留 >= 60% 面积，其他类 >= 35%
        min_keep = 0.60 if cid in (1, 3) else 0.35
        if inter / orig_area < min_keep:
            continue
        nb = clamp_box(
            cid,
            ((ix1 + ix2) / 2.0 - x1) / cw,
            ((iy1 + iy2) / 2.0 - y1) / ch,
            (ix2 - ix1) / cw,
            (iy2 - iy1) / ch,
        )
        if nb is not None:
            new_boxes.append(nb)
            if cid in (1, 3):
                has_anchor = True

    if not has_anchor:
        return None
    crop_img = img[y1:y2, x1:x2]
    return crop_img, new_boxes


def map_coco_cat(name: str) -> Optional[int]:
    n = name.strip().lower()
    if n in ("ball", "basketball"):
        return 0
    if n == "rim":
        return 1
    if n in ("player", "ref", "referee") or n.startswith("player-"):
        return 2
    if n == "hoop":
        return 3
    return None


def main() -> None:
    p = argparse.ArgumentParser(description="构建 4 类多尺度数据集 v2")
    p.add_argument("--out", default=str(OUT_DIR))
    p.add_argument("--crop-zoom-target", type=int, default=800, help="生成多少张近景/贴边放大样本")
    p.add_argument("--player-det-train", type=int, default=600, help="coco-player-detection train 抽样数")
    p.add_argument("--player-det-val", type=int, default=100, help="coco-player-detection valid 抽样数")
    p.add_argument("--seed", type=int, default=42)
    p.add_argument("--force", action="store_true")
    args = p.parse_args()

    rng = random.Random(args.seed)
    out = Path(args.out).expanduser().resolve()
    if out.exists():
        if not args.force:
            raise SystemExit(f"❌ 输出目录已存在: {out} (加 --force 覆盖)")
        shutil.rmtree(out)

    for sp in ("train", "val"):
        (out / "images" / sp).mkdir(parents=True, exist_ok=True)
        (out / "labels" / sp).mkdir(parents=True, exist_ok=True)
    prev_dir = out / "review_samples"
    prev_dir.mkdir(parents=True, exist_ok=True)

    stats = Counter()
    # 保存适合做近景放大裁剪增强的 train 候选：(img_path, boxes, resize_to_16_9)
    crop_pool: List[Tuple[Path, List[Box], bool]] = []

    def add_sample(split: str, stem: str, img_src: Path, boxes: List[Box], resize_16_9: bool = False) -> None:
        dst_img = out / "images" / split / f"{stem}.jpg"
        dst_lbl = out / "labels" / split / f"{stem}.txt"
        if resize_16_9:
            im = cv2.imread(str(img_src))
            if im is None:
                return
            im = cv2.resize(im, (1024, 576), interpolation=cv2.INTER_LINEAR)
            cv2.imwrite(str(dst_img), im, [cv2.IMWRITE_JPEG_QUALITY, 92])
        else:
            shutil.copy2(img_src, dst_img)
        write_yolo(dst_lbl, boxes)
        stats[f"{split}_imgs"] += 1
        for b in boxes:
            stats[f"{split}_c{b[0]}"] += 1
        if split == "train" and any(b[0] in (1, 3) for b in boxes):
            crop_pool.append((img_src, boxes, resize_16_9))

    # 1. finetune-1213-mix (GT 0,1,2 -> derive 3)
    print("1/6 导入 finetune-1213-mix ...")
    for sp in ("train", "val"):
        img_dir = BASE_DIR / "images" / sp
        lbl_dir = BASE_DIR / "labels" / sp
        for ip in sorted(p_ for p_ in img_dir.iterdir() if p_.suffix.lower() in {".jpg", ".jpeg", ".png"}):
            im = cv2.imread(str(ip))
            if im is None:
                continue
            ih, iw = im.shape[:2]
            boxes: List[Box] = []
            for b in read_yolo(lbl_dir / f"{ip.stem}.txt"):
                if b[0] in (0, 1, 2):
                    boxes.append(b)
                    if b[0] == 1:
                        hb = derive_hoop_from_rim(b, iw, ih)
                        if hb is not None:
                            boxes.append(hb)
            add_sample(sp, f"base_{ip.stem}", ip, boxes)

    # 2. E-BARD-detection (全量 train=1440, val=180; GT 0,2,3 -> derive 1)
    print("2/6 导入 E-BARD 全量 ...")
    eb_root = EXT_DIR / "e-bard-detection" / "extracted" / "yolo"
    for sp in ("train", "val"):
        img_dir = eb_root / sp / "images"
        lbl_dir = eb_root / sp / "labels"
        for ip in sorted(img_dir.glob("*.jpg")):
            boxes = []
            for cid, xc, yc, bw, bh in read_yolo(lbl_dir / f"{ip.stem}.txt"):
                if cid == 0:
                    boxes.append((0, xc, yc, bw, bh))
                elif cid == 1:
                    hb = (3, xc, yc, bw, bh)
                    boxes.append(hb)
                    rb = derive_rim_from_hoop(hb)
                    if rb is not None:
                        boxes.append(rb)
                elif cid in (2, 3):
                    boxes.append((2, xc, yc, bw, bh))
            add_sample(sp, f"ebard_{ip.stem}", ip, boxes)

    # Helper for COCO datasets
    def import_coco(tag: str, coco_root: Path, sp_map: List[Tuple[str, str, int]], resize_16_9: bool = False) -> None:
        for src_sp, dst_sp, limit in sp_map:
            ann_p = coco_root / src_sp / "_annotations.coco.json"
            if not ann_p.exists():
                continue
            data = json.loads(ann_p.read_text(encoding="utf-8"))
            cats = {c["id"]: c["name"] for c in data["categories"]}
            by_img: Dict[int, List[Tuple[int, List[float]]]] = {}
            for a in data["annotations"]:
                mapped = map_coco_cat(cats.get(a["category_id"], ""))
                if mapped is None:
                    continue
                by_img.setdefault(a["image_id"], []).append((mapped, a["bbox"]))
            imgs = data["images"]
            if limit > 0 and len(imgs) > limit:
                imgs = rng.sample(imgs, limit)
            for im_info in imgs:
                ip = coco_root / src_sp / im_info["file_name"]
                if not ip.exists():
                    continue
                iw, ih = max(1, im_info["width"]), max(1, im_info["height"])
                eff_w, eff_h = (1024, 576) if resize_16_9 else (iw, ih)
                boxes: List[Box] = []
                has_rim = False
                has_hoop = False
                for cid, (bx, by, bw, bh) in by_img.get(im_info["id"], []):
                    nb = clamp_box(cid, (bx + bw / 2.0) / iw, (by + bh / 2.0) / ih, bw / iw, bh / ih)
                    if nb is not None:
                        boxes.append(nb)
                        if cid == 1:
                            has_rim = True
                        elif cid == 3:
                            has_hoop = True
                # 补齐成对的 rim <-> hoop，杜绝缺标互搏
                extra: List[Box] = []
                if has_rim and not has_hoop:
                    for b in boxes:
                        if b[0] == 1:
                            hb = derive_hoop_from_rim(b, eff_w, eff_h)
                            if hb is not None:
                                extra.append(hb)
                elif has_hoop and not has_rim:
                    for b in boxes:
                        if b[0] == 3:
                            rb = derive_rim_from_hoop(b)
                            if rb is not None:
                                extra.append(rb)
                boxes.extend(extra)
                stem = f"{tag}_{Path(im_info['file_name']).stem}"
                add_sample(dst_sp, stem, ip, boxes, resize_16_9=resize_16_9)

    # 3. coco-20260416 (1080p, 纯 rim)
    print("3/6 导入 coco-20260416 (1080p 纯 rim) ...")
    import_coco("c2604", EXT_DIR / "coco-20260416", [("train", "train", 0), ("valid", "val", 0)])

    # 4. coco-2025-04-02 (1080p, hoop)
    print("4/6 导入 coco-2025-04-02 (1080p hoop) ...")
    import_coco("c2504", EXT_DIR / "coco-2025-04-02", [("train", "train", 0), ("valid", "val", 0)])

    # 5. coco-player-detection (精选, 恢复 16:9 比例, 纯 rim)
    print("5/6 导入 coco-player-detection (精选 + 恢复 16:9) ...")
    import_coco(
        "cplay",
        EXT_DIR / "coco-player-detection",
        [("train", "train", args.player_det_train), ("valid", "val", args.player_det_val)],
        resize_16_9=True,
    )

    # 6. 自动多尺度近景/贴边放大裁剪增强 (专治 Download 特写 & ROI 放大!)
    print(f"6/6 生成近景/贴边放大裁剪样本 (目标 {args.crop_zoom_target} 张) ...")
    rng.shuffle(crop_pool)
    generated = 0
    attempts = 0
    idx = 0
    while generated < args.crop_zoom_target and attempts < args.crop_zoom_target * 5 and crop_pool:
        ip, boxes, r169 = crop_pool[idx % len(crop_pool)]
        idx += 1
        attempts += 1
        im = cv2.imread(str(ip))
        if im is None:
            continue
        if r169:
            im = cv2.resize(im, (1024, 576), interpolation=cv2.INTER_LINEAR)
        res = make_closeup_crop(im, boxes, rng)
        if res is None:
            continue
        crop_img, crop_boxes = res
        stem = f"zoom_{generated:04d}_{ip.stem[:24]}"
        cv2.imwrite(str(out / "images" / "train" / f"{stem}.jpg"), crop_img, [cv2.IMWRITE_JPEG_QUALITY, 92])
        write_yolo(out / "labels" / "train" / f"{stem}.txt", crop_boxes)
        stats["train_imgs"] += 1
        stats["train_zoom"] += 1
        for b in crop_boxes:
            stats[f"train_c{b[0]}"] += 1
        if generated < 6:
            draw_preview(crop_img, crop_boxes, prev_dir / f"{stem}.jpg")
        generated += 1

    # Write data.yaml
    data_yaml = out / "data.yaml"
    data_yaml.write_text(
        f"path: {out}\n"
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

    # Audit rim width distribution
    rim_ws = []
    for lp in (out / "labels" / "train").glob("*.txt"):
        for b in read_yolo(lp):
            if b[0] == 1:
                rim_ws.append(b[3])
    rim_ws.sort()
    print("\n🎉 数据集 v2 构建完成!")
    print(f"   输出: {out}")
    print(f"   [train] imgs={stats['train_imgs']} (含近景放大裁剪 zoom={stats['train_zoom']})")
    print(f"           ball={stats['train_c0']}, rim={stats['train_c1']}, person={stats['train_c2']}, hoop={stats['train_c3']}")
    print(f"   [val  ] imgs={stats['val_imgs']}")
    print(f"           ball={stats['val_c0']}, rim={stats['val_c1']}, person={stats['val_c2']}, hoop={stats['val_c3']}")
    if rim_ws:
        print(
            f"   rim 归一化宽度分布: min={rim_ws[0]:.3f}, p50={statistics.median(rim_ws):.3f}, "
            f"p90={rim_ws[int(len(rim_ws)*0.9)]:.3f}, p95={rim_ws[int(len(rim_ws)*0.95)]:.3f}, max={rim_ws[-1]:.3f}"
        )


if __name__ == "__main__":
    main()
