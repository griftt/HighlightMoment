# HighlightMoment

> 把一整场篮球录像丢进去，自动剪出所有进球。

**源码公开 · 禁止商用 · 全程本地运行 · 视频不上传**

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

![四步出片](design-demos/promo/flow.png)

---

本 README 分两部分：

- **第一部分 · 使用** —— 只想用来剪集锦，装好直接用，看这部分就够了。
- **第二部分 · 训练** —— 想重训模型、适配自己的机位或球场，看这部分。

---

# 第一部分 · 使用

## 下载安装

**[⬇️ 下载最新版](https://github.com/griftt/HighlightMoment/releases/latest)** · macOS 15.0+ · Intel / Apple Silicon 通用 · 内置更新检查

安装步骤见开头的 **安装（首次打开必看）**。不想下载编译好的包，也可以从源码运行，见下方 [从源码运行](#从源码运行)。

## 它解决什么问题

打完一场球，群里都在等集锦。1 小时的录像要剪出十几个进球，得从头拖到尾，剪完天都亮了。

这个工具把这一步省掉：整场录像丢进去，它自己找篮筐、判断进没进、把进球切成片段；你只负责删掉不要的、点一下合成。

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

### 3. 快速筛片

分析结束后进入精彩库：左侧播放器、右侧缩略图网格。

- `←` `→` 切换上一个 / 下一个进球
- 点缩略图直接预览
- 废片（误判、复读、空镜）支持一键删除或 **批量删除**

### 4. 合成导出

挑完留下的片段，点合成，按原始画幅或 **9:16 竖屏**（直接发抖音 / 小红书）导出到指定目录。

## 能做什么

- **自动锁筐 + 手动标框**：标准机位开局 30 帧自动锁定篮筐；斜角/自由机位可手动多帧框选篮筐（支持自由缩放与一致性校验）
- **双阶段判定**：进框 + 穿网才算进球，砸铁弹飞、筐底顶网、远处干扰球都会过滤；默认高召回，支持三档灵敏度与进球冷却时间调节
- **无损自动切片**：每个进球按「前 4 秒 / 后 2 秒」直通秒切，倒置 180° 也免重编码，时长可调
- **悬浮岛 + 快速筛片**：后台处理时顶部悬浮岛实时跟进；精彩库支持 `←` `→` 切球、单删与批量删除
- **一键合成**：横屏原画，或 9:16 竖屏
- **自动检查更新**：应用内检测 GitHub Releases 新版本并一键下载 DMG
- **中英双语**，跟随系统自动切换

## 拍摄要求（很重要）

识别效果依赖机位稳定，App 内置了标准机位与 **自由机位拍摄指南** 可随时对照：

1. 相机**固定放置**（如磁吸/绑在篮下立柱或三脚架），不要手持、不要晃
2. **篮筐必须完整拍进画面**；标准底线机位可全自动锁筐，侧面/斜角机位建议在导入向导中手动标注篮筐

推荐大疆 Action 这类超广角运动相机磁吸或绑在立柱上。

## 参数设置

设置页（`⌘,`）里可调：

- **判定模式**：高召回（默认）/ 均衡 / 严格，影响漏检和误检的取舍
- **进球冷却时间**：两次进球判定的最短间隔，快攻/连续补篮可适当调低
- **前导 / 尾随时间**：每个片段进球前、后各留几秒
- **置信度阈值**：篮筐、篮球检测的置信度
- **归并 / 时间戳**：是否按场次分组、文件名是否带时间戳
- **并发导出数**：同时合成几段
- **调试模式**：输出更详细的日志

## 实测数据

| 素材时长 | 处理耗时 | 速度 | 帧率 |
|---|---|---|---|
| 19 分钟 | 258.8 秒 | **4.4× 实时** | 86–134 FPS |

按这个比例，**1 小时整场约 15 分钟**跑完（M 系列芯片，1280×720 推理）。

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

标注两类目标，类别编号固定：

- `0 = basketball`
- `1 = rim`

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

用 `ball-yolo/best_train_yolo26s.py`。先改脚本顶部的数据集路径：

```python
DATASET_DIR = "/path/to/your/dataset/"
```

再按机器情况调下 `MODEL_NAME`（基础模型）：

```python
MODEL_NAME = "yolo26s.pt"     # 官方 Small 预训练权重，首次运行自动下载
# MODEL_NAME = "runs/yolo26s/best.pt"   # 想在自己旧模型上继续微调就用这个
```

```bash
python best_train_yolo26s.py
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

把导出的 `best.mlpackage` 覆盖到 App 的资源目录：

```
HighlightMoment/Resources/best.mlpackage
```

App 通过 `modelName: "best"` 从 Bundle 加载模型（见 `ProcessingViewModel.swift`），文件名保持 `best.mlpackage` 即可生效。重新构建运行，用同一段录像对比新旧模型效果。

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
VideoAnalysisSDK/           视频分析与切片（本地 Swift Package）
ball-yolo/                  YOLO 训练 / CoreML 导出 / 检测实验
highlight_moment_flutter/   Flutter 跨平台端（实验分支，非当前主力）
design-demos/promo/         宣传图素材与 HTML 源文件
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

## 当前状态

- ✅ macOS 应用可正常构建、运行（当前版本 `v0.4.2`）
- ✅ 检测链路完整：自动锁筐 / 手动多帧标框 → 双阶段判定 → 无损切片 → 合成
- ✅ GitHub Actions 自动构建 + SDK 与 App 单元测试
- ⚠️ 仅正式支持 macOS，Windows / 移动端跨平台版处于实验阶段
- ⚠️ 依赖固定机位，手持跟拍效果会明显下降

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
