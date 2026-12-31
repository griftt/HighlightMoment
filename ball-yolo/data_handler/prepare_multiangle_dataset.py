#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
多角度篮筐数据集整理工具（适配 yolo26s_3cls_mix_20261213 增量微调）

核心类别约定（严禁改动顺序）：
  0: basketball
  1: rim        (仅框铁圈，不含篮网/篮板)
  2: person

子命令：
  1. prelabel  用现有 yolo26s_3cls_mix_20261213.pt 对新采集的多角度图片做预标注，
               并列出未检出铁圈的图片清单，方便优先人工补标。
  2. merge     把底盘数据集（默认 ~/HighlightMomentData/train/finetune-1213-mix）、新增多角度数据集、
               外部开源 YOLO 数据集、以及纯背景难负样本安全合并为新的训练目录
               （不改动原目录），同时做口径审计（揪出疑似含篮网的异常大 rim 框）。
  3. audit     对任意 YOLO 数据集做类别统计与 rim 框口径异常检查。
"""

import argparse
import os
import random
import re
import shutil
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Dict, List, Optional, Tuple

IMAGE_EXTS = {".jpg", ".jpeg", ".png", ".bmp", ".webp"}
TARGET_NAMES = ["basketball", "rim", "person"]

# 常见开源数据集类名到 3 类的默认映射（不在此表内的类别会被忽略）
DEFAULT_NAME_MAP = {
    "basketball": 0,
    "ball": 0,
    "sports ball": 0,
    "rim": 1,
    "hoop": 1,
    "basket": 1,
    "basketball_rim": 1,
    "basketball-rim": 1,
    "basketball_hoop": 1,
    "basketball-hoop": 1,
    "person": 2,
    "player": 2,
    "people": 2,
}

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_BASE_MODEL = REPO_ROOT / "models" / "yolo26s_3cls_mix_20261213.pt"
TRAIN_ROOT = Path.home() / "HighlightMomentData" / "train"
DEFAULT_BASE_DATASET = TRAIN_ROOT / "finetune-1213-mix"
DEFAULT_OUT_DATASET = TRAIN_ROOT / "finetune-multiangle"


def list_images(directory: Path) -> List[Path]:
    if not directory.exists():
        return []
    return sorted(
        p for p in directory.iterdir() if p.is_file() and p.suffix.lower() in IMAGE_EXTS
    )


def parse_class_map(spec: Optional[str]) -> Optional[Dict[int, int]]:
    """解析 '0:0,1:1,2:2' 或 '0:1,1:0' 格式的显式类别映射。"""
    if not spec:
        return None
    mapping: Dict[int, int] = {}
    for item in spec.split(","):
        item = item.strip()
        if not item:
            continue
        src_s, dst_s = item.split(":")
        src_id, dst_id = int(src_s.strip()), int(dst_s.strip())
        if dst_id not in (0, 1, 2):
            raise ValueError(f"目标类别 ID 必须是 0/1/2，收到: {dst_id}")
        mapping[src_id] = dst_id
    return mapping


def infer_class_map_from_yaml(dataset_dir: Path) -> Optional[Dict[int, int]]:
    """尝试从数据集根目录的 data.yaml 读取 names 并自动映射到 0/1/2。"""
    yaml_candidates = list(dataset_dir.glob("*.yaml")) + list(dataset_dir.glob("*.yml"))
    if not yaml_candidates:
        return None
    try:
        import yaml  # type: ignore
    except ImportError:
        return None

    for yml in yaml_candidates:
        try:
            data = yaml.safe_load(yml.read_text(encoding="utf-8"))
        except Exception:
            continue
        if not isinstance(data, dict) or "names" not in data:
            continue
        names = data["names"]
        pairs: List[Tuple[int, str]] = []
        if isinstance(names, list):
            pairs = [(i, str(n)) for i, n in enumerate(names)]
        elif isinstance(names, dict):
            pairs = [(int(k), str(v)) for k, v in names.items()]
        mapping: Dict[int, int] = {}
        for idx, name in pairs:
            key = name.strip().lower()
            if key in DEFAULT_NAME_MAP:
                mapping[idx] = DEFAULT_NAME_MAP[key]
        if mapping:
            return mapping
    return None


def infer_video_group(filename: str) -> str:
    """
    按文件名前缀推断所属视频/机位分组，避免同一视频的相邻帧同时进入 train 和 val。
    常见命名：
      - DJI_20261208194448_0211_D_frame_00123.jpg -> DJI_20261208194448_0211_D
      - video1_000123.jpg -> video1
      - 007a1afc-1208_0001.jpg -> 1208
    """
    stem = Path(filename).stem
    # 去掉 Roboflow / LabelStudio 常见 8 位十六进制随机前缀
    stem = re.sub(r"^[0-9a-fA-F]{6,10}-", "", stem)
    # 去掉末尾的帧号后缀 (_frame_00123 / _000123 / -00123)
    group = re.sub(r"([_-](frame|img|f)?[_-]?\d+)$", "", stem, flags=re.IGNORECASE)
    return group or stem


def read_yolo_lines(
    label_path: Path, class_map: Optional[Dict[int, int]] = None
) -> List[Tuple[int, float, float, float, float]]:
    if not label_path.exists():
        return []
    boxes: List[Tuple[int, float, float, float, float]] = []
    for raw in label_path.read_text(encoding="utf-8", errors="ignore").splitlines():
        parts = raw.strip().split()
        if len(parts) < 5:
            continue
        try:
            cid = int(float(parts[0]))
            xc, yc, w, h = (
                float(parts[1]),
                float(parts[2]),
                float(parts[3]),
                float(parts[4]),
            )
        except ValueError:
            continue
        if class_map is not None:
            if cid not in class_map:
                continue
            cid = class_map[cid]
        elif cid not in (0, 1, 2):
            continue
        if w <= 0 or h <= 0 or w > 1.05 or h > 1.05:
            continue
        xc = min(max(xc, 0.0), 1.0)
        yc = min(max(yc, 0.0), 1.0)
        w = min(max(w, 1e-4), 1.0)
        h = min(max(h, 1e-4), 1.0)
        boxes.append((cid, xc, yc, w, h))
    return boxes


def write_yolo_lines(
    label_path: Path, boxes: List[Tuple[int, float, float, float, float]]
) -> None:
    label_path.parent.mkdir(parents=True, exist_ok=True)
    with label_path.open("w", encoding="utf-8") as f:
        for cid, xc, yc, w, h in boxes:
            f.write(f"{cid} {xc:.6f} {yc:.6f} {w:.6f} {h:.6f}\n")


def audit_dataset(dataset_dir: Path, max_rim_height: float = 0.14, min_rim_aspect: float = 1.15) -> None:
    """
    统计数据集类别分布，并检查疑似“含篮网/含篮板”的异常 rim 框。
    铁圈在常规视角下一般较扁（宽 > 高），且高度占比通常不大。
    """
    print(f"\n📊 数据集审计: {dataset_dir}")
    for split in ("train", "val"):
        img_dir = dataset_dir / "images" / split
        lbl_dir = dataset_dir / "labels" / split
        imgs = list_images(img_dir)
        cls_cnt: Counter = Counter()
        empty_cnt = 0
        missing_lbl = 0
        suspect_rims: List[str] = []
        rim_aspects: List[float] = []
        rim_heights: List[float] = []

        for img in imgs:
            lbl = lbl_dir / f"{img.stem}.txt"
            if not lbl.exists():
                missing_lbl += 1
                continue
            boxes = read_yolo_lines(lbl)
            if not boxes:
                empty_cnt += 1
                continue
            for cid, _xc, _yc, w, h in boxes:
                cls_cnt[cid] += 1
                if cid == 1:
                    aspect = w / max(h, 1e-6)
                    rim_aspects.append(aspect)
                    rim_heights.append(h)
                    if h > max_rim_height or aspect < min_rim_aspect:
                        suspect_rims.append(
                            f"{img.name} (w={w:.3f}, h={h:.3f}, w/h={aspect:.2f})"
                        )

        print(
            f"  [{split:5s}] 图片={len(imgs)}, 缺失标签={missing_lbl}, 空标签(负样本)={empty_cnt}"
        )
        print(
            f"          basketball(0)={cls_cnt[0]}, rim(1)={cls_cnt[1]}, person(2)={cls_cnt[2]}"
        )
        if rim_aspects:
            rim_aspects.sort()
            rim_heights.sort()
            med_asp = rim_aspects[len(rim_aspects) // 2]
            med_h = rim_heights[len(rim_heights) // 2]
            print(
                f"          rim 中位宽高比(w/h)={med_asp:.2f}, 中位高度占比={med_h:.3f}"
            )
        if suspect_rims:
            print(
                f"          ⚠️ 发现 {len(suspect_rims)} 个疑似偏大/偏方 rim 框"
                f"（h>{max_rim_height} 或 w/h<{min_rim_aspect}，可能是含篮网或极近特写，建议人工抽查）:"
            )
            for item in suspect_rims[:10]:
                print(f"             - {item}")
            if len(suspect_rims) > 10:
                print(f"             ... 其余 {len(suspect_rims) - 10} 个略")


def cmd_prelabel(args: argparse.Namespace) -> None:
    import cv2
    import torch
    from ultralytics import YOLO

    images_dir = Path(args.images).expanduser().resolve()
    labels_dir = (
        Path(args.labels).expanduser().resolve()
        if args.labels
        else images_dir.parent / "labels"
    )
    model_path = Path(args.model).expanduser().resolve()

    if not images_dir.exists():
        raise SystemExit(f"❌ 图片目录不存在: {images_dir}")
    if not model_path.exists():
        raise SystemExit(f"❌ 模型文件不存在: {model_path}")

    device = args.device
    if device == "auto":
        device = "mps" if torch.backends.mps.is_available() else "cpu"

    imgs = list_images(images_dir)
    if not imgs:
        raise SystemExit(f"❌ 目录中没有图片: {images_dir}")

    labels_dir.mkdir(parents=True, exist_ok=True)
    print(f"📦 加载预标注模型: {model_path} (device={device})")
    model = YOLO(str(model_path))

    missed_rim: List[str] = []
    written = 0
    skipped = 0

    for idx, img_path in enumerate(imgs, 1):
        lbl_path = labels_dir / f"{img_path.stem}.txt"
        if lbl_path.exists() and not args.overwrite:
            skipped += 1
            continue

        img = cv2.imread(str(img_path))
        if img is None:
            print(f"⚠️ 无法读取图片: {img_path}")
            continue
        h, w = img.shape[:2]

        res = model.predict(
            img,
            imgsz=args.imgsz,
            conf=args.conf,
            device=device,
            verbose=False,
        )[0]

        boxes: List[Tuple[int, float, float, float, float]] = []
        has_rim = False
        if res.boxes is not None and len(res.boxes) > 0:
            xyxy = res.boxes.xyxy.cpu().numpy()
            confs = res.boxes.conf.cpu().numpy()
            clss = res.boxes.cls.cpu().numpy()
            for (x1, y1, x2, y2), cf, c in zip(xyxy, confs, clss):
                cid = int(c)
                if cid == 1 and cf < args.rim_conf:
                    continue
                if cid == 1:
                    has_rim = True
                xc = ((x1 + x2) / 2.0) / w
                yc = ((y1 + y2) / 2.0) / h
                bw = (x2 - x1) / w
                bh = (y2 - y1) / h
                boxes.append((cid, xc, yc, bw, bh))

        write_yolo_lines(lbl_path, boxes)
        written += 1
        if not has_rim:
            missed_rim.append(img_path.name)

        if idx % 50 == 0 or idx == len(imgs):
            print(f"🔍 进度: {idx}/{len(imgs)} (新写={written}, 跳过={skipped}, 漏检铁圈={len(missed_rim)})")

    if missed_rim:
        miss_file = labels_dir.parent / "missed_rim_files.txt"
        miss_file.write_text("\n".join(missed_rim) + "\n", encoding="utf-8")
        print(f"\n⚠️ 共 {len(missed_rim)} 张未检出铁圈，清单已保存到: {miss_file}")
        print("   这些就是最值得人工补标的多角度难例样本！")
    print(f"\n✅ 预标注完成，标签目录: {labels_dir}")


def collect_source_pairs(
    src_dir: Path,
    tag: str,
    class_map: Optional[Dict[int, int]],
    val_ratio: float,
    val_only: bool,
    seed: int,
) -> Tuple[List[Tuple[Path, List[Tuple[int, float, float, float, float]], str]], List[Tuple[Path, List[Tuple[int, float, float, float, float]], str]]]:
    """
    收集单个数据源，返回 (train_items, val_items)。
    支持 3 种目录结构：
      A. 标准 YOLO：images/train, images/val + labels/train, labels/val
      B. Roboflow 导出：train/images, valid/images (+ test/images)
      C. 未切分的单目录：images/ + labels/（或图片和 .txt 在同一目录）
    """
    train_items = []
    val_items = []

    if class_map is None:
        inferred = infer_class_map_from_yaml(src_dir)
        if inferred is not None:
            print(f"   [{tag}] 从 data.yaml 自动推断类别映射: {inferred}")
            class_map = inferred

    def load_pair_list(img_dir: Path, lbl_dir: Path) -> List[Tuple[Path, List[Tuple[int, float, float, float, float]], str]]:
        items = []
        for img in list_images(img_dir):
            lbl = lbl_dir / f"{img.stem}.txt"
            boxes = read_yolo_lines(lbl, class_map=class_map)
            items.append((img, boxes, tag))
        return items

    # 结构 A: images/train & images/val
    if (src_dir / "images" / "train").exists():
        t_list = load_pair_list(src_dir / "images" / "train", src_dir / "labels" / "train")
        v_list = load_pair_list(src_dir / "images" / "val", src_dir / "labels" / "val")
        if val_only:
            return [], t_list + v_list
        return t_list, v_list

    # 结构 B: Roboflow train/images & valid/images
    if (src_dir / "train" / "images").exists():
        t_list = load_pair_list(src_dir / "train" / "images", src_dir / "train" / "labels")
        v_list = []
        for vname in ("valid", "val"):
            if (src_dir / vname / "images").exists():
                v_list.extend(load_pair_list(src_dir / vname / "images", src_dir / vname / "labels"))
        if val_only:
            return [], t_list + v_list
        return t_list, v_list

    # 结构 C: 未切分目录（images/ + labels/ 或平铺）
    img_dir = src_dir / "images" if (src_dir / "images").exists() else src_dir
    lbl_dir = src_dir / "labels" if (src_dir / "labels").exists() else src_dir
    all_items = load_pair_list(img_dir, lbl_dir)
    if val_only:
        return [], all_items

    # 按视频分组切分，防止相邻帧泄漏
    groups: Dict[str, List[Tuple[Path, List[Tuple[int, float, float, float, float]], str]]] = defaultdict(list)
    for item in all_items:
        groups[infer_video_group(item[0].name)].append(item)

    rng = random.Random(seed)
    group_keys = sorted(groups.keys())
    rng.shuffle(group_keys)

    if len(group_keys) == 1:
        # 只有一个视频组时，按顺序后段切给 val，尽量减少相邻帧重叠
        items = sorted(all_items, key=lambda x: x[0].name)
        cut = max(1, int(len(items) * (1.0 - val_ratio)))
        train_items.extend(items[:cut])
        val_items.extend(items[cut:])
    else:
        target_val = max(1, int(len(all_items) * val_ratio))
        for gk in group_keys:
            if len(val_items) < target_val:
                val_items.extend(groups[gk])
            else:
                train_items.extend(groups[gk])

    return train_items, val_items


def copy_split_items(
    items: List[Tuple[Path, List[Tuple[int, float, float, float, float]], str]],
    out_dir: Path,
    split: str,
) -> int:
    img_out = out_dir / "images" / split
    lbl_out = out_dir / "labels" / split
    img_out.mkdir(parents=True, exist_ok=True)
    lbl_out.mkdir(parents=True, exist_ok=True)

    used_names = set()
    for img_path, boxes, tag in items:
        stem = f"{tag}_{img_path.stem}"
        candidate = stem
        suffix = 1
        while candidate in used_names:
            candidate = f"{stem}_{suffix}"
            suffix += 1
        used_names.add(candidate)

        dst_img = img_out / f"{candidate}{img_path.suffix.lower()}"
        dst_lbl = lbl_out / f"{candidate}.txt"
        shutil.copy2(img_path, dst_img)
        write_yolo_lines(dst_lbl, boxes)
    return len(items)


def cmd_merge(args: argparse.Namespace) -> None:
    out_dir = Path(args.output).expanduser().resolve()
    if out_dir.exists():
        if not args.force:
            raise SystemExit(
                f"❌ 输出目录已存在: {out_dir}\n   如需覆盖请加 --force，或换一个 --output 目录。"
            )
        shutil.rmtree(out_dir)

    all_train = []
    all_val = []

    # 1. 底盘数据集
    if args.base:
        base_dir = Path(args.base).expanduser().resolve()
        if not base_dir.exists():
            raise SystemExit(f"❌ 底盘数据集不存在: {base_dir}")
        t, v = collect_source_pairs(
            base_dir,
            tag="base",
            class_map={0: 0, 1: 1, 2: 2},
            val_ratio=args.val_ratio,
            val_only=False,
            seed=args.seed,
        )
        print(f"✅ 底盘数据 [{base_dir.name}]: train={len(t)}, val={len(v)}")
        all_train.extend(t)
        all_val.extend(v)

    # 2. 新增多角度数据集（可重复多次 --extra path[:class_map]）
    for i, spec in enumerate(args.extra or [], 1):
        # 格式：/path/to/dir 或 /path/to/dir::0:0,1:1
        if "::" in spec:
            path_s, map_s = spec.split("::", 1)
            cmap = parse_class_map(map_s)
        else:
            path_s, cmap = spec, None
        extra_dir = Path(path_s).expanduser().resolve()
        if not extra_dir.exists():
            raise SystemExit(f"❌ 新增数据集不存在: {extra_dir}")
        tag = f"add{i}_{re.sub(r'[^0-9A-Za-z_-]+', '', extra_dir.name)[:16] or 'extra'}"
        t, v = collect_source_pairs(
            extra_dir,
            tag=tag,
            class_map=cmap,
            val_ratio=args.val_ratio,
            val_only=False,
            seed=args.seed + i,
        )
        print(f"✅ 新增数据 [{extra_dir.name}]: train={len(t)}, val={len(v)}")
        all_train.extend(t)
        all_val.extend(v)

    # 3. 专门作为“未见过的新机位验证集”的目录
    for i, path_s in enumerate(args.val_only or [], 1):
        vdir = Path(path_s).expanduser().resolve()
        if not vdir.exists():
            raise SystemExit(f"❌ 验证集目录不存在: {vdir}")
        tag = f"valonly{i}"
        _, v = collect_source_pairs(
            vdir,
            tag=tag,
            class_map=None,
            val_ratio=1.0,
            val_only=True,
            seed=args.seed + 100 + i,
        )
        print(f"✅ 纯验证新机位 [{vdir.name}]: val={len(v)}")
        all_val.extend(v)

    # 4. 纯背景难负样本目录（生成空 txt）
    if args.negatives:
        neg_dir = Path(args.negatives).expanduser().resolve()
        if not neg_dir.exists():
            raise SystemExit(f"❌ 负样本目录不存在: {neg_dir}")
        neg_imgs = list_images(neg_dir)
        rng = random.Random(args.seed + 999)
        rng.shuffle(neg_imgs)
        v_cut = max(1, int(len(neg_imgs) * args.val_ratio)) if len(neg_imgs) >= 5 else 0
        for p in neg_imgs[:v_cut]:
            all_val.append((p, [], "neg"))
        for p in neg_imgs[v_cut:]:
            all_train.append((p, [], "neg"))
        print(f"✅ 难负样本 [{neg_dir.name}]: train={len(neg_imgs) - v_cut}, val={v_cut}")

    if not all_train:
        raise SystemExit("❌ 合并后训练集为空，请检查输入目录。")

    n_tr = copy_split_items(all_train, out_dir, "train")
    n_va = copy_split_items(all_val, out_dir, "val")

    data_yaml = out_dir / "data.yaml"
    data_yaml.write_text(
        f"path: {out_dir}\n"
        f"train: images/train\n"
        f"val: images/val\n"
        f"nc: 3\n"
        f"names:\n"
        f"  0: basketball\n"
        f"  1: rim\n"
        f"  2: person\n",
        encoding="utf-8",
    )

    print(f"\n🎉 合并完成: {out_dir} (train={n_tr}, val={n_va})")
    print(f"📄 已生成: {data_yaml}")
    audit_dataset(out_dir)


def cmd_audit(args: argparse.Namespace) -> None:
    target = Path(args.dataset).expanduser().resolve()
    if not target.exists():
        raise SystemExit(f"❌ 目录不存在: {target}")
    audit_dataset(target, max_rim_height=args.max_rim_height, min_rim_aspect=args.min_rim_aspect)


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="多角度篮筐数据集整理工具（3 类：0=basketball, 1=rim, 2=person）"
    )
    sub = parser.add_subparsers(dest="command", required=True)

    # prelabel
    p_pre = sub.add_parser("prelabel", help="用现有权重对新角度图片做半自动预标注")
    p_pre.add_argument("--images", required=True, help="新角度图片目录")
    p_pre.add_argument("--labels", default=None, help="输出标签目录（默认与 images 同级的 labels/）")
    p_pre.add_argument("--model", default=str(DEFAULT_BASE_MODEL), help="预标注模型路径")
    p_pre.add_argument("--imgsz", type=int, default=640, help="推理尺寸")
    p_pre.add_argument("--conf", type=float, default=0.25, help="全局置信度阈值")
    p_pre.add_argument("--rim-conf", type=float, default=0.20, help="铁圈(rim)置信度阈值")
    p_pre.add_argument("--device", default="auto", choices=["auto", "mps", "cpu", "cuda"], help="推理设备")
    p_pre.add_argument("--overwrite", action="store_true", help="覆盖已存在的标签文件")
    p_pre.set_defaults(func=cmd_prelabel)

    # merge
    p_merge = sub.add_parser("merge", help="合并底盘数据集 + 多角度新增数据 + 负样本")
    p_merge.add_argument("--base", default=str(DEFAULT_BASE_DATASET), help="底盘数据集目录（设为空串可跳过）")
    p_merge.add_argument(
        "--extra",
        action="append",
        help="新增数据集目录，可多次传入；如需显式类别映射用 '路径::0:0,1:1'",
    )
    p_merge.add_argument(
        "--val-only",
        action="append",
        help="仅放进验证集的新机位目录（可多次传入，用于真实评估跨角度泛化）",
    )
    p_merge.add_argument("--negatives", default=None, help="纯背景难负样本图片目录（自动写空标签）")
    p_merge.add_argument("--output", default=str(DEFAULT_OUT_DATASET), help="合并后的输出目录")
    p_merge.add_argument("--val-ratio", type=float, default=0.15, help="未切分数据集的验证集比例")
    p_merge.add_argument("--seed", type=int, default=42, help="随机种子")
    p_merge.add_argument("--force", action="store_true", help="输出目录存在时先清空再重建")
    p_merge.set_defaults(func=cmd_merge)

    # audit
    p_aud = sub.add_parser("audit", help="审计数据集类别分布与 rim 铁圈口径异常")
    p_aud.add_argument("--dataset", default=str(DEFAULT_BASE_DATASET), help="待审计的数据集目录")
    p_aud.add_argument("--max-rim-height", type=float, default=0.14, help="告警阈值：rim 高度占比上限")
    p_aud.add_argument("--min-rim-aspect", type=float, default=1.15, help="告警阈值：rim 宽高比下限")
    p_aud.set_defaults(func=cmd_audit)

    return parser


def main() -> None:
    parser = build_parser()
    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
