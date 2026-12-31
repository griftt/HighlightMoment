# HighlightMoment

[简体中文](README.md) · **[English](README.en.md)**

> 把一整场篮球录像丢进去，自动剪出所有进球，并按进球人分好组。

**源码公开 · 禁止商用 · 默认全程本地运行 · 视频不上传**

[![CI](https://github.com/griftt/HighlightMoment/actions/workflows/ci.yml/badge.svg)](https://github.com/griftt/HighlightMoment/actions/workflows/ci.yml)
[![请作者喝咖啡](https://img.shields.io/badge/%E2%98%95-%E8%AF%B7%E4%BD%9C%E8%80%85%E5%96%9D%E5%92%96%E5%95%A1-orange)](#请作者喝咖啡)

## 📥 安装（首次打开必看）

1. 下载 [最新版 DMG](https://github.com/griftt/HighlightMoment/releases/latest)
2. 打开 DMG，把 `HighlightMoment` 拖进 `Applications` 文件夹
3. 第一次打开如果提示「无法验证开发者」，打开 **系统设置 → 隐私与安全性**，在「安全性」区域点 **「仍要打开」**

![系统设置 → 隐私与安全性 → 仍要打开](docs/assets/install-gatekeeper.png)

> 本项目没有付费 Apple 开发者账号，安装包未做公证，macOS 首次打开会拦截一次；放行一次后即可正常使用。
> 也可以在终端执行一次：
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/HighlightMoment.app
> ```

---

![四步出片](promo/design-demos/promo/flow.png)

---

本 README 分两部分：

- **第一部分 · 使用** —— 只想用来剪集锦，装好直接用，看这部分就够了。
- **第二部分 · 训练** —— 想重训模型、适配自己的机位或球场，看这部分。

---

# 第一部分 · 使用

## 下载安装

**[⬇️ 下载最新版](https://github.com/griftt/HighlightMoment/releases/latest)** · macOS 15.0+ · Intel / Apple Silicon 通用 · 内置更新检查

安装步骤见开头的 **安装（首次打开必看）**。不想下载编译好的包，也可以从源码运行，见下方 [从源码运行](#从源码运行)。

### 免费安装 AI Agent Skill（`cliphoop-cli`，macOS / Windows）

如果想在 **Claude Code / Cursor / Codex / Antigravity** 等 AI Agent 中用自然语言驱动免 Python 单文件 Rust CLI（`cliphoop`）检测进球、按球员分组并剪辑导出，可通过 `skills.sh` 一键免费安装：

```bash
npx skills add griftt/HighlightMoment --skill cliphoop-cli
```

安装完成后按 [skills/cliphoop-cli/INSTALL.md](skills/cliphoop-cli/INSTALL.md) 运行一键脚本从 GitHub Releases（`releases/latest/download/`）下载单文件 CLI，再执行 `cliphoop models download --json` 下载 5 个 FP16 ONNX 模型即可使用。

## 它解决什么问题

打完一场球，群里都在等集锦。1 小时的录像要剪出十几个进球，得从头拖到尾，剪完天都亮了。

这个工具把这一步省掉：整场录像丢进去，它自己找篮筐、判断进没进、把进球切成片段，还会按进球人分好组；你只在审核台里确认一下就出片。

## 界面速览

| 精彩库 · 按场次管理 | AI 工作台 · 实时进度 |
|---|---|
| ![精彩库](screenshots/library.jpg) | ![AI 工作台](screenshots/dashboard.jpg) |

## 使用流程（四步出片）

### 1. 导入视频

打开 App，把整场录像拖进窗口，或点击选择文件。

- 支持一次拖入多个 **MP4 / MOV**，按顺序连续处理（大疆分段视频可直接全选，并自动继承篮筐位置）
- 导入前会显示「画面方向与预览」：如果机位是倒吸在篮架上的（画面倒立），点 **旋转 180°**
- 非标准/斜角机位支持 **手动多帧标注篮筐**（可自由缩放，多帧中位数合并）
- 只想剪某一段？打开 **仅分析指定时间段**，填入起止时间

### 2. 等待自动分析

点「开始分析」后，App 依次走过三个阶段，实时显示进度与日志：

1. **校准中** —— 开局自动锁定篮筐位置（前 30 帧取中位数，之后不再重复找筐）
2. **检测中** —— 逐帧追踪篮球，按「进框 + 穿网」双阶段判定每个进球
3. **剪辑中** —— 每个进球按「前 4 秒 / 后 2 秒」自动切出（时长可在设置里改）

过程中可随时 **暂停 / 继续 / 终止**，顶部悬浮岛实时展示阶段与进度。已切出的高光会实时出现在结果区，点击即可预览。

### 3. 审核与分球员

分析完成后按 **场次** 汇总到精彩库：顶部是「继续上次 · N 待确认」的快捷入口，下面每场显示进球数、球员数与待确认数，点 **进入审核** 打开单场审核台。

![审核台 · 球员分组](screenshots/review-desk.jpg)

左侧是播放器与底部胶片条，右侧是 **球员** 面板：

- 识别出的进球人自动聚类成球员头像分组，拿不准的片段归入 **球员待确认**，可以逐个核对
- `↑` `↓` 上一球 / 下一球，`←` `→` 快退 / 快进 2 秒，`Space` 播放暂停，点倍速按钮在 `1× → 1.5× → 2×` 间切换
- `1–9` 把当前片段分配给第 N 位球员，`0` 清除归属，`N` 新增球员
- `M` 后再按数字键，把当前球员合并进另一位；`X` 排除片段，`↩` 确认并下一球
- `⌘Z` 撤销，`⌘R` 重新识别进球人，`⌘E` 合并导出片段，`?` 查看全部快捷键
- 场次支持重命名；删除一个球员分组不会删视频，原有片段会回到「待确认」等待重新分配

### 4. 导出

点右上角 **导出本场**，选一种方式：

| 方式 | 适合 |
|---|---|
| **每段单独导出** | 一段一个文件，方便自己再挑再剪 |
| **整场合并** | 按时间顺序拼成一条完整集锦 |
| **按球员导出** | 每位球员合成一条，按球员命名，直接发给本人 |

导出会新建一个以场次命名的目录，不会覆盖同名旧文件。**待确认** 与 **已排除** 的片段不会被导出；源视频已丢失的片段会跳过，并在完成摘要里列出编号。

要发抖音 / 小红书，选中片段后按 `⌘E` 打开「合并导出」，可选 **原画横屏** 或 **9:16 竖屏居中**（自动以篮筐为水平锚点裁切，侧拍也不出画）。

| 选择导出方式 | 导出确认 |
|---|---|
| ![导出方式](screenshots/export-menu.jpg) | ![导出确认](screenshots/export-confirm.jpg) |

## 能做什么

- **自动锁筐 + 手动标框**：标准机位开局 30 帧自动锁定篮筐；斜角/自由机位可手动多帧框选篮筐（支持自由缩放与一致性校验）
- **双阶段判定**：进框 + 穿网才算进球，砸铁弹飞、筐底顶网、远处干扰球都会过滤；默认高召回，支持三档灵敏度与进球冷却时间调节
- **无损自动切片**：每个进球按「前 4 秒 / 后 2 秒」直通秒切，倒置 180° 也免重编码，时长可调
- **场次化精彩库**：多场比赛按场次管理，一眼看到进球数、球员数、待确认数，支持重命名与继续上次审核
- **进球人识别与分组**：自动定位出手人并聚类成球员组；本地提供人体分割（默认）/ 掩码追踪 / 队服模式三种策略，也可切换 Gemini 或 OpenAI 兼容视觉接口
- **单场审核台**：确认 / 排除 / 数字键分配球员 / 合并球员 / 新增球员 / 重新识别，全键盘操作，`?` 随时查看快捷键
- **三种导出方式**：每段单独导出、整场合并、按球员导出；合并导出可选横屏原画或 9:16 竖屏
- **默认完全离线**：本地算法全程不联网，视频与片段不出本机；只有在设置里主动配置 Gemini / OpenAI 兼容接口时，才会把进球片段的裁剪帧发给对应服务
- **悬浮岛 + 自动检查更新**：后台处理时悬浮岛实时跟进；应用内检测 GitHub Releases 新版本并一键下载 DMG
- **中英双语**，跟随系统自动切换

## 拍摄要求（很重要）

识别效果依赖机位稳定，App 内置了标准机位与 **自由机位拍摄指南** 可随时对照：

1. 相机**固定放置**（如磁吸/绑在篮下立柱或三脚架），不要手持、不要晃
2. **篮筐必须完整拍进画面**；标准底线机位可全自动锁筐，侧面/斜角机位建议在导入向导中手动标注篮筐

推荐大疆 Action 这类超广角运动相机磁吸或绑在立柱上。

## 参数设置

设置页（`⌘,`）里可调：

- **判定模式**：严格 / 均衡 / 高召回（默认），影响漏检和误检的取舍
- **球跟踪器**：本地基线（默认）/ ByteTrack / OC-SORT。影响球的轨迹连续性，进而影响穿框判定；OC-SORT 对遮挡、变速和多球更稳，但默认仍用本地基线保持与旧版一致。切换后对新分析生效
- **保留待确认进球片段**：开启后，没拿到「穿网实锤」的片段也切出来，进入「待确认」等待人工筛选（默认关闭）
- **篮网像素复核（减少误检）**：进球确认后再观察篮筐正下方约 0.9 秒，真穿网会留下篮网摆动，球从篮下横穿则没有。默认关闭；开启后片段会晚约 0.9 秒生成。机位过远或篮网与背景颜色接近时建议保持关闭
- **进球冷却时间**：两次进球判定的最短间隔，快攻/连续补篮可适当调低
- **前导 / 尾随时间**：每个片段进球前、后各留几秒
- **置信度阈值**：篮筐、篮球检测的置信度
- **进球人识别与分组引擎**：本地内置（人体分割 / 掩码追踪 / 队服模式，纯端侧、零 API 费用）、Gemini AI、OpenAI 兼容；三种引擎互不混合
- **归并 / 时间戳**：是否按场次分组、文件名是否带时间戳
- **导出目录**：默认在「文稿/HighlightClips」，可自定义
- **并发导出数**：同时合成几段
- **调试模式**：输出更详细的日志

![进球人识别与分组引擎](screenshots/settings-grouping.jpg)

## 实测数据

| 素材时长 | 处理耗时 | 速度 | 帧率 |
|---|---|---|---|
| 19 分钟 | 258.8 秒 | **4.4× 实时** | 86–134 FPS |

按这个比例，**1 小时整场约 15 分钟**跑完（M 系列芯片，1280×720 推理）。

2026-12-13 全片回归（mix 模型 + OC-SORT 球跟踪器，离线回归工具）：

| 素材 | 分辨率 | 处理帧数 | 耗时 | 帧率 |
|---|---|---|---|---|
| 0207 全场（74 分钟） | 1080p | 87,339 | 793 秒 | 110 FPS |
| 1208_2 子机位（26 分钟） | 1080p | 39,418 | 268 秒 | 147 FPS |
| mine.MP4 篮底 | 4K | 7,168 | 270 秒 | 26.6 FPS |
| 0167 用户视频 | 4K | 9,405 | 183 秒 | 51.4 FPS |

4K 素材主要受解码限制，帧率明显低于 1080p。

## 从源码运行

要求：macOS 15.0+，Xcode 16+，Apple Silicon 实测可用（Intel 未验证）。

```bash
git clone https://github.com/griftt/HighlightMoment.git
cd HighlightMoment
open HighlightMoment.xcodeproj
```

选择 `HighlightMoment` scheme 运行即可。命令行构建：

```bash
xcodebuild build -project HighlightMoment.xcodeproj -scheme HighlightMoment -destination 'platform=macOS'
```

---

# 第二部分 · 训练

App 默认自带的模型已经在常规机位上调好。如果你换了场地、机位差异大，或者想提高自己球场的准确率，可以在 `ball-yolo/` 里重训一个模型，再导出 CoreML 换进 App。

## 当前内置模型（2026-12-13）

App 自带的 `HighlightMoment/Resources/best.mlpackage` 是 2026-12-13 重新训练的 **mix** 模型：

- 基础模型：YOLO26s，输入 640，FP16，`nms=True` 直接输出最终框（`[1,300,6]`，约 18 MB）
- 类别：`0 basketball` / `1 rim` / `2 person`
- 训练数据：430 张训练 / 76 张验证
  - 1208 与用户视频 0167 两个新机位的人工标注帧 198 张（Label Studio 标注，导出后重映射类别顺序）
  - 篮底历史帧 308 张（球 / 筐人工标注，person 用旧模型自动补框）
  - 验证集按来源分块切分，避免相邻帧泄漏
- 验证集 mAP50：新机位 26 张 **0.885**，篮底 50 张 **0.978**，混合 76 张 **0.952**
- 真实录像回归：mine.MP4 人工确认的 13 个进球全部找回；0167 有记录片段的 8 个进球命中 **7/8**
- 权重与模型存档：`models/yolo26s_3cls_mix_20261213.pt`（训练权重）+ `models/yolo26s_3cls_mix_20261213.mlpackage`（CoreML）
- 回退旧模型：用 `models/yolo26s_3cls_legacy_20260305.mlpackage` 覆盖 `HighlightMoment/Resources/best.mlpackage` 后重新构建

命名与提交规范见 [models/README.md](models/README.md)。

## 环境准备

### Python 依赖

```bash
cd ball-yolo
pip install -r requirements.txt
```

核心依赖：`ultralytics`、`opencv-python`、`torch`、`torchvision`、`numpy`、`tqdm`、`psutil`。

### 外部依赖

裁剪与合并片段依赖 `ffmpeg`：

```bash
brew install ffmpeg
```

## 训练流程

```
采集训练帧 → 标注两类目标 → 组织数据集 → 训练 → 导出 CoreML → 换进 App
```

### 1. 采集训练帧

用 `ball-yolo/data_handler/datacut.py` 从比赛录像里抽帧。先改脚本顶部的两个路径：

```python
VIDEO_PATH = "/path/to/your/game.mov"      # 原始视频
OUTPUT_DIR = "/path/to/manual_dataset"     # 抽帧输出目录
```

```bash
python data_handler/datacut.py
```

| 按键 | 功能 |
|---|---|
| 空格 | 暂停 / 播放 |
| `A` / `D` | 后退 / 前进一帧（精确定位） |
| `S` | 保存当前帧为训练图片 |
| `Q` | 退出 |

**采集建议**：

- 最少 200–300 张，推荐 500–1000 张
- 覆盖不同光线（白天 / 夜晚 / 室内）、篮球不同位置（空中 / 筐边 / 远处）、不同背景
- 关键是要覆盖**你自己的机位**——训练集越贴近实际拍摄条件，效果越好

多个视频可用 `data_handler/datacut_multi.py` 批量抽帧。

### 2. 标注

标注两类目标，类别编号固定；多人场景建议一并标注 person（内置模型就是 3 类）：

- `0 = basketball`
- `1 = rim`
- `2 = person`（可选，带上后进球人分组更稳）

推荐工具：

- **LabelImg**：`pip install labelImg && labelImg`
- **Roboflow**（在线，自动导出 YOLO 格式）：https://roboflow.com

标注完成后用 `validate_labels.py` 检查标签是否有越界、漏标、类别错乱。

### 3. 组织数据集

按 YOLO 标准布局：

```text
DATASET_DIR/
├── images/
│   ├── train/          # 训练集（约 80%）
│   └── val/            # 验证集（约 20%）
├── labels/
│   ├── train/
│   └── val/
└── basketball_hd_dataset.yaml   # 训练脚本会自动生成
```

标注文件为每行一个目标：`类别 x中心 y中心 宽 高`（均为 0–1 归一化值）。

### 4. 训练

用 `ball-yolo/best_train_yolo26s.py`（2 类）或 `ball-yolo/best_train_yolo26s_person.py`（3 类，带 person）。先改脚本顶部的数据集路径：

```python
DATASET_DIR = "/path/to/your/dataset/"
```

再按机器情况调下 `MODEL_NAME`（基础模型）：

```python
MODEL_NAME = "yolo26s.pt"     # 官方 Small 预训练权重，首次运行自动下载
# MODEL_NAME = "runs/yolo26s/best.pt"   # 想在自己旧模型上继续微调就用这个
```

```bash
python best_train_yolo26s.py          # 2 类
# python best_train_yolo26s_person.py # 3 类（basketball / rim / person）
```

脚本会自动生成数据集 yaml、加载模型、训练 50 轮、用 Apple MPS 加速，并输出每轮 mAP50。

**关键参数**（脚本内已调好，按需改）：

| 参数 | 默认 | 说明 |
|---|---|---|
| `epochs` | 50 | 训练轮数 |
| `imgsz` | 640 | 输入分辨率 |
| `batch` | 8 | 批次大小，OOM 就降到 4 |
| `device` | `mps` | Apple Silicon GPU |
| `mosaic` / `close_mosaic` | 1.0 / 10 | 前 40 轮开马赛克，最后 10 轮关掉精调 |
| `patience` | 30 | 30 轮无提升自动早停 |
| `cache` | True | 数据集 <5000 张时可开内存缓存，更快 |

训练产物在 `runs/train/<name>/`：

```
weights/best.pt     # 最佳权重
weights/last.pt     # 最后一轮
results.csv         # 每轮指标
results.png         # 训练曲线
confusion_matrix.png
```

**看效果**，分两层：

- **离线指标**：打开 `runs/train/<name>/results.png`，看 `mAP50(B)`，目标是 >0.8；低于 0.5 通常是标注有问题或数据太少。再看 `confusion_matrix.png`，确认球和筐没有被互相认错。
- **真实录像**：离线分数好不等于剪得好。把 `best7.0.py` 的 `MODEL_PATH` 指向新权重、`VIDEO_TASKS` 填一段真实比赛，跑一遍，检查漏没漏进球、有没有误剪。

### 5. 导出 CoreML

改 `ball-yolo/exportml.py` 里的模型路径指向你的 `best.pt`：

```python
model = YOLO("runs/train/<你的训练名>/weights/best.pt")
model.export(format="coreml", imgsz=640, nms=True, half=True)
```

```bash
python exportml.py
```

- `nms=True`：模型直接输出最终框，省掉 App 侧的 NMS 计算
- `half=True`：FP16 半精度，M 芯片原生支持，速度更快
- `imgsz` 必须固定，且要和 App 侧推理尺寸一致

产出 `best.mlpackage`。

### 6. 换进 App

先把训练权重和导出的 CoreML 模型按规范命名，成对放进 `models/`：

```text
models/yolo26s_<类别数>cls_<训练批次>_<日期>.pt
models/yolo26s_<类别数>cls_<训练批次>_<日期>.mlpackage
```

再同步到 App 资源目录（`ditto` 整体替换，避免残留旧文件）：

```bash
rm -rf HighlightMoment/Resources/best.mlpackage
ditto models/yolo26s_3cls_mix_20261213.mlpackage HighlightMoment/Resources/best.mlpackage
```

App 通过 `modelName: "best"` 从 Bundle 加载模型（见 `ProcessingViewModel.swift`），文件名保持 `best.mlpackage` 即可生效。重新构建运行，用同一段录像对比新旧模型效果。完整命名、校验值和回退方式见 [models/README.md](models/README.md)。

## 训练常见问题

| 现象 | 处理 |
|---|---|
| `MPS out of memory` | 把 `batch` 改成 4 |
| 训练卡住 / `Broken pipe` | 把 `workers` 改回 0，`cache` 改 False |
| mAP50 一直 <0.5 | 检查标注质量、增加数据量、延长 `epochs` |
| 训练集好、实拍差 | 训练帧没覆盖你的机位，回步骤 1 补采 |

## 更详细的训练资料

- [ball-yolo/训练指南.md](ball-yolo/训练指南.md) —— ⭐ 从抽帧、标注、校验、训练到看效果、导出的完整步骤
- [ball-yolo/README.md](ball-yolo/README.md) —— 目录里每个脚本干什么
- [ball-yolo/WORKFLOW.md](ball-yolo/WORKFLOW.md) —— 旧版流程，参数解释较细，部分脚本名已过时
- [Ultralytics YOLO 文档](https://docs.ultralytics.com/)

---

## 项目结构

```
HighlightMoment/            SwiftUI macOS 应用（当前主力）
VideoAnalysisSDK/           视频分析、切片与进球人分组（本地 Swift Package）
  Benchmarks/               三套人工标注回归基线（进球人分组策略对比）
skills/cliphoop-cli/        AI Agent Skill（支持 `npx skills add griftt/HighlightMoment --skill cliphoop-cli` 免费安装）
models/                     历史与当前检测模型的 .pt / .mlpackage 存档（命名规范见其 README）
ball-yolo/                  YOLO 训练 / CoreML 导出 / 检测实验
promo/                      自媒体宣发素材、宣传片工程与设计稿
screenshots/                README 界面截图
docs/                       设计与配置文档
```

想改 UI 去 `HighlightMoment/`，想改检测逻辑去 `VideoAnalysisSDK/`，想重训模型去 `ball-yolo/`。

## 文档

- [运行和测试指南](运行和测试指南.md)
- [打包指南](打包指南.md)
- [权限配置指南](权限配置指南.md)
- [SDK 集成指南](集成SDK到HighlightMoment指南.md)
- [发布与分发](DISTRIBUTION_GUIDE.md)
- [编码规范](CODING_STANDARDS.md)
- [UI 设计风格](docs/ui-design-style.md)
- [进球检测与审核工作台参考](docs/进球检测与审核工作台参考.md)
- [进球人分组回归基线](VideoAnalysisSDK/Benchmarks/README.md)

## 当前状态

- ✅ macOS 应用可正常构建、运行（当前版本 `v0.5.6`）
- ✅ 检测链路完整：自动锁筐 / 手动多帧标框 → 双阶段判定 → 无损切片 → 场次化精彩库 → 审核导出
- ✅ 进球人识别与分组：人体分割 / 掩码追踪 / 队服三种本地策略，另支持 Gemini 与 OpenAI 兼容视觉接口；审核台可人工确认、合并、重新识别
- ✅ GitHub Actions 自动构建 + SDK 与 App 单元测试
- ⚠️ 仅正式支持 macOS，Windows / 移动端跨平台版处于实验阶段
- ⚠️ 依赖固定机位，手持跟拍效果会明显下降
- ⚠️ 进球人识别仍会有串号与漏识别：贴身防守、统一队服、逆光场景建议在审核台按 `1–9` 手动校正

## 贡献

Issue 和 PR 都欢迎。如果识别不准，附上机位截图和场景描述，会比「漏了一个球」好定位得多。

## 请作者喝咖啡

HighlightMoment 个人使用免费，源码公开，没有广告，也不会上传你的视频。模型训练、打包发布、修 bug 都是业余时间在做。

如果它帮你省下了剪集锦的那几个小时，可以请我喝杯咖啡 ☕️ —— 完全自愿，不影响任何功能。

<div align="center">
<table>
  <tr>
    <td align="center" width="240">
      <img src="docs/assets/support/wechat.png" width="220" alt="微信收款码"><br>
      <sub>微信</sub>
    </td>
    <td align="center" width="240">
      <img src="docs/assets/support/alipay.png" width="220" alt="支付宝收款码"><br>
      <sub>支付宝</sub>
    </td>
  </tr>
</table>
</div>

> 打赏只是心意，**提 Issue、点 Star、把工具推荐给打球的朋友**，同样是在帮这个项目。

## License

[PolyForm Noncommercial 1.0.0](LICENSE) © 2026 griftt

- **个人使用、学习、研究和非营利用途免费**，可自由修改和分发
- **商业用途需单独授权**（包括把本软件或衍生作品用于收费产品或服务）
- 分发修改版时须保留本许可证和 `Required Notice` 声明

> 0.4.0 及更早版本以 MIT 发布，已获得副本的用户仍可按 MIT 使用；本许可自 0.4.1 起适用。
