# ClipHoop CLI 安装指南

`cliphoop` 是跨平台单文件 Rust 篮球视频分析工具，支持 macOS（Apple Silicon arm64 + CoreML）与 Windows（x64 + DirectML）。零 Python 依赖，只需免费安装 Skill、单文件二进制、FFmpeg 与 5 个 FP16 模型。

## 0. 免费安装 `cliphoop-cli` Skill（`skills.sh`）

通过 `npx skills add` 一键安装到 Claude Code / Cursor / Codex / Antigravity 等支持的 AI Agent：

```bash
# 直接安装 cliphoop-cli（推荐）
npx skills add griftt/HighlightMoment --skill cliphoop-cli

# 或交互式查看并选择仓库内的 Skill
npx skills add griftt/HighlightMoment
```

## 1. 安装 `cliphoop` 单文件二进制

安装脚本从 GitHub Releases（`https://github.com/griftt/HighlightMoment/releases/latest/download/`）免费下载对应平台单文件发布包（`cliphoop-macos-arm64.tar.gz` 或 `cliphoop-windows-x64.zip`），**严格校验 `.sha256` 摘要**后安装并运行 `cliphoop doctor --json`。

> 以下 `scripts/...` 路径均相对于已安装的 `cliphoop-cli` Skill 目录（或仓库内的 `skills/cliphoop-cli/` 目录）。

### macOS (Apple Silicon arm64)

```bash
bash scripts/install_cliphoop.sh
```

可选环境变量：
- `CLIPHOOP_VERSION=cliphoop-v0.1.0`：指定 Release Tag（默认 `latest`）
- `CLIPHOOP_INSTALL_DIR=~/.local/bin`：自定义安装目录（默认 `~/.local/bin`）
- `CLIPHOOP_RELEASE_BASE_URL=https://...`：自定义镜像源
- `HTTPS_PROXY` / `HTTP_PROXY`：下载遵循系统代理环境变量

若 `~/.local/bin` 不在 `PATH` 中，追加到 `~/.zshrc` 并重开终端：

```bash
export PATH="$HOME/.local/bin:$PATH"
```

### Windows (x64 PowerShell)

```powershell
powershell -ExecutionPolicy Bypass -File scripts/install_cliphoop.ps1
```

可选参数：
- `-Version cliphoop-v0.1.0`：指定 Release Tag（默认 `latest`）
- `-InstallDir "$env:LOCALAPPDATA\cliphoop\bin"`：自定义安装目录
- `-ReleaseBaseUrl "https://..."`：自定义镜像源

脚本会自动校验 SHA-256、保留同级运行时 DLL（若存在）并将安装目录加入用户 `PATH`（重开终端生效）。

## 2. 安装 FFmpeg 与 FFprobe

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

确认 `ffmpeg -version` 与 `ffprobe -version` 可正常输出。

## 3. 自检并下载 5 个 FP16 ONNX 模型

```bash
cliphoop doctor --json
cliphoop models download --json   # 约 75.3 MB，支持断点续传与 SHA-256 校验
cliphoop models verify --json
```

默认模型缓存目录（可通过 `CLIPHOOP_MODELS_DIR` 覆盖）：
- **macOS**：`~/Library/Caches/cliphoop/models/`
- **Windows**：`%LOCALAPPDATA%\cliphoop\models\`
- **Linux**：`~/.cache/cliphoop/models/`

内置 5 个 FP16 模型（期望大小与 SHA-256 见 `models/manifest.json`）：
1. `yolo26s_4cls_v2_fp16.onnx`（18.26 MB，进球/篮筐/人/整框检测）
2. `dinov2_vits14_fp16.onnx`（41.44 MB，球员 ReID 基础特征）
3. `osnet_x1_0_msmt17_fp16.onnx`（4.28 MB，球员 ReID 行人特征）
4. `yolo11n_pose_fp16.onnx`（5.71 MB，射手 17 关键点姿态估计）
5. `yolo11n_seg_384_fp16.onnx`（5.62 MB，人体实例分割去背景）

如需指定自定义模型镜像源：
```bash
export CLIPHOOP_MODELS_BASE_URL="https://your-mirror.example.com/cliphoop-models-v1"
cliphoop models download --json
```

## 4. 可选：配置云端 AI 决策 API Key

默认本地离线检测与 `cliphoop review-ui` HTML 审片无需 API Key。如需启用任一云端模式（独立 `cliphoop review --manifest clips_manifest.json` 决策模型复核、`analyze --ai-decision` 一体复核，或 `analyze --ai-decision --ai-mode scan` 宽召回扫球 → 云端裁决）：

```bash
# macOS / Linux
export GEMINI_API_KEY="你的密钥"

# Windows PowerShell
$env:GEMINI_API_KEY = "你的密钥"
```

如使用 OpenAI 兼容 VLM，则设置 `OPENAI_API_KEY`（`--ai-provider openai`，可配 `--ai-base-url`）。也可存入受保护文件并通过 `--ai-api-key-file /path/to/key.txt` 传入。云端模式仅上传候选慢放静音短片段，绝不上传完整录像或带音轨原片。

## 5. 常见排障

- **`cliphoop: command not found`**：确认安装目录已加入 `PATH` 并重新打开终端。
- **`ffmpeg` / `ffprobe` 未找到**：按第 2 步安装 FFmpeg 后重跑 `cliphoop doctor --json`。
- **下载中断或 `MODEL_CHECKSUM_MISMATCH`**：直接重跑 `cliphoop models download --json`（自动断点续传或清理损坏临时文件重下）；网络受限时可设置 `HTTPS_PROXY` 或 `CLIPHOOP_MODELS_BASE_URL`。
- **路径含空格或中文**：所有路径用双引号包裹。
