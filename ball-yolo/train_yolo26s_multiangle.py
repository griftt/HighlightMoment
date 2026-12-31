#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
基于 models/yolo26s_3cls_mix_20261213.pt 的多角度篮筐/铁圈增量微调脚本

自动兼容 3 类或 4 类（优先读取数据集里的 data.yaml）：
  - 3 类：0=basketball, 1=rim, 2=person
  - 4 类：0=basketball, 1=rim, 2=person, 3=hoop (铁圈+篮网)

默认适配 Mac M3 Pro (18GB)，支持命令行参数和环境变量覆盖：
  HM_BASE_MODEL   初始权重（默认 ../models/yolo26s_3cls_mix_20261213.pt）
  HM_DATASET_DIR  数据集目录（默认 ~/HighlightMomentData/train/finetune-4cls-v2）
  HM_DEVICE       训练设备（auto / mps / cpu / cuda）
"""

import argparse
import os
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_BASE_MODEL = REPO_ROOT / "models" / "yolo26s_3cls_mix_20261213.pt"
DEFAULT_DATASET_DIR = Path.home() / "HighlightMomentData" / "train" / "finetune-4cls-v2"


def ensure_data_yaml(dataset_dir: Path, nc: int = 4) -> Path:
    data_yaml = dataset_dir / "data.yaml"
    if data_yaml.exists():
        return data_yaml
    train_dir = dataset_dir / "images" / "train"
    val_dir = dataset_dir / "images" / "val"
    if not train_dir.exists() or not val_dir.exists():
        raise SystemExit(
            f"❌ 数据集目录缺少 images/train 或 images/val: {dataset_dir}\n"
            f"   请先用 data_handler/prepare_4cls_dataset.py 整理数据。"
        )
    names_block = (
        "  0: basketball\n  1: rim\n  2: person\n  3: hoop\n"
        if nc == 4
        else "  0: basketball\n  1: rim\n  2: person\n"
    )
    data_yaml.write_text(
        f"path: {dataset_dir}\n"
        f"train: images/train\n"
        f"val: images/val\n"
        f"nc: {nc}\n"
        f"names:\n"
        f"{names_block}",
        encoding="utf-8",
    )
    return data_yaml


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        description="基于 yolo26s_3cls_mix_20261213.pt 增量微调多角度铁圈检测模型"
    )
    p.add_argument(
        "--base-model",
        default=os.environ.get("HM_BASE_MODEL", str(DEFAULT_BASE_MODEL)),
        help="起点权重路径（默认 models/yolo26s_3cls_mix_20261213.pt）",
    )
    p.add_argument(
        "--dataset",
        default=os.environ.get("HM_DATASET_DIR", str(DEFAULT_DATASET_DIR)),
        help="合并后的数据集目录（需含 data.yaml 或 images/train + images/val）",
    )
    p.add_argument("--epochs", type=int, default=50, help="训练轮数（增量微调建议 40~60）")
    p.add_argument("--imgsz", type=int, default=640, help="输入尺寸（与 App CoreML 一致保持 640）")
    p.add_argument("--batch", type=int, default=8, help="Batch Size（M3 Pro 18GB 建议 8）")
    p.add_argument("--lr0", type=float, default=0.002, help="初始学习率（增量微调用温和学习率防遗忘）")
    p.add_argument("--degrees", type=float, default=8.0, help="小角度旋转增强，覆盖手持倾斜/广角歪斜")
    p.add_argument("--scale", type=float, default=0.35, help="缩放增强（兼顾远景小篮筐且不至于把小球缩没）")
    p.add_argument("--cls", type=float, default=2.0, help="分类损失权重（缓解 person 多、rim/ball 少）")
    p.add_argument(
        "--device",
        default=os.environ.get("HM_DEVICE", "auto"),
        choices=["auto", "mps", "cpu", "cuda"],
        help="训练设备（如 MPS 遇到数值/算子异常可切 cpu）",
    )
    p.add_argument("--workers", type=int, default=4, help="DataLoader 线程数")
    p.add_argument("--project", default="./runs/train", help="输出根目录")
    p.add_argument("--name", default="yolo26s_4cls_multiangle", help="本次实验名称")
    p.add_argument("--dry-run", action="store_true", help="仅检查权重、数据集与参数，不启动训练")
    return p


def main() -> None:
    args = build_parser().parse_args()

    base_model = Path(args.base_model).expanduser().resolve()
    dataset_dir = Path(args.dataset).expanduser().resolve()

    if not base_model.exists():
        raise SystemExit(f"❌ 找不到起点权重: {base_model}")
    if not dataset_dir.exists():
        raise SystemExit(f"❌ 找不到数据集目录: {dataset_dir}")

    data_yaml = ensure_data_yaml(dataset_dir)

    train_kwargs = dict(
        data=str(data_yaml),
        epochs=args.epochs,
        imgsz=args.imgsz,
        batch=args.batch,
        # 温和学习率：保留 mix_20261213 原有能力，同时吸收新角度
        optimizer="AdamW",
        lr0=args.lr0,
        lrf=0.01,
        warmup_epochs=3.0,
        # 多角度增强（不做 perspective/shear，避免铁圈 2D 框被拉松）
        mosaic=1.0,
        close_mosaic=10,
        mixup=0.0,
        degrees=args.degrees,
        translate=0.1,
        scale=args.scale,
        fliplr=0.5,
        # 温和光照增强，保住篮球/铁圈颜色特征
        hsv_h=0.015,
        hsv_s=0.4,
        hsv_v=0.4,
        # 类别不平衡抑制（person 数量远高于 rim/basketball）
        cls=args.cls,
        # 工程项
        workers=args.workers,
        project=args.project,
        name=args.name,
        exist_ok=True,
        patience=20,
        save_period=5,
        verbose=True,
        plots=True,
        cache=False,
    )

    print("=" * 60)
    print("🚀 多角度铁圈增量微调配置")
    print("=" * 60)
    print(f"  起点权重 : {base_model}")
    print(f"  数据集   : {data_yaml}")
    print(f"  训练轮数 : {args.epochs} (lr0={args.lr0}, batch={args.batch}, imgsz={args.imgsz})")
    print(f"  角度增强 : degrees={args.degrees}, scale={args.scale}, fliplr=0.5, mixup=0.0")
    print(f"  输出实验 : {args.project}/{args.name}")

    if args.dry_run:
        print("\n✅ --dry-run 检查通过，未启动实际训练。")
        return

    import torch
    from ultralytics import YOLO

    device = args.device
    if device == "auto":
        device = "mps" if torch.backends.mps.is_available() else "cpu"
    train_kwargs["device"] = device
    print(f"  运行设备 : {device}")
    print("=" * 60 + "\n")

    model = YOLO(str(base_model))

    def on_fit_epoch_end(trainer):
        metrics = trainer.metrics or {}
        map50 = metrics.get("metrics/mAP50(B)", 0.0)
        map50_95 = metrics.get("metrics/mAP50-95(B)", 0.0)
        print(
            f"📈 [Epoch {trainer.epoch + 1}/{trainer.epochs}] "
            f"mAP50={map50:.4f}, mAP50-95={map50_95:.4f}"
        )

    model.add_callback("on_fit_epoch_end", on_fit_epoch_end)
    results = model.train(**train_kwargs)

    best_pt = Path(results.save_dir) / "weights" / "best.pt"
    print("\n" + "=" * 60)
    print("🎉 训练完成！")
    print(f"   最佳权重: {best_pt}")
    print("\n下一步导出 CoreML 并同步到 App：")
    print(f"   HM_PT_MODEL={best_pt} python3 exportml.py")
    print("=" * 60)


if __name__ == "__main__":
    main()
