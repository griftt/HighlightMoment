# 模型与权重

本目录保存 App 历史与当前使用的检测模型，方便回退、对比和追溯重训来源。
每个模型的训练权重（`.pt`）和 CoreML 产物（`.mlpackage`）成对提交，文件名除扩展名外保持一致。

## 命名规范

```text
yolo26s_<类别数>cls_<训练批次>_<日期>.pt
yolo26s_<类别数>cls_<训练批次>_<日期>.mlpackage
```

| 部分 | 说明 |
|---|---|
| `yolo26s` | 基础网络与输入尺寸：YOLO26s，640×640 |
| `3cls` | 类别数。当前模型均为 3 类：`0 basketball` / `1 rim` / `2 person`；2 类模型写 `2cls` |
| `legacy` / `mix` | 训练批次代号。`legacy` = 历史篮底数据集；`mix` = 新机位 + 篮底混合数据集 |
| `日期` | 训练 / 导出的日期，`YYYYMMDD` |
| `.pt` | Ultralytics 训练权重，可直接继续微调或重新导出 |
| `.mlpackage` | 导出给 App 的 CoreML 模型（`nms=True`、FP16，输出 `[1,300,6]`） |

## 当前清单

| 模型 | 训练数据 | val mAP50 | 状态 |
|---|---|---|---|
| `yolo26s_3cls_mix_20261213` | `~/Desktop/篮球/finetune-1213-mix`（430 训练 / 76 验证） | 新机位 0.885 / 篮底 0.978 / 混合 0.952 | **v0.5.2 起内置** |
| `yolo26s_3cls_legacy_20260305` | `~/Desktop/历史篮球/20260111bak2` | 篮底 val 0.988（旧口径，未在当前验证集复测） | v0.5.1 及之前的旧模型，保留回退 |

校验值：

| 文件 | sha256 |
|---|---|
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

1. 按命名规范把 `.pt` 和 `.mlpackage` 放到本目录；
2. 在本页「当前清单」「校验值」补一行（`shasum -a 256`）；
3. 同步到 `HighlightMoment/Resources/best.mlpackage`；
4. 两处一起提交，提交信息注明训练数据与 val 指标。
