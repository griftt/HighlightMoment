# ClipHoop CLI Skill

`cliphoop-cli` 是面向 AI Agent（Claude Code / Cursor / Codex / Antigravity / OpenClaw 等）的免费跨平台篮球视频分析 Skill，通过 `skills.sh`（`npx skills add`）分发，驱动单文件 Rust CLI `cliphoop`（支持 macOS arm64 + CoreML 与 Windows x64 + DirectML / CPU）。

三种检测模式：

- **本地离线检测**：不传 `--ai-decision`，零上传。
- **决策模型复核**：独立 `cliphoop review --manifest clips_manifest.json`，必须基于当前已有片段文件，逐个生成慢放静音复核媒体送云端裁决；`analyze --ai-decision` 仍保留检测 + 复核一体用法。
- **宽召回扫球 → 云端裁决**：`--ai-decision --ai-mode scan`，自动定位/追踪篮筐 + 8fps 宽召回扫球聚类，全部候选交云端裁决（等价旧版 `--decision-model gemini-decision-2`）。
- **HTML 片段审片页**：`cliphoop review-ui --manifest clips_manifest.json --output review.html`，离线预览片段、打标签、标正确/错误、修改分组，并导出更新后的 manifest。

## 目录结构

```text
skills/cliphoop-cli/
├── SKILL.md                       # Agent 工作流规范（name: cliphoop-cli）
├── INSTALL.md                     # macOS / Windows 免费安装与初始化指南
├── README.md                      # Skill 说明与快速开始
├── models/manifest.json           # 5 个 FP16 ONNX 模型体积与 SHA-256 清单
├── scripts/
│   ├── install_cliphoop.sh        # macOS arm64 一键下载 + SHA-256 校验脚本
│   └── install_cliphoop.ps1       # Windows x64 一键下载 + SHA-256 校验脚本
└── references/
    ├── manual-rim-box.md          # 自动校准失败时的红框手标兜底指引
    └── schemas.md                 # merge_spec / clips_manifest 及输出 JSON 示例
```

## 快速安装（免费）

### 1. 安装 Skill 到 AI Agent

```bash
npx skills add griftt/HighlightMoment --skill cliphoop-cli
```

### 2. 下载 `cliphoop` 单文件 CLI 与模型

从 GitHub Releases（`https://github.com/griftt/HighlightMoment/releases/latest/download/`）下载并校验单文件二进制（路径相对于本 Skill 目录）：

- **macOS (Apple Silicon arm64)**：`bash scripts/install_cliphoop.sh`
- **Windows (x64 PowerShell)**：`powershell -ExecutionPolicy Bypass -File scripts/install_cliphoop.ps1`

安装 FFmpeg 后运行 `cliphoop doctor --json && cliphoop models download --json && cliphoop models verify --json`。完整步骤见 `INSTALL.md`。

## 维护者自检（仓库内使用）

```bash
# 验证 skills CLI 能识别出 cliphoop-cli
npx --yes skills add . --list

# 校验 Skill 目录完整性与 models/manifest.json 同步状态（不产出 zip）
python3 cross/scripts/build_skillpay_package.py --verify-only

# 如需生成独立 zip 归档包（默认输出 dist/cliphoop-cli-skillpay.zip）
python3 cross/scripts/build_skillpay_package.py
```
