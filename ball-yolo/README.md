# ball-yolo

篮球检测模型的**训练工作台**。这里做模型侧的事：采集数据、标注、训练、导出 CoreML、在真实录像上验证。

它**不是**主应用。主应用在 `../HighlightMoment/`，怎么用、怎么剪集锦见 [根目录 README](../README.md)。

> ⚠️ **许可与商用限制**
>
> 本目录的训练代码依赖 [Ultralytics](https://github.com/ultralytics/ultralytics)（**AGPL-3.0**）。用其代码/权重训练出的模型及导出产物同样受 Ultralytics 的许可约束。
>
> - 本目录仅供**学习和研究**使用，**不得用于商业用途**
> - 商用须自行取得 Ultralytics 的商业授权
> - 根目录 [LICENSE](../LICENSE)（PolyForm Noncommercial 1.0.0）不改变这一限制

> **想直接上手训练 → 看 [训练指南.md](训练指南.md)**，那是从抽帧到换进 App 的完整步骤。
> 本文只是目录里每个东西是干嘛的。

---

## 目录结构

```
ball-yolo/
├── data_handler/           # 数据准备
│   ├── datacut.py          #   单视频抽帧工具
│   ├── datacut_multi.py    #   多视频抽帧工具
│   ├── auto_annotate_person.py  # 人物自动标注辅助
│   └── merge_instant.py    #   快速合并生成的剪辑
├── check/                  # 检测与判定调试
│   ├── check.py            #   基础检测检查
│   ├── check_person.py     #   人物检测检查
│   ├── check_shoot.py      #   进球判定诊断（逐帧看球/筐/人）
│   └── checkosnet.py       #   实验遗留
├── best7.0.py              # 当前主入口：批量检测 + 自动剪辑
├── best_train_yolo26s.py        # 2 类训练（basketball / rim）
├── best_train_yolo26s_person.py # 3 类训练（+ person，实验向）
├── exportml.py             # 训练好的 .pt 导出 CoreML
├── convert_model.py        # 导出 ONNX / TFLite（Flutter/Android）
├── mlcheck.py              # 模型转换检查
├── validate_labels.py      # 标注可视化校验
├── video_split.py          # 大视频对半拆分
├── video_player_with_delete.py  # 回看/人工筛素材
├── goal_detection_debug.py      # 进球判定调试
├── goal_detection_diagnostic.py # 进球判定诊断
├── runs/                   # 训练与推理输出（生成物，非源码）
├── requirements.txt
├── 进球检测方案对比.md      # 判定方案调研
└── 训练指南.md             # ⭐ 训练完整流程
```

## 最短工作流

1. `data_handler/datacut.py` 抽帧
2. LabelImg 标注：`0 = basketball`、`1 = rim`（3 类加 `2 = person`）
3. `validate_labels.py` 校验标注
4. `best_train_yolo26s.py` 训练
5. 看 `runs/train/*/results.png` 的 mAP50，再用 `best7.0.py` 跑真实录像验证
6. `exportml.py` 导出 CoreML，覆盖到 `HighlightMoment/Resources/best.mlpackage`
7. （可选）`best7.0.py` 直接批量检测 + 剪辑，`data_handler/merge_instant.py` 合并片段

每一步的配置开关、参数含义、排错见 [训练指南.md](训练指南.md)。

## 环境

```bash
cd ball-yolo
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
brew install ffmpeg        # 裁剪/合并片段需要
```

核心依赖：`ultralytics`、`opencv-python`、`torch`、`torchvision`、`numpy`、`tqdm`、`psutil`。

## 这个目录的现实情况

- 脚本里默认写死了 `/Users/grifftwu/Desktop/...` 绝对路径，但**支持环境变量覆盖**（`HM_VIDEO`、`HM_DATASET_DIR`、`HM_PT_MODEL` 等，见[训练指南](训练指南.md#环境变量速查)），不改脚本也能跑。
- 脚本按版本迭代命名（`best7.0.py`），不是稳定 API。
- `runs/` 是输出目录，体积大，不是核心源码。

## 相关文档

- [训练指南.md](训练指南.md) —— 抽帧 / 标注 / 训练 / 看效果 / 导出
- [WORKFLOW.md](WORKFLOW.md) —— 旧版完整流程，参数解释较细，但部分脚本名已过时，以训练指南为准
- [进球检测方案对比.md](进球检测方案对比.md) —— 判定逻辑调研
