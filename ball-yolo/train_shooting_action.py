#!/usr/bin/env python3
"""
方案 3：端侧轻量骨架时序投篮动作分类器（1D-CNN -> CoreML .mlpackage）

输入协议（与 VideoAnalysisSDK 中的 ShootingActionFeatureExtractor 严格一致）：
  - Tensor 名称: pose_sequence
  - 形状: [1, 12, 40] (float32)
    - 12 帧均匀覆盖候选出手时刻 [t0 - 0.55s, t0 + 0.25s]
    - 每帧 40 维：
      * 0..33 : COCO 17 关键点相对人物中心的归一化 (dx, dy) / ph
      * 34..35: 球心相对人物中心的归一化 (dx_ball, dy_ball) / ph
      * 36    : 球可见标志 (0 或 1)
      * 37..38: 指向篮筐锚点的单位方向向量 (dir_rim_x, dir_rim_y)
      * 39    : 相对站立基线的起跳抬升量 lift ∈ [-0.5, 1.0]

输出协议：
  - Tensor 名称: shooting_prob
  - 形状: [1, 1] (float32)，Sigmoid 概率 ∈ [0, 1]

用法示例（在 ballyolo conda 环境中）：
  # 1) 使用合成先验数据端到端验证训练与 CoreML 导出
  python ball-yolo/train_shooting_action.py --bootstrap-synthetic --output /tmp/shooting_action.mlpackage

  # 2) 使用真实球局导出的 JSONL 样本训练，并输出到 App 资源目录
  python ball-yolo/train_shooting_action.py \
      --dataset /path/to/shooting_samples.jsonl \
      --output HighlightMoment/Resources/shooting_action.mlpackage
"""

import argparse
import json
import math
import os
from typing import List, Tuple

import coremltools as ct
import numpy as np
import torch
import torch.nn as nn
from torch.utils.data import DataLoader, TensorDataset

SEQ_LEN = 12
FEAT_DIM = 40

# COCO 17 左右对称关键点对（用于水平镜像数据增强）
COCO_FLIP_PAIRS = [(1, 2), (3, 4), (5, 6), (7, 8), (9, 10), (11, 12), (13, 14), (15, 16)]


class ShootingAction1DCNN(nn.Module):
    """极轻量 1D-CNN 时序分类器（~24K 参数，CoreML < 150KB，推理 < 0.5ms）"""

    def __init__(self, in_channels: int = FEAT_DIM):
        super().__init__()
        self.conv = nn.Sequential(
            nn.Conv1d(in_channels, 64, kernel_size=3, padding=1),
            nn.BatchNorm1d(64),
            nn.ReLU(inplace=True),
            nn.Conv1d(64, 64, kernel_size=3, padding=1),
            nn.BatchNorm1d(64),
            nn.ReLU(inplace=True),
        )
        self.head = nn.Sequential(
            nn.Linear(128, 32),
            nn.ReLU(inplace=True),
            nn.Dropout(0.15),
            nn.Linear(32, 1),
        )

    def forward(self, pose_sequence: torch.Tensor) -> torch.Tensor:
        # pose_sequence: (B, 12, 40) -> (B, 40, 12)
        x = pose_sequence.transpose(1, 2)
        h = self.conv(x)
        avg_pool = h.mean(dim=2)
        max_pool = h.amax(dim=2)
        feat = torch.cat([avg_pool, max_pool], dim=1)
        return torch.sigmoid(self.head(feat))


def horizontal_flip_sequence(seq: np.ndarray) -> np.ndarray:
    """对单条 [12, 40] 序列做水平镜像增强（翻转 x 坐标并交换左右关键点）"""
    out = seq.copy()
    # 翻转 17 个关键点的 dx
    for k in range(17):
        out[:, k * 2] = -out[:, k * 2]
    # 交换左右关键点
    for l_idx, r_idx in COCO_FLIP_PAIRS:
        l_xy = out[:, l_idx * 2 : l_idx * 2 + 2].copy()
        out[:, l_idx * 2 : l_idx * 2 + 2] = out[:, r_idx * 2 : r_idx * 2 + 2]
        out[:, r_idx * 2 : r_idx * 2 + 2] = l_xy
    # 翻转球 dx 和篮筐方向 dir_rim_x
    out[:, 34] = -out[:, 34]
    out[:, 37] = -out[:, 37]
    return out


def load_jsonl_dataset(path: str) -> Tuple[np.ndarray, np.ndarray]:
    xs: List[np.ndarray] = []
    ys: List[float] = []
    with open(path, "r", encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            item = json.loads(line)
            feat = np.asarray(item["features"], dtype=np.float32)
            if feat.size != SEQ_LEN * FEAT_DIM:
                continue
            xs.append(feat.reshape(SEQ_LEN, FEAT_DIM))
            ys.append(float(item["label"]))
    if not xs:
        raise ValueError(f"数据集 {path} 中没有有效样本")
    return np.stack(xs, axis=0), np.asarray(ys, dtype=np.float32)


def generate_synthetic_dataset(num_samples: int = 2000, seed: int = 42) -> Tuple[np.ndarray, np.ndarray]:
    """
    基于篮球投篮运动学先验生成合成数据集（正样本：跳投/原地投篮/上篮；
    负样本：举手封盖、背对篮筐防守、站立旁观、低位运球），用于验证训练与 CoreML 导出闭环。
    """
    rng = np.random.default_rng(seed)
    xs = np.zeros((num_samples, SEQ_LEN, FEAT_DIM), dtype=np.float32)
    ys = np.zeros((num_samples,), dtype=np.float32)
    ts = np.linspace(-0.55, 0.25, SEQ_LEN)

    for i in range(num_samples):
        is_shot = i % 2 == 0
        ys[i] = 1.0 if is_shot else 0.0
        rim_dir_x = 1.0 if rng.random() > 0.5 else -1.0
        rim_dir_y = rng.uniform(-0.6, -0.2)
        rim_norm = math.hypot(rim_dir_x, rim_dir_y)
        dir_x, dir_y = rim_dir_x / rim_norm, rim_dir_y / rim_norm

        neg_type = int(rng.integers(0, 4))  # 0=背对防守, 1=滞后举手封盖, 2=站立旁观, 3=运球

        for t_idx, t in enumerate(ts):
            f = xs[i, t_idx]
            # 基础躯干：肩 y≈-0.25, 髋 y≈0.08, 膝 y≈0.28, 踝 y≈0.46
            f[5 * 2 : 5 * 2 + 2] = [-0.10, -0.25]
            f[6 * 2 : 6 * 2 + 2] = [0.10, -0.25]
            f[11 * 2 : 11 * 2 + 2] = [-0.08, 0.08]
            f[12 * 2 : 12 * 2 + 2] = [0.08, 0.08]
            f[13 * 2 : 13 * 2 + 2] = [-0.08, 0.28]
            f[14 * 2 : 14 * 2 + 2] = [0.08, 0.28]
            f[15 * 2 : 15 * 2 + 2] = [-0.08, 0.46]
            f[16 * 2 : 16 * 2 + 2] = [0.08, 0.46]
            f[37], f[38] = dir_x, dir_y

            if is_shot:
                # 面向篮筐
                f[0], f[1] = 0.06 * rim_dir_x, -0.38
                # 投篮进度 p ∈ [0, 1]：t=-0.35 蓄力 -> t=0 出手 -> t>0 压腕跟随
                p = float(np.clip((t + 0.35) / 0.35, 0.0, 1.0))
                elbow_x = (0.12 + 0.08 * p) * rim_dir_x
                elbow_y = -0.10 - 0.22 * p
                wrist_x = (0.12 + 0.16 * p) * rim_dir_x
                wrist_y = -0.20 - 0.32 * p
                f[8 * 2 : 8 * 2 + 2] = [elbow_x, elbow_y]
                f[10 * 2 : 10 * 2 + 2] = [wrist_x, wrist_y]
                f[7 * 2 : 7 * 2 + 2] = [-0.10 * rim_dir_x, elbow_y + 0.04]
                f[9 * 2 : 9 * 2 + 2] = [0.04 * rim_dir_x, wrist_y + 0.05]

                # 球从手腕附近起飞并朝篮筐飞出
                if t <= 0.02:
                    f[34] = wrist_x + rng.normal(0, 0.04)
                    f[35] = wrist_y - 0.05 + rng.normal(0, 0.04)
                    f[36] = 1.0
                else:
                    f[34] = wrist_x + dir_x * (t * 2.2)
                    f[35] = wrist_y - 0.05 + dir_y * (t * 2.2)
                    f[36] = 1.0 if rng.random() > 0.15 else 0.0

                # 起跳曲线（t=0 附近最高）
                jump_peak = rng.uniform(0.05, 0.25)
                f[39] = max(0.0, jump_peak * math.exp(-((t / 0.22) ** 2)))
            else:
                if neg_type == 0:
                    # 背对篮筐举手防守
                    f[0], f[1] = -0.06 * rim_dir_x, -0.38
                    f[8 * 2 : 8 * 2 + 2] = [-0.14 * rim_dir_x, -0.32]
                    f[10 * 2 : 10 * 2 + 2] = [-0.18 * rim_dir_x, -0.46]
                    f[34], f[35], f[36] = rng.uniform(-0.8, 0.8), rng.uniform(-0.8, -0.1), 1.0
                    f[39] = rng.uniform(0.0, 0.04)
                elif neg_type == 1:
                    # 滞后举手封盖（t > 0.10 才起跳伸手）
                    p = float(np.clip((t - 0.05) / 0.20, 0.0, 1.0))
                    f[0], f[1] = -0.05 * rim_dir_x, -0.38
                    f[8 * 2 : 8 * 2 + 2] = [-0.10 * rim_dir_x, -0.10 - 0.20 * p]
                    f[10 * 2 : 10 * 2 + 2] = [-0.12 * rim_dir_x, -0.15 - 0.35 * p]
                    f[34], f[35], f[36] = rng.uniform(-0.5, 0.5), -0.6, 1.0
                    f[39] = 0.18 * p
                elif neg_type == 2:
                    # 站立旁观（手垂在髋部）
                    f[0], f[1] = 0.02 * rim_dir_x, -0.38
                    f[8 * 2 : 8 * 2 + 2] = [0.12, -0.05]
                    f[10 * 2 : 10 * 2 + 2] = [0.12, 0.12]
                    f[34], f[35], f[36] = rng.uniform(-1.5, 1.5), rng.uniform(-1.0, 0.2), 0.5
                    f[39] = 0.0
                else:
                    # 运球（手与球在腰髋以下）
                    f[0], f[1] = 0.05 * rim_dir_x, -0.35
                    f[8 * 2 : 8 * 2 + 2] = [0.14 * rim_dir_x, 0.02]
                    f[10 * 2 : 10 * 2 + 2] = [0.18 * rim_dir_x, 0.18 + 0.08 * math.sin(t * 15)]
                    f[34], f[35], f[36] = 0.20 * rim_dir_x, 0.26, 1.0
                    f[39] = 0.0

            # 注入关键点检测抖动噪声
            f[:34] += rng.normal(0, 0.025, size=34).astype(np.float32)

    return xs, ys


def train_and_export(
    xs: np.ndarray,
    ys: np.ndarray,
    output_path: str,
    epochs: int = 25,
    batch_size: int = 64,
    lr: float = 1e-3,
    augment_flip: bool = True,
) -> None:
    rng = np.random.default_rng(42)
    perm = rng.permutation(len(xs))
    xs, ys = xs[perm], ys[perm]

    split = max(1, int(len(xs) * 0.85))
    x_train, y_train = xs[:split], ys[:split]
    x_val, y_val = xs[split:], ys[split:]

    if augment_flip:
        flipped = np.stack([horizontal_flip_sequence(s) for s in x_train], axis=0)
        x_train = np.concatenate([x_train, flipped], axis=0)
        y_train = np.concatenate([y_train, y_train], axis=0)

    train_loader = DataLoader(
        TensorDataset(torch.from_numpy(x_train), torch.from_numpy(y_train).unsqueeze(1)),
        batch_size=batch_size,
        shuffle=True,
    )
    val_x = torch.from_numpy(x_val)
    val_y = torch.from_numpy(y_val).unsqueeze(1)

    model = ShootingAction1DCNN()
    optimizer = torch.optim.AdamW(model.parameters(), lr=lr, weight_decay=1e-3)
    criterion = nn.BCELoss()

    for epoch in range(1, epochs + 1):
        model.train()
        total_loss = 0.0
        for bx, by in train_loader:
            optimizer.zero_grad()
            pred = model(bx)
            loss = criterion(pred, by)
            loss.backward()
            optimizer.step()
            total_loss += loss.item() * len(bx)

        if epoch == 1 or epoch % 5 == 0 or epoch == epochs:
            model.eval()
            with torch.no_grad():
                val_pred = model(val_x)
                val_acc = ((val_pred >= 0.5).float() == val_y).float().mean().item()
            print(f"[Epoch {epoch:02d}/{epochs}] train_loss={total_loss / len(x_train):.4f}  val_acc={val_acc:.4f}")

    # 导出 CoreML .mlpackage
    model.eval()
    example_input = torch.zeros(1, SEQ_LEN, FEAT_DIM, dtype=torch.float32)
    traced = torch.jit.trace(model, example_input)

    mlmodel = ct.convert(
        traced,
        inputs=[ct.TensorType(name="pose_sequence", shape=(1, SEQ_LEN, FEAT_DIM), dtype=np.float32)],
        outputs=[ct.TensorType(name="shooting_prob", dtype=np.float32)],
        minimum_deployment_target=ct.target.macOS15,
        convert_to="mlprogram",
    )
    mlmodel.short_description = "HighlightMoment lightweight 1D-CNN basketball shooting action classifier"

    os.makedirs(os.path.dirname(os.path.abspath(output_path)), exist_ok=True)
    mlmodel.save(output_path)
    print(f"✅ 已导出 CoreML 模型: {output_path}")

    # CoreML 端到端前向自检
    loaded = ct.models.MLModel(output_path)
    out = loaded.predict({"pose_sequence": x_val[:1].astype(np.float32)})
    prob = float(np.asarray(out["shooting_prob"]).reshape(-1)[0])
    print(f"✅ CoreML 自检通过: shooting_prob={prob:.4f} (label={int(y_val[0])})")


def main() -> None:
    parser = argparse.ArgumentParser(description="Train & export lightweight CoreML shooting action classifier")
    parser.add_argument("--dataset", type=str, default=None, help="JSONL 训练数据路径")
    parser.add_argument("--bootstrap-synthetic", action="store_true", help="使用合成运动学先验数据训练（验证闭环）")
    parser.add_argument("--output", type=str, default="shooting_action.mlpackage", help="输出 .mlpackage 路径")
    parser.add_argument("--epochs", type=int, default=25, help="训练轮数")
    args = parser.parse_args()

    if args.dataset:
        xs, ys = load_jsonl_dataset(args.dataset)
        print(f"加载真实数据集: {len(xs)} 条样本 (正样本={int(ys.sum())}, 负样本={int((1 - ys).sum())})")
    elif args.bootstrap_synthetic:
        xs, ys = generate_synthetic_dataset(num_samples=2000)
        print(f"生成合成运动学数据集: {len(xs)} 条样本")
    else:
        raise SystemExit("请指定 --dataset <path.jsonl> 或 --bootstrap-synthetic")

    train_and_export(xs, ys, output_path=args.output, epochs=args.epochs)


if __name__ == "__main__":
    main()
