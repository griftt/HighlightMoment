#!/usr/bin/env python3
"""导出 facebook/dinov2-small 为 CoreML (.mlpackage, FP16) 供 HighlightMoment 本地球员 ReID 融合使用。"""

import os
import sys
import torch
import torch.nn as nn
import torch.nn.functional as F
import coremltools as ct
from transformers import AutoModel


class DINOv2ReIDWrapper(nn.Module):
    """输入 [1, 3, 224, 224]（数值范围 0..1 RGB），输出 L2 归一化的 768 维 [CLS || MeanPatch] 特征向量。"""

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
    """将 DINOv2 的动态 bicubic 位置编码预计算并固化为固定 224x224 常量，避免 CoreML 不支持 upsample_bicubic2d。"""
    emb = backbone.embeddings
    with torch.no_grad():
        dummy_patches = torch.zeros(1, 1 + (height // 14) * (width // 14), backbone.config.hidden_size)
        fixed_pos = emb.interpolate_pos_encoding(dummy_patches, height, width).detach().clone()
    emb.position_embeddings = nn.Parameter(fixed_pos, requires_grad=False)

    def _fixed_interpolate(embeddings: torch.Tensor, h: int, w: int) -> torch.Tensor:
        return emb.position_embeddings

    emb.interpolate_pos_encoding = _fixed_interpolate


def main():
    model_id = "facebook/dinov2-small"
    repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out_path = os.path.join(repo_root, "HighlightMoment", "Resources", "dinov2_vits14.mlpackage")

    print(f"Loading {model_id} from local HuggingFace cache...")
    backbone = AutoModel.from_pretrained(model_id, local_files_only=True, attn_implementation="eager")
    backbone.eval()

    dummy = torch.rand(1, 3, 224, 224, dtype=torch.float32)
    with torch.no_grad():
        orig_wrapper = DINOv2ReIDWrapper(backbone)
        orig_out = orig_wrapper(dummy)

    bake_fixed_pos_embeddings(backbone, 224, 224)
    wrapper = DINOv2ReIDWrapper(backbone)
    wrapper.eval()

    with torch.no_grad():
        ref_out = wrapper(dummy)
        max_diff = (orig_out - ref_out).abs().max().item()
        print(f"PyTorch output shape: {tuple(ref_out.shape)}, L2 norm: {ref_out.norm().item():.5f}, baked max_diff: {max_diff:.2e}")
        assert max_diff < 1e-5, f"Position embedding baking mismatch: {max_diff}"

        traced = torch.jit.trace(wrapper, dummy)

    print("Converting traced module to CoreML MLProgram (FP16)...")
    mlmodel = ct.convert(
        traced,
        convert_to="mlprogram",
        compute_precision=ct.precision.FLOAT16,
        minimum_deployment_target=ct.target.macOS13,
        inputs=[
            ct.ImageType(
                name="image",
                shape=(1, 3, 224, 224),
                scale=1.0 / 255.0,
                color_layout=ct.colorlayout.RGB,
            )
        ],
        outputs=[ct.TensorType(name="embedding")],
    )

    mlmodel.short_description = "DINOv2-Small (ViT-S/14) CLS+MeanPatch 768-d L2-normalized visual ReID embedding"
    mlmodel.author = "HighlightMoment / Meta AI DINOv2"

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    mlmodel.save(out_path)
    print(f"Saved CoreML model to: {out_path}")


if __name__ == "__main__":
    main()
