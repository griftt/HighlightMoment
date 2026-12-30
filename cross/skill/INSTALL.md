# HighlightMoment / ClipHoop CLI v2 安装指南（免 Python 单文件版）

`cliphoop` v2 是零 Python 依赖的跨平台 Rust 单文件可执行程序，支持 macOS（Apple Silicon arm64 + CoreML）与 Windows（x64 + DirectML）。无需安装 Python、虚拟环境、PyTorch 或 OpenCV。

## 1. 一键安装 `cliphoop` 单文件二进制（推荐）

脚本会自动从 GitHub Releases 下载对应平台发布包，**严格校验 `.sha256` 摘要**后安装，并运行 `cliphoop doctor --json` 自检。

### macOS (Apple Silicon arm64)

```bash
bash scripts/install_cliphoop.sh
```

可选环境变量：
- `CLIPHOOP_VERSION=v0.1.0`：指定 Release Tag（默认 `latest`）
- `CLIPHOOP_INSTALL_DIR=~/.local/bin`：自定义安装目录（默认 `~/.local/bin`）
- `CLIPHOOP_RELEASE_BASE_URL=https://...`：自定义镜像下载地址
- `HTTPS_PROXY` / `HTTP_PROXY`：下载自动遵循代理环境变量

若 `~/.local/bin` 尚未在 `PATH` 中，按脚本提示追加到 `~/.zshrc`：

```bash
export PATH="$HOME/.local/bin:$PATH"
```

### Windows (x64 PowerShell)

```powershell
powershell -ExecutionPolicy Bypass -File scripts/install_cliphoop.ps1
```

可选参数：
- `-Version v0.1.0`：指定 Release Tag（默认 `latest`）
- `-InstallDir "$env:LOCALAPPDATA\cliphoop\bin"`：自定义安装目录
- `-ReleaseBaseUrl "https://..."`：自定义镜像下载地址

脚本会自动校验 SHA-256、保留同级运行时 DLL（若发布包内含 `onnxruntime.dll` / `DirectML.dll`），并将安装目录加入当前用户 `PATH`（重开终端生效）。

## 2. 安装 FFmpeg 与 FFprobe

`cliphoop` 依赖系统 `ffmpeg` 与 `ffprobe` 进行视频解码、无损切片与 9:16 合并导出：

### macOS

```bash
brew install ffmpeg
```

### Windows

```powershell
winget install Gyan.FFmpeg
# 或使用 Chocolatey：
choco install ffmpeg -y
```

安装完成后确认 `ffmpeg -version` 与 `ffprobe -version` 均可正常输出。

## 3. 环境自检与下载 5 个 FP16 ONNX 模型

```bash
# 1. 检查平台、FFmpeg、CoreML/DirectML/CPU 后端与模型状态
cliphoop doctor --json

# 2. 流式下载全套 5 个 FP16 静态图 ONNX 模型（约 75.3 MB，支持断点续传与严格 SHA-256 校验）
cliphoop models download --json

# 3. 校验全部模型 SHA-256
cliphoop models verify --json
```

模型默认缓存位置（可通过 `CLIPHOOP_MODELS_DIR` 覆盖）：
- **macOS**：`~/Library/Caches/cliphoop/models/`
- **Windows**：`%LOCALAPPDATA%\cliphoop\models\`
- **Linux**：`~/.cache/cliphoop/models/`

全套 5 个内置 FP16 模型清单（期望大小与 SHA-256 见 `models/manifest.json`）：
1. `yolo26s_4cls_v2_fp16.onnx`（18.26 MB，进球/篮筐/人/整框 4 类检测）
2. `dinov2_vits14_fp16.onnx`（41.44 MB，端侧球员分组基础视觉特征）
3. `osnet_x1_0_msmt17_fp16.onnx`（4.28 MB，端侧球员 ReID 特征）
4. `yolo11n_pose_fp16.onnx`（5.71 MB，射手 17 关键点姿态估计）
5. `yolo11n_seg_384_fp16.onnx`（5.62 MB，端侧人体实例分割去背景）

如需指定模型下载镜像源：

```bash
export CLIPHOOP_MODELS_BASE_URL="https://your-mirror.example.com/cliphoop-models-v1"
cliphoop models download --json
```

## 4. 可选：配置云端 AI 复核 API Key（推荐 Gemini Decision 2）

默认全程本地推理无需 API Key。如需启用更高准确率的云端候选复核：

```bash
# macOS / Linux
export GEMINI_API_KEY="你的密钥"

# Windows PowerShell
$env:GEMINI_API_KEY = "你的密钥"
```

或者将 Key 保存在受保护文件中，分析时传 `--ai-api-key-file /path/to/key.txt`（不要把 Key 写进日志或对话）。

## 5. 常见排障

- **`cliphoop: command not found`**：确认安装目录（macOS `~/.local/bin`，Windows `%LOCALAPPDATA%\cliphoop\bin`）已加入 `PATH` 并重新打开终端。
- **`ffmpeg` / `ffprobe` 未找到**：按第 2 步安装 FFmpeg，并再次运行 `cliphoop doctor --json` 确认 `status` 为 `"ok"`。
- **模型下载中断或 `MODEL_CHECKSUM_MISMATCH`**：直接重跑 `cliphoop models download --json` 即可自动断点续传或清理损坏临时文件重下；如遇网络受限，可配置 `HTTPS_PROXY` 或 `CLIPHOOP_MODELS_BASE_URL`。
- **路径含空格或中文**：所有文件路径务必使用双引号包裹（如 `cliphoop analyze --video "/Users/me/篮球 录像/game.mp4" --out-dir "/Users/me/输出"`）。
