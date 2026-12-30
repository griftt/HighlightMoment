# ClipHoop CLI Skill

`cliphoop-cli` 是面向 AI Agent（Antigravity / Claude Code / Codex / OpenClaw 等）及 SkillPay 的跨平台篮球视频分析 Skill，驱动单文件 Rust CLI `cliphoop`（支持 macOS arm64 + CoreML 与 Windows x64 + DirectML / CPU）。

三种检测模式：

- **本地离线检测**：不传 `--ai-decision`，零上传。
- **决策模型复核**：独立 `cliphoop review --manifest clips_manifest.json`，必须基于当前已有片段文件，逐个生成慢放静音复核媒体送云端裁决；`analyze --ai-decision` 仍保留检测 + 复核一体用法。
- **宽召回扫球 → 云端裁决**：`--ai-decision --ai-mode scan`，自动定位/追踪篮筐 + 8fps 宽召回扫球聚类，全部候选交云端裁决（等价旧版 `--decision-model gemini-decision-2`）。
- **HTML 片段审片页**：`cliphoop review-ui --manifest clips_manifest.json --output review.html`，离线预览片段、打标签、标正确/错误、修改分组，并导出更新后的 manifest。

## 目录结构

```text
cliphoop-cli/
├── SKILL.md                       # Agent 工作流规范（name: cliphoop-cli）
├── INSTALL.md                     # macOS / Windows 安装与初始化指南
├── models/manifest.json           # 5 个 FP16 ONNX 模型体积与 SHA-256 清单
├── scripts/
│   ├── install_cliphoop.sh        # macOS arm64 一键下载 + SHA-256 校验脚本
│   └── install_cliphoop.ps1       # Windows x64 一键下载 + SHA-256 校验脚本
└── references/
    ├── manual-rim-box.md          # 自动校准失败时的红框手标兜底指引
    └── schemas.md                 # merge_spec / clips_manifest 及输出 JSON 示例
```

## 快速安装

- **macOS (Apple Silicon arm64)**：`bash scripts/install_cliphoop.sh`
- **Windows (x64 PowerShell)**：`powershell -ExecutionPolicy Bypass -File scripts/install_cliphoop.ps1`

安装 FFmpeg 后运行 `cliphoop doctor --json && cliphoop models download --json && cliphoop models verify --json`。完整步骤见 `INSTALL.md`。

## 打包 SkillPay 上传包（仓库内维护者使用）

```bash
python3 cross/scripts/build_skillpay_package.py
# 输出 dist/cliphoop-cli-skillpay.zip（校验 < 3 MB、无 .onnx/大二进制、YAML frontmatter 完整）
```

## 安装到本地 Agent 目录测试

```bash
mkdir -p ~/.gemini/config/skills/cliphoop-cli
unzip -o dist/cliphoop-cli-skillpay.zip -d ~/.gemini/config/skills/cliphoop-cli
```
