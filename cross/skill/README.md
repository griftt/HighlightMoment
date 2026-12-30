# HighlightMoment / ClipHoop CLI Skill v2（Rust 单文件版）

本目录提供面向 AI Agent（Claude Code / Codex / OpenClaw / Antigravity 等）及支付宝 SkillPay 的 `highlightmoment-cli` v2 升级文档包：保持 `SKILL.md` frontmatter `name: highlightmoment-cli` 原地覆盖升级，将 CLI 入口全面升级为免 Python 单文件 Rust 引擎 `cliphoop`。

> 本目录不会自动覆盖你本机的 `~/.gemini/config/skills/`；打包 SkillPay 上传包请运行仓库脚本 `python3 cross/scripts/build_skillpay_package.py`（输出 `dist/highlightmoment-cli-skillpay-v2.zip`）。

## 相比 v1（Python `hm.py`）的核心升级

| 维度 | v1 (`highlightmoment-cli`) | v2 (`cliphoop` Rust 单文件) |
|---|---|---|
| 运行时依赖 | Python 3.10+ / `.venv` / OpenCV / NumPy / onnxruntime | **单文件二进制**（一键脚本 `install_cliphoop.sh` / `.ps1`，仅需系统 `ffmpeg` + `ffprobe`） |
| 模型资产 | 仅 1 个进球检测模型 | **全套 5 个 FP16 静态图 ONNX 模型**（约 75.3 MB），内置 manifest、支持断点续传与 SHA-256 严格校验 |
| 推理加速 | PyObjC / ONNXRuntime Python | Rust `ort` 直连 **CoreML（macOS arm64）** / **DirectML（Windows x64）** / CPU |
| 切片与竖屏导出 | 重编码切片 | **5–10× 提速**：`cliphoop clip`（`-c copy` 原比例无损直切）+ `cliphoop merge`（重叠去重 + 9:16 篮筐居中竖屏硬件加速合并） |
| 球员分组 | 不支持 | **新增 `cliphoop group`**（全端侧 Pose + Seg + OSNet + DINOv2 串行流水线） |
| 云端复核 | Gemini Decision 2 | 保留 **Gemini Decision 2 推荐流程**，同时新增 OpenAI 兼容多帧 VLM 网关支持 |
| 后台任务与进度页 | `jobId` 全局目录 | 自包含 `--out-dir` 任务目录（`state.json` + `progress.html` + `analyze.log` + `result.json`），支持 `status` / `wait` / `cancel` |

## 一、快速安装（完整步骤见 `INSTALL.md`）

- **macOS (Apple Silicon arm64)**：`bash scripts/install_cliphoop.sh`
- **Windows (x64 PowerShell)**：`powershell -ExecutionPolicy Bypass -File scripts/install_cliphoop.ps1`

或本地从源码构建并安装到 `~/.local/bin`：

```bash
cargo build --release --manifest-path cross/Cargo.toml -p cliphoop-cli
install -m 755 cross/target/release/cliphoop ~/.local/bin/cliphoop
```

## 二、打包 SkillPay 上传包（卖家用）

```bash
python3 cross/scripts/build_skillpay_package.py
# 输出 dist/highlightmoment-cli-skillpay-v2.zip（严格校验 < 3 MB、无 .onnx/大二进制、frontmatter 完整）
```

## 三、本地安装测试 Skill 到 AI Agent

将解压后的 SkillPay 包（或直接把 `cross/skill/` + `cross/models/manifest.json`）放到 Agent 的 Skill 目录即可像真实用户一样触发测试：

```bash
mkdir -p ~/.gemini/config/skills/highlightmoment-cli
unzip -o dist/highlightmoment-cli-skillpay-v2.zip -d ~/.gemini/config/skills/highlightmoment-cli
```

## 三、常用命令速查

```bash
# 1. 环境与模型
cliphoop doctor --json
cliphoop models list --json
cliphoop models download --json
cliphoop models verify --json

# 2. 抽帧与篮筐红框核对（单帧 + 4 时间点网格）
cliphoop frame game.mp4 --out-dir ./frames --grid-count 4 --json
cliphoop frame game.mp4 --out-dir ./frames --time 15 --rim-box 0.42,0.18,0.16,0.10 --json

# 3. 检测前秒级耗时预估
cliphoop estimate game.mp4 --mode fixed --ai-decision --json

# 4. 后台分析 + 实时进度页 + 轮询/等待
cliphoop analyze --video game.mp4 --out-dir ./run1 --ai-decision --background --json
cliphoop status ./run1 --json
cliphoop wait ./run1 --timeout 600 --json

# 5. 原比例无损直切 & 9:16 竖屏合并导出
cliphoop clip --input game.mp4 --timestamp 35.2 --lead 4.0 --trail 2.0 --output ./clips/001.mp4 --json
cliphoop merge --spec ./merge_spec.json --aspect vertical-9x16 --output ./reel_9x16.mp4 --json

# 6. 端侧球员分组
cliphoop group --manifest ./clips_manifest.json --strategy mask-debackground --output ./groups.json --pretty
```
