# 模型与权重

本目录保存 App 历史与当前使用的检测模型，方便回退、对比和追溯重训来源。
每个模型的训练权重（`.pt`）、CoreML 产物（`.mlpackage`）与 ONNX 导出（`.onnx`，供 CLI / ONNX 推理使用）一起提交，文件名除扩展名外保持一致。

## 命名规范

```text
yolo26s_<类别数>cls_<训练批次>_<日期>.pt
yolo26s_<类别数>cls_<训练批次>_<日期>.mlpackage
yolo26s_<类别数>cls_<训练批次>_<日期>.onnx
```

| 部分 | 说明 |
|---|---|
| `yolo26s` | 基础网络与输入尺寸：YOLO26s，640×640 |
| `3cls` / `4cls` | 类别数。3 类：`0 basketball` / `1 rim` / `2 person`；4 类在上述基础上增加 `hoop`（篮筐 + 篮网分区）；2 类模型写 `2cls` |
| `legacy` / `mix` / `multiangle` / `v2` | 训练批次代号。`legacy` = 历史篮底数据集；`mix` = 新机位 + 篮底混合数据集；`multiangle` = 多机位抽样数据集；`v2` = 4 类多尺度近景增强数据集 |
| `日期` | 训练 / 导出的日期，`YYYYMMDD` |
| `.pt` | Ultralytics 训练权重，可直接继续微调或重新导出 |
| `.mlpackage` | 导出给 App 的 CoreML 模型（`nms=True`、FP16，输出 `[1,300,6]`） |
| `.onnx` | 导出给 CLI / ONNX Runtime 的 ONNX 模型 |

## 当前清单

| 模型 | 训练数据 | val mAP50 | 状态 |
|---|---|---|---|
| `yolo26s_4cls_v2_20261222` | `~/HighlightMomentData/train/finetune-4cls-v2`（4,874 训练 incl. 800 近景裁剪放大 / 484 验证；4 类多尺度，640×640） | 总体 0.918（ball 0.756 / rim 0.961 / person 0.975 / hoop 0.981） | **当前内置**（v0.5.7 起替换 App，v0.5.8 随 master 发布；CLI 已同步切换并对齐 hoop-first 与动态机位） |
| `yolo26s_4cls_multiangle_20261222` | `~/HighlightMomentData/train/finetune-4cls-multiangle`（已归档；1,230 训练 / 196 验证；`finetune-1213-mix` + E-BARD 抽样） | 总体 0.914（ball 0.760 / rim 0.948 / person 0.966 / hoop 0.980） | 保留回退 |
| `yolo26s_3cls_mix_20261213` | `~/HighlightMomentData/train/finetune-1213-mix`（430 训练 / 76 验证） | 新机位 0.885 / 篮底 0.978 / 混合 0.952 | v0.5.2 内置，保留回退 |
| `yolo26s_3cls_legacy_20260305` | `~/Desktop/历史篮球/20260111bak2` | 篮底 val 0.988（旧口径，未在当前验证集复测） | v0.5.1 及之前的旧模型，保留回退 |

校验值：

| 文件 | sha256 |
|---|---|
| `yolo26s_4cls_v2_20261222.pt` | `39cd5a06c7c4280b3ed906036997537a92262f1ecd26cfd9b838446bddbe4a6f` |
| `yolo26s_4cls_v2_20261222.mlpackage` 的 `weight.bin` | `85876e4e92e9f4296c82e1b6d04dcae0a85db2ac24b35110cc97a9770b699ec2` |
| `yolo26s_4cls_v2_20261222.onnx` | `fcfc669a97b7f74c6a40e89cccb749e0e9b32afe2d3fdb70bddc7801a230ec34` |
| `yolo26s_4cls_multiangle_20261222.pt` | `d5a812bde7b205580fb10200657e0a16dd1358322bef7f047ee092f9b34874d1` |
| `yolo26s_4cls_multiangle_20261222.mlpackage` 的 `weight.bin` | `5ec7dc4ec79a7556d9f35fb7e63168e5e0b0361bb60556033153ac2ff28d40b4` |
| `yolo26s_4cls_multiangle_20261222.onnx` | `fa06f2d943f7dc2c464a0918b794b62ab6d0197ff13238abae3229a27e7f63fe` |
| `yolo26s_3cls_mix_20261213.pt` | `5ae6c38e13a0f509701ac6dd2ae72506b2f5883e0a9d22a7e251bc20b6c40651` |
| `yolo26s_3cls_mix_20261213.mlpackage` 的 `weight.bin` | `780ebb28603a92d9f2d71d73666b5452dc327a1079be32bd6acdb0af62c3ba09` |
| `yolo26s_3cls_legacy_20260305.pt` | `30daffced957fda7ff3737f389bc5d35773e7b29cd36044e3e959301bb2b2abc` |
| `yolo26s_3cls_legacy_20260305.mlpackage` 的 `weight.bin` | `2a50fc3e86138b3db9da25daac741d1eeb7b3678c275c8d9a2b8dfd20947cc09` |

## 与 App 的对应关系

App 固定从 `HighlightMoment/Resources/best.mlpackage` 加载模型（`modelName: "best"`，见 `ProcessingViewModel.swift`）。
`Resources/best.mlpackage` 是部署副本，内容必须与 `models/` 中某个 `.mlpackage` 完全一致。

切换模型时先同步目录（`ditto` 会整体替换，避免残留旧文件）：

```bash
rm -rf HighlightMoment/Resources/best.mlpackage
ditto models/yolo26s_3cls_mix_20261213.mlpackage HighlightMoment/Resources/best.mlpackage
```

回退旧模型把文件名换成 `yolo26s_3cls_legacy_20260305.mlpackage` 即可。改完后跑一遍 `swift test` 和一段真实录像，确认事件数没有明显变化。

## 新增模型

1. 按命名规范把 `.pt`、`.mlpackage`（以及需要给 CLI 用的 `.onnx`）放到本目录；
2. 在本页「当前清单」「校验值」补一行（`shasum -a 256`）；
3. 同步到 `HighlightMoment/Resources/best.mlpackage`；
4. 归档与部署副本一起提交，提交信息注明训练数据与 val 指标。
