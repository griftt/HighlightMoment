# HighlightMoment CLI 安装指南

按平台逐条执行；以下命令默认在 `highlightmoment-cli/` 目录内运行。

## 视频要求（分析前检查）

- **内容**：篮球比赛/训练录像，画面中必须能看到篮筐（铁圈）和篮球；不支持非篮球视频。
- **机位**：固定机位最佳；同一段分析只支持一个主篮筐。移动机位、剧烈晃动或多篮筐会导致结果不可靠。
- **分辨率/帧率**：建议 1280×720 及以上、≥15fps（30fps 最佳）；篮筐过小或模糊容易导致自动校准失败。
- **格式**：MP4/MOV 等 OpenCV/ffmpeg 可解码格式（H.264/H.265 等）。
- **画面方向**：画面必须正立。先抽一帧检查；如果上下颠倒，后续 `frame` 和 `analyze` 都加 `--rotate180`；已经正立的视频不要重复加。
- **光线/遮挡**：避免严重逆光、过曝、过暗和篮筐长时间被遮挡。

## 1. 前置检查

### macOS

```bash
python3 --version
```

要求 Python 3.10 或更高版本。若未安装或版本过低，安装地址：<https://www.python.org/downloads/macos/>（或 `brew install python`）。

### Windows

```powershell
py -3 --version
```

要求 Python 3.10 或更高版本。若未安装或版本过低，安装地址：<https://www.python.org/downloads/windows/>（安装时勾选 “Add python.exe to PATH”）。

## 2. 虚拟环境与依赖

### macOS

```bash
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
```

### Windows

```powershell
py -3 -m venv .venv
.venv\Scripts\python.exe -m pip install -r requirements.txt
```

## 3. 可选 GPU 运行时（Windows）

先检查是否有 NVIDIA 显卡：

```powershell
nvidia-smi
```

- 有输出：安装 CUDA 版运行时：

  ```powershell
  .venv\Scripts\pip.exe install onnxruntime-gpu
  ```

- 无输出：可选安装 DirectML 版运行时：

  ```powershell
  .venv\Scripts\pip.exe install onnxruntime-directml
  ```

macOS 默认的 `onnxruntime` 已包含 CoreML EP：会自动优先 `mps`（`MLComputeUnits=ALL`，自动使用 Neural Engine + GPU + CPU，经实测比仅 CPUAndGPU 更快），失败降级 `coreml`（默认 All）→ `cpu`，无需安装 torch 或额外依赖。

macOS 的 `requirements.txt` 会自动安装 `pyobjc-framework-AVFoundation` 与 `pyobjc-framework-Quartz`：视频解码优先通过 PyObjC 调用原生 `AVAssetReader` + VideoToolbox，直接输出 720p 帧，速度接近原生 App；不可用时自动回退 ffmpeg VideoToolbox 硬解并缩放到 720p，再回退 OpenCV。Windows 上不会安装 PyObjC，使用 ffmpeg/OpenCV 解码。

## 4. 模型

自动下载：

```bash
# macOS
.venv/bin/python hm.py models download
# Windows
.venv\Scripts\python.exe hm.py models download
```

或手动放置模型到缓存目录：

- macOS：`~/Library/Caches/highlightmoment/models/`
- Windows：`%LOCALAPPDATA%\highlightmoment\models\`

手动放置后校验 sha256（期望值见 `models/manifest.json` 的 `sha256` 字段）：

```bash
# macOS
shasum -a 256 ~/Library/Caches/highlightmoment/models/yolo26s_3cls_mix_20261213.onnx
```

```powershell
# Windows
certutil -hashfile "%LOCALAPPDATA%\highlightmoment\models\yolo26s_3cls_mix_20261213.onnx" SHA256
```

## 5. 自检

```bash
# macOS
.venv/bin/python hm.py doctor
# Windows
.venv\Scripts\python.exe hm.py doctor
```

期望输出包含以下字段：

- `platform`：`macos` 或 `windows`
- `gpu`：检测到的 NVIDIA GPU 名称或 `null`
- `checks`：逐项检查 `python`、`platform`、`ffmpeg`、`dependencies`、`providers`、`model`，每项含 `ok` 与 `detail`
- `providers` 的 `detail`：可用 ONNX Runtime 后端列表
- `model` 的 `detail`：模型名与 `sha256 ok`（未下载时提示缺失）
- `chosenProvider`：预热验证后实际选中的后端（模型就绪时）
- `inferenceMs`：一次预热推理耗时（毫秒，模型就绪时）

退出码：`0` 全部就绪；`3` 模型缺失或校验失败；`4` 核心环境检查失败。也可加 `--json` 获取完整 JSON。

## 6. 非篮下视角：手动标记篮筐位置

如果视频不是篮下正对视角（例如侧视、斜视、篮筐被遮挡），或者画面上下颠倒，自动校准可能失败。此时 `analyze` 的结果 JSON 会出现 `CALIBRATION_LOW_CONFIDENCE` 告警，并生成：

- `<out>/calibration_frame.jpg`：原始校准帧
- `<out>/calibration_frame-grid.jpg`：带 0.0–1.0 归一化坐标网格的校准帧

处理步骤：

1. **确认方向**：先看告警里的校准帧；如果画面上下颠倒，后续命令都加 `--rotate180`（正立视频不要加）。

2. **至少抽 5 张不同时间点的参考帧**（例如视频时长的 10%、30%、50%、70%、90%，跳过黑屏/片头/遮挡帧），每张用不同输出目录：

   ```bash
   # macOS
   .venv/bin/python hm.py frame "/path/to/video.mp4" --out "/path/to/frames/01" --time 10 --json
   .venv/bin/python hm.py frame "/path/to/video.mp4" --out "/path/to/frames/02" --time 60 --json

   # Windows
   .venv\Scripts\python.exe hm.py frame "C:\path\video.mp4" --out "C:\path\frames\01" --time 10 --json
   .venv\Scripts\python.exe hm.py frame "C:\path\video.mp4" --out "C:\path\frames\02" --time 60 --json
   ```

   每张会输出 `frame.jpg` 与 `frame-grid.jpg`（网格间隔 0.1，原点左上角）。如果分析时用了 `--rotate180`，按旋转后的画面量坐标。

3. **只标记铁圈**：在网格图上量出橙红色篮筐铁圈（不是篮板、篮网或支架）的左上角 `x,y` 和宽高 `w,h`（均为 0–1 归一化值）。例如铁圈中心在画面宽度 50%、高度 23% 附近，宽约 16%、高约 10%，可写为 `0.42,0.18,0.16,0.10`。至少标记 5 张图。

4. **生成确认图并让用户确认**：对每张图加 `--rim-box` 生成带绿色框的 `frame-marked.jpg`，把 5 张确认图和坐标展示给用户，询问“请确认这 5 张图的篮筐位置是否正确？”。用户确认前不要开始正式分析；有偏差就重新标记并再次确认。

   ```bash
   # macOS
   .venv/bin/python hm.py frame "/path/to/video.mp4" --out "/path/to/frames/01" --time 10 \
     --rim-box 0.42,0.18,0.16,0.10 --json

   # Windows
   .venv\Scripts\python.exe hm.py frame "C:\path\video.mp4" --out "C:\path\frames\01" --time 10 ^
     --rim-box 0.42,0.18,0.16,0.10 --json
   ```

5. **用 5 个框的中位数重跑分析**（会自动跳过自动校准并锁定该位置）：

   ```bash
   # macOS
   .venv/bin/python hm.py analyze "/path/to/video.mp4" --out "/path/to/out2" \
     --rim-box 0.42,0.18,0.16,0.10 --sensitivity highRecall --frame-skip 2 --json

   # Windows
   .venv\Scripts\python.exe hm.py analyze "C:\path\video.mp4" --out "C:\path\out2" ^
     --rim-box 0.42,0.18,0.16,0.10 --sensitivity highRecall --frame-skip 2 --json
   ```

6. 检查结果 JSON 的 `config.rimBox` 是否与确认值一致；如果事件仍明显不对，换更清晰的参考帧重新标记，或让用户确认篮筐位置。

## 7. 常见错误

- **模型缺失（`MODEL_NOT_FOUND`）**：运行 `hm.py models download`，或按第 4 步手动放置并校验 sha256。
- **校验失败（`MODEL_CHECKSUM_MISMATCH`）**：删除缓存目录中的模型文件后重新下载，确认下载完整。
- **provider 不可用（`PROVIDER_UNAVAILABLE` / `PROVIDER_INIT_FAILED`）**：运行 `hm.py doctor` 查看可用后端；Windows 确认已安装 `onnxruntime-gpu` 或 `onnxruntime-directml`，或显式使用 `--provider cpu`。
- **ffmpeg 缺失（`FFMPEG_NOT_FOUND`）**：重新执行 `pip install -r requirements.txt`（`imageio-ffmpeg` 自带 ffmpeg）。
- **路径含空格或中文**：命令中的路径必须用引号包裹，例如 `hm.py analyze "/Users/me/我的 视频/game.mp4" --out "/Users/me/输出 目录"`；Windows PowerShell 使用双引号 `"C:\Users\me\My Videos\game.mp4"`。
