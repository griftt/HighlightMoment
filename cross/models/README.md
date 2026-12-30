# ClipHoop 跨端静态图 ONNX 模型资产

本目录维护 ClipHoop 跨端（Windows DirectML + Android NNAPI/XNNPACK + macOS CoreML/CPU）使用的 5 套静态图 ONNX 模型契约（`manifest.json`）。大体积 `.onnx` 与中间 `.pt`/`.pth` 权重文件由 `.gitignore` 忽略，本地统一输出到 `cross/models/artifacts/` 供 `cliphoop-core` / `cliphoop-cli` 复用。

## 一、一键导出与校验

在已安装 PyTorch / Ultralytics / Transformers / TorchReID / ONNX / ONNXRuntime / CoreMLTools 的 Python 环境（本机为 `conda` `ballyolo`）下运行：

```bash
# 导出全部 5 个模型（FP32 + FP16）并执行算子体检 + CoreML 实帧/裁片数值对齐校验
/opt/anaconda3/envs/ballyolo/bin/python cross/scripts/export_models.py --all --verify

# 单独重导某一模型
/opt/anaconda3/envs/ballyolo/bin/python cross/scripts/export_models.py --model yolo26s_4cls_v2 --verify

# 仅校验本地 artifacts/ 与 manifest.json 一致性
/opt/anaconda3/envs/ballyolo/bin/python cross/scripts/export_models.py --verify
```

## 二、全内置 FP16 打包清单与实测校验数据

所有模型均满足：
- **静态图 opset 17**，`io_tensor_dtype = float32`（FP16 模型内部权重/计算为半精度、输入输出张量保持 `float32`，便于 Rust `ort` 统一喂入）；
- **0 个禁用动态算子**（`NonZero = 0`、`NonMaxSuppression = 0`、`GatherND = 0`、`ScatterND = 0`），避免 DirectML / NNAPI 图切分与 CoreML 0 检出崩溃；
- **Android 串行加载顺序**：`yolo26s` → 释放 → `yolo11n-pose` → 释放 → `yolo11n-seg` → 释放 → `osnet` → 释放 → `dinov2`（单阶段模型体积峰值 `41.44 MB`）。

基于 6 张真实球赛帧（`TC01` / `1124` / `mine` 跨 3 机位）与 8 张真实球员裁片，对比 `HighlightMoment/Resources/*.mlpackage`（CoreML `CPU_ONLY` 参考）实测结果：

| 模型 | 用途 | 输入 → 输出 | 预处理契约 | FP32 体积 | **FP16 体积（内置）** | 禁用算子 | 实测对齐指标（FP16 vs CoreML） |
| :--- | :--- | :--- | :--- | ---: | ---: | :---: | :--- |
| `yolo26s_4cls_v2` | 进球/篮筐/人/整框检测（4 类） | `[1,3,640,640]` → `[1,8,8400]` | RGB `0..1`，黑边居中 letterbox；Rust 侧 NMS | 36.39 MB | **18.26 MB** | `0` | 匹配 **100%**（42/42），mean IoU **0.9792**（FP32 `0.9806`），conf 差 `0.0029` |
| `dinov2_vits14` | 球员 ReID 基础视觉特征 | `[1,3,224,224]` → `[1,768]` | RGB `0..1`，拉伸缩放；图内烘焙 ImageNet 归一化与 `[CLS\|\|MeanPatch]` L2 | 82.62 MB | **41.44 MB** | `0` | 8 裁片 mean cos **0.999802**（min `0.999764`，vs ANE `0.999920`） |
| `osnet_x1_0_msmt17` | 球员 ReID 行人特征 | `[1,3,256,128]` → `[1,512]` | RGB `0..1`，拉伸缩放（`W=128,H=256`）；图内烘焙 ImageNet 归一化与 L2；Rust 侧水平翻转 TTA | 8.40 MB | **4.28 MB** | `0` | 8 裁片 mean cos **0.999939**（min `0.999916`，vs ANE `0.999349`） |
| `yolo11n-pose` | 射手 17 关键点姿态估计 | `[1,3,640,640]` → `[1,56,8400]` | RGB `0..1`，拉伸缩放；Rust 侧 NMS (`conf=0.20, iou=0.45`) | 11.30 MB | **5.71 MB** | `0` | 匹配 **100%**（19/19），mean box IoU **0.9910**，关键点均值误差 **0.42px@640** |
| `yolo11n-seg` | 人体实例分割（替代 Apple Vision） | `[1,3,384,384]` → `[1,116,3024]` + `[1,32,96,96]` | RGB `0..1`，黑边居中 letterbox；筛 COCO `cls=0`，按 `selectCenterInstance` 选主实例并填中性灰 `RGB(115,115,115)` | 11.12 MB | **5.62 MB** | `0` | 8/8 真实裁片全部命中中心人像（cov `0.207`, offset `0.026`），FP16 vs FP32 mask IoU **0.9996** |
| **合计** | **全套 5 模型** | — | — | **149.83 MB** | **75.31 MB** | **全 0** | **FP16 体积减半，精度与 FP32/CoreML 几乎无损** |

## 三、关键导出说明

1. **`yolo26s_4cls_v2` 去 `one2one` 与 `nms=False`**：`models/yolo26s_4cls_v2_20261222.pt` 同时包含 `one2many` 与 `one2one` 权重，App 原生 `best.mlpackage` 使用的是 `one2many` Detect 头。脚本在 `fuse()` 前剥离 `one2one_cv2`/`one2one_cv3`，确保在 Ultralytics 8.4.2 与 8.4.236 下均稳定导出纯静态 `[1,8,8400]`。
2. **`osnet_x1_0_msmt17` 权重核对**：`torchreid` 内置两份 MSMT17 链接，实测 `112EMUfBPYeYg70w-syK6V6Mx8-Qb9Q1M` 与 `HighlightMoment/Resources/osnet_x1_0_msmt17.mlpackage` 为同一权重（`CPU_ONLY` 余弦 `0.999939`），已固定写入导出脚本。
3. **FP16 转换保护与拓扑排序**：`convert_to_fp16` 保留 `LayerNormalization`、`ReduceMean`、`ReduceL2`、`Sqrt`、`Pow`、`Softmax` 为 FP32 避免 ViT/L2 精度退化，并在转换后执行 Kahn 拓扑排序以修复 `ort_fp16` 将 `graph_input_cast_*` 追加在尾端导致 `onnx.checker` 报错的问题。
