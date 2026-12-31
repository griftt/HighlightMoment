# HighlightMoment 跨平台 CLI 设计（Windows / macOS）

> **⚠️ 历史归档**：本文档对应的旧版 Python `highlightmoment-cli/` 已从仓库移除，由免 Python 单文件 Rust CLI `cliphoop-cli` 取代（源码位于 `cross/crates/cliphoop-cli/`，AI Agent Skill 位于 `skills/cliphoop-cli/`）。保留本文档仅作历史架构追溯。

- 日期：2026-12-16
- 状态：已归档（由 `cliphoop-cli` 取代）

## 1. 背景与目标

HighlightMoment 目前的核心识别能力在 `VideoAnalysisSDK`（Swift + CoreML + AVFoundation），只能跑在 Apple 平台。希望提供一套能在 Windows 和 macOS 本地运行的命令行工具，把「进球检测 + 剪辑」能力交给大模型 / agent 调用。

目标：

1. 一套 Python 代码同时支持 Windows 和 macOS，不依赖 Mac 远程服务。
2. 第一版只做「进球检测 + 剪辑 + 缩略图」，输出结构化 JSON，方便 agent 解析。
3. 安装方式采用「下载脚本目录 + 阅读文档自行安装依赖」，不要求发布 pip 包或独立 exe。
4. 识别结果与现有 Swift 版对齐即可，允许小幅差异。

非目标（第一版不做）：

- 球员分组 / ReID / pose 模型
- 云端推理、Gemini 球员消歧
- GUI、场次管理、标签管理
- pip 包发布、PyInstaller 独立可执行文件
- 修改 Mac App 和 Swift SDK

## 2. 已确认的决策

| 决策项 | 结论 |
|---|---|
| 实现语言 | Python 3.10+ |
| 推理运行时 | ONNX Runtime；自动检测操作系统与可用算力，选择当前机器最优后端（macOS CoreML GPU/Metal MPS → CoreML → CPU，Windows CUDA/DirectML → CPU），`--provider` 可覆盖 |
| 视频解码 | OpenCV（`opencv-python-headless`） |
| 剪辑 / 缩略图 | `imageio-ffmpeg` 自带的静态 ffmpeg |
| 分发方式 | 可直接下载的脚本目录（`SKILL.md` + `hm.py` + `requirements.txt` + 模型清单），不要求 `pip install` 本工具 |
| 依赖安装 | 写成文档（`SKILL.md` / `INSTALL.md`）给 AI 阅读后执行，同时提供 `doctor` 命令自检 |
| 模型 | `models/yolo26s_3cls_mix_20261213.pt` 导出为 ONNX，首次运行按需下载，sha256 校验 |
| Windows 硬件 | GPU 可选；CPU 兜底；通过 provider 自动选择 |
| 与 Swift 版对齐 | 对齐即可，允许事件时间 ±1 秒或一个采样窗口的差异 |

## 3. 目录结构

在仓库根目录新增 `highlightmoment-cli/` 目录，与 Swift SDK 并列，互不依赖。模型权重不重复提交到该目录（`models/` 下只放 `manifest.json`，ONNX 作为 Release 资产提供；开发期可放本地 ONNX 并 gitignore）。发布时把 `highlightmoment-cli/` 目录打包成 zip 作为 GitHub Release 资产，用户下载解压即可使用。

**自包含约束**：`highlightmoment-cli/` 相关的所有文件——代码、测试、`SKILL.md` / `INSTALL.md`、模型清单、导出脚本、本地辅助脚本——全部放在 `highlightmoment-cli/` 目录内，不修改仓库根目录的 `models/`、`VideoAnalysisSDK/`、`HighlightMoment/` 或其它现有文件。`scripts/export_onnx.py` 只读取训练权重（路径由参数传入，默认指向仓库根目录 `models/`），输出写回 `highlightmoment-cli/models/`。唯一可选的例外是 GitHub Actions 的 workflow 文件必须位于仓库根目录 `.github/workflows/`；如需 CI，只放一个极薄的调用入口，测试逻辑与脚本仍在 `highlightmoment-cli/` 内（也可只用目录内的 `scripts/run-tests.sh` 本地执行）。

```
highlightmoment-cli/
  SKILL.md                    # agent 入口说明：能力、命令、结果解读、安装步骤
  INSTALL.md                  # 环境依赖与安装步骤（给 AI 逐条执行）
  hm.py                       # 唯一入口脚本
  requirements.txt
  models/
    manifest.json             # 模型文件名、sha256、下载地址、大小
  src/
    highlightmoment_cli/
      __init__.py
      config.py               # AnalysisConfig + SensitivityParams（对应 Swift 配置）
      errors.py               # ErrorCode 枚举 + HMError + 告警码枚举
      models/
        registry.py           # 模型下载 / 缓存 / 校验
        yolo_onnx.py          # YOLO ONNX 推理 + 预处理 + NMS
      tracking/
        kalman.py             # BallKalmanFilter
        ball_tracker.py       # BallTracker（含 ByteTrack）
      logic/
        analysis_logic.py     # 校准 + 双阶段穿框状态机 + sensitivity
        net_motion.py         # 篮网残余运动验证
      video/
        reader.py             # 读帧、时间戳、rotate180、时间段
        clipper.py            # ffmpeg 切片
        thumbs.py             # 缩略图
      jobs.py                 # 后台任务与状态
      output/
        schema.py             # 结果 JSON 结构与序列化
      doctor.py               # 环境自检
  scripts/
    export_onnx.py            # 用 ultralytics 把 .pt 导出为 ONNX（开发期使用）
    run_tests.py              # 目录内测试入口（本地 / CI 共用，纯 Python）
  tests/
    unit/
    integration/
    parity/                   # 与 Swift 版对齐的基线结果
```

`hm.py` 只做入口转发：把 `src/` 加入 `sys.path` 后调用 `highlightmoment_cli.cli.main()`，用户和 agent 始终只需要执行 `python hm.py ...`。

## 4. 模块与 Swift 映射

| Swift 现状 | Python 实现 | 说明 |
|---|---|---|
| `AnalysisLogicService.swift`（738 行） | `logic/analysis_logic.py` | 逐行移植校准、双阶段穿框状态机；`SensitivityParams` 三组数值原样搬运 |
| `BallKalmanFilter.swift` | `tracking/kalman.py` | 状态、噪声参数与 Swift 一致 |
| `BallTracker.swift` / `LegacyBallTracker.swift` / `ByteTrackBallTracker.swift` / `OCSortBallTracker.swift` | `tracking/ball_tracker.py` | 第一版全部实现（默认 `ocSort`），与 Swift 对齐 |
| `NetMotionVerification.swift`（319 行） | `logic/net_motion.py` | 帧差像素占比，阈值与 Swift 一致 |
| `VideoAnalysisService.swift`（读帧、自适应采样、回调） | `video/reader.py` + 流程编排 | 读取旋转元数据（对齐 Swift `preferredTransform`）并输出显示方向帧；按 Swift 规则缩放到 1280×720 / 720×1280 解码尺寸；按 PTS 时间戳自适应采样：校准期/篮筐活跃期约 32Hz，常态 `frameSkip/30 - 0.004` 间隔；支持时间段、rotate180、周期重校准；左右旋转（`swapsAxes`）时跳过篮网采样 |
| `VideoClipService.swift`（AVFoundation） | `video/clipper.py` | 与 Swift 一样边识别边剪辑：事件确认后立即提交后台剪辑任务（最多 2 个并发），分析结束前等待全部切片落盘；文件名 `clip_<index>_<int(timestamp)>s.mp4`；Swift 用 Passthrough 无损直通，CLI 用 ffmpeg 重新编码保证跨平台帧精确（允许的小差异） |
| `CoreMLInferenceService` | `models/yolo_onnx.py` | 640×640 letterbox、置信度/NMS 参数与 `InferenceConfig` 对齐 |

`VideoAnalysisConfig` 中第一版需要的字段：`frameSkip`、`calibrationFrames`、`startTime`、`endTime`、`eventWindow`、`eventCooldown`、`targetZoneHeight`、`targetZoneBelowHeight`、`sensitivity`、`ballTracker`、`rotate180`、`initialCalibratedBox`、`startingEventIndex`、`emitAmbiguousGoals`、`netMotionVerification`、`netMotionThreshold`、`netMotionConfirmThreshold`、`periodicRecalibrationInterval`、`inferenceConfig`（confidenceThreshold / nmsThreshold / maxDetections）。已废弃字段不移植。`enableLockedRimROI` 第一版不实现（Swift 默认关闭）。

## 5. 模型与运行时

### 5.1 模型导出

- `scripts/export_onnx.py` 使用 `ultralytics` 加载 `models/yolo26s_3cls_mix_20261213.pt`，导出 ONNX（输入 1×3×640×640，输出与现有 CoreML 后处理口径一致）。
- 导出后用 ONNX Runtime 跑一张样例图，与 `.pt` 输出比对，确认类别顺序（0 basketball / 1 rim / 2 person）和框坐标格式。
- 导出的 ONNX 与 sha256 写入 `models/manifest.json`，并上传到 GitHub Release 资产。

### 5.2 模型下载与缓存

- 缓存目录：macOS `~/Library/Caches/highlightmoment/models/`，Windows `%LOCALAPPDATA%\highlightmoment\models\`。
- `hm.py models download` 按 manifest 下载并校验 sha256；`analyze` 首次运行发现模型缺失时自动下载；`--no-download` 时直接报错并提示手动放置路径。
- `--model <path>` 可指定本地 ONNX 文件，绕过缓存。

### 5.3 平台与算力自动选择

启动时自动检测操作系统与可用算力，选择当前机器最优的推理后端，无需用户手动配置：

| 平台 | 探测顺序 | 说明 |
|---|---|---|
| macOS | `mps`（`CoreMLExecutionProvider` + `MLComputeUnits=CPUAndGPU`）→ `coreml`（`CoreMLExecutionProvider` 默认 All，含 Neural Engine）→ `cpu` | `mps` 是 ONNX Runtime 在 macOS 上使用 Metal GPU 的路径（与 PyTorch MPS 同一块 GPU；ORT 没有独立的 MPS EP，不引入 torch）；`mps` warmup 失败自动降级 `coreml` → `cpu`；Intel Mac 同样按此顺序，不可用则降级 |
| Windows | `CUDAExecutionProvider` → `DmlExecutionProvider` → `CPUExecutionProvider` | 有 NVIDIA 显卡且装了 `onnxruntime-gpu` 时走 CUDA；否则有 DirectML 时走任意 GPU；都没有则 CPU |

- 平台检测用 `sys.platform` / `platform.system()`，同时决定缓存目录、进程取消方式和 ffmpeg 路径。
- 用 `onnxruntime.get_available_providers()` 枚举实际可用后端，再按上表顺序创建 session，并用一张全零输入做一次 warmup 推理验证；创建或推理失败则自动降级到下一个后端，并在 stderr 记录降级原因。
- 结果 JSON 的 `summary.provider` 记录最终实际使用的后端（如 `mps` / `coreml` / `cuda` / `dml` / `cpu`）。
- `--provider auto` 为默认值；`--provider cpu|cuda|coreml|mps|dml` 可强制指定，强制指定不可用时直接报错（退出码 4），不静默降级。
- `hm.py doctor` 输出：操作系统、CPU、检测到的 GPU、已安装的 onnxruntime 包与可用 provider、最终选择的 provider，以及一次小样本推理耗时（ms/帧），用于确认加速确实生效。
- 依赖分层：
  - 必装：`onnxruntime`、`numpy`、`opencv-python-headless`、`imageio-ffmpeg`
  - macOS：默认 `onnxruntime` 已包含 CoreML EP（`mps` 走 `MLComputeUnits=CPUAndGPU`，`coreml` 走默认 All），无需额外安装；不引入 PyTorch/MPS 依赖
  - Windows 可选加速：有 NVIDIA 显卡装 `onnxruntime-gpu`（CUDA）；其他显卡装 `onnxruntime-directml`（DirectML）。`INSTALL.md` 给出检测显卡的命令（如 `nvidia-smi`）和对应安装命令，由 AI 按机器情况选择执行

## 6. CLI 接口

命令名统一为 `python hm.py <command>`（Windows 用 `py -3 hm.py`）。

```
hm.py analyze <video> [--out DIR] [--sensitivity strict|balanced|highRecall]
                      [--start S] [--end S] [--rotate180] [--frame-skip N]
                      [--lead 4] [--trail 2] [--no-clip] [--thumbs/--no-thumbs]
                      [--provider auto|cpu|cuda|coreml|mps|dml]
                      [--model PATH] [--no-download]
                      [--log-level debug|info|warn|error] [--log-file PATH] [--debug]
                      [--job] [--json]
hm.py status <jobId> [--json]
hm.py wait <jobId> [--timeout S]
hm.py cancel <jobId>
hm.py clip <video> --events result.json --out DIR [--lead 4] [--trail 2]
hm.py models list | download
hm.py doctor [--json]
hm.py version
```

约定：

- `analyze` 默认同步执行；`--job` 启动后台进程并立即返回 `{"jobId": "...", "status": "running"}`。
- stdout 只输出最终 JSON；进度、日志写 stderr。
- 退出码：0 成功，2 输入错误（文件不存在、参数非法），3 模型错误（缺失/校验失败），4 运行错误，130 用户取消。
- 错误信息同时以可读文本写 stderr，并在 `--json` 时附带 `{"error": {"code": "...", "message": "...", "stage": "...", "hint": "..."}}`。
- 任务状态文件存于输出目录下的 `.hm-job.json`（或系统临时任务目录），记录 `jobId`、`status`、`progress`、`pid`、`resultPath`；`cancel` 用 SIGTERM（Windows 用 `taskkill /T /F`）。

### 结果 JSON

```json
{
  "schemaVersion": 1,
  "video": {
    "path": "/abs/path/video.mp4",
    "duration": 3600.0,
    "fps": 30.0,
    "width": 1920,
    "height": 1080,
    "rotate180": false
  },
  "config": {
    "sensitivity": "balanced",
    "frameSkip": 3,
    "startTime": null,
    "endTime": null
  },
  "model": {
    "name": "yolo26s_3cls_mix_20261213",
    "sha256": "..."
  },
  "summary": {
    "goals": 12,
    "confirmed": 12,
    "ambiguous": 0,
    "elapsedSec": 185.2,
    "provider": "cpu",
    "log": "/out/logs/analyze-20261216-120000.log"
  },
  "events": [
    {
      "index": 1,
      "timestamp": 183.4,
      "start": 179.4,
      "end": 185.4,
      "confidence": 0.92,
      "status": "confirmed",
      "clip": "/out/clip_1_183s.mp4",
      "thumb": "/out/thumbs/001.jpg"
    }
  ],
  "warnings": []
}
```

- `status` 取值 `confirmed` / `ambiguous`（仅在 `emitAmbiguousGoals` 开启时出现）。
- `--no-clip` 时 `clip` 字段为 `null`；`--no-thumbs` 时 `thumb` 为 `null`。
- 切片命名与 Swift 版对齐：默认 `clip_<index>_<int(timestamp)>s.mp4`（如 `clip_1_183s.mp4`），`includeTimestampInFilename=false` 时为 `clip_<index>.mp4`；序号 `index = startingEventIndex + 事件计数`，从 1 开始。

## 6.1 跨平台兼容要点（macOS / Windows）

- **入口一致**：macOS 用 `python3 hm.py ...`，Windows 用 `py -3 hm.py ...`，同一份代码、同一套参数、同一份 JSON 输出。
- **编码**：`hm.py` 启动时把 stdout/stderr 强制设为 UTF-8（`sys.stdout.reconfigure(encoding="utf-8")`），避免 Windows 控制台默认 GBK 导致中文 JSON 乱码或报错。
- **路径**：全部使用 `pathlib`，结果里输出绝对路径；文档给出含空格/中文路径的引号写法（Windows 用双引号，macOS 用单引号或转义）。
- **缓存目录**：macOS `~/Library/Caches/highlightmoment/models/`，Windows `%LOCALAPPDATA%\highlightmoment\models\`。
- **进程取消**：macOS/Linux 用 SIGTERM，Windows 用 `taskkill /PID <pid> /T /F`；不使用 POSIX-only API。
- **ffmpeg**：统一通过 `imageio-ffmpeg` 获取静态二进制路径，两个平台都不要求用户单独安装 ffmpeg。
- **推理后端**：自动检测平台与可用算力（macOS CoreML GPU/Metal MPS → CoreML → CPU；Windows CUDA → DirectML → CPU），warmup 失败自动降级，实际使用的后端写入结果 JSON 的 `summary.provider`。
- **CI**：GitHub Actions 同时跑 macOS 和 Windows 两个 runner 的单元测试与端到端测试。

## 6.2 错误反馈与日志

### 错误反馈给 agent

- 任何阶段失败都不得静默吞掉：顶层统一捕获异常，输出可操作的错误信息。
- **错误码必须来自固定枚举**：`errors.py` 定义 `ErrorCode(str, Enum)`，代码中禁止出现自由字符串错误码；所有异常统一包装为 `HMError(code: ErrorCode, message, stage, hint, cause)`。
- 错误对象统一字段：`code`（枚举值）、`message`（人可读）、`stage`（`validate` / `model` / `provider` / `decode` / `inference` / `logic` / `clip` / `output` / `job`）、`hint`（建议的修复动作，如安装命令或参数调整）。
- 错误码枚举（初版，新增只能追加，不改名不复用）：

| 错误码 | 阶段 | 退出码 | 触发条件 | hint 示例 |
|---|---|---|---|---|
| `INVALID_ARGUMENT` | validate | 2 | 参数缺失、取值非法、组合冲突 | 检查 `--help` 中该参数的可选值 |
| `UNSUPPORTED_PLATFORM` | validate | 2 | 非 macOS / Windows | 仅支持 macOS 与 Windows |
| `VIDEO_NOT_FOUND` | validate | 2 | 视频路径不存在 | 检查路径与引号写法 |
| `VIDEO_UNREADABLE` | decode | 2 | 无法打开/解码视频 | 确认文件未损坏、编码为 MP4/MOV |
| `INVALID_TIME_RANGE` | validate | 2 | `start`/`end` 越界或 `start >= end` | 调整 `--start` / `--end` |
| `OUTPUT_DIR_NOT_WRITABLE` | output | 4 | 输出目录无法创建或写入 | 换一个可写目录 |
| `MODEL_NOT_FOUND` | model | 3 | 缓存和指定路径都没有模型 | 运行 `hm.py models download` |
| `MODEL_DOWNLOAD_FAILED` | model | 3 | 网络错误或下载中断 | 检查网络后重试，或手动放置模型 |
| `MODEL_CHECKSUM_MISMATCH` | model | 3 | sha256 与 manifest 不符 | 删除缓存模型后重新下载 |
| `MODEL_LOAD_FAILED` | model | 3 | ONNX 加载失败 | 重新下载或检查 `--model` 文件 |
| `MODEL_INFERENCE_FAILED` | inference | 4 | 推理持续失败 | 查看日志，尝试 `--provider cpu` |
| `PROVIDER_UNAVAILABLE` | provider | 4 | `--provider` 指定后端不可用 | 运行 `hm.py doctor` 查看可用后端 |
| `PROVIDER_INIT_FAILED` | provider | 4 | 所有可用后端初始化/预热均失败 | 运行 `hm.py doctor`，检查运行时安装 |
| `FFMPEG_NOT_FOUND` | clip | 4 | 找不到 ffmpeg 可执行文件 | 重新安装 `imageio-ffmpeg` |
| `FFMPEG_FAILED` | clip | 4 | 切片/抽帧命令返回非零 | 查看日志中的 ffmpeg 输出 |
| `CLIP_EXPORT_FAILED` | clip | 4 | 切片文件未生成 | 检查磁盘空间与输出目录权限 |
| `OUTPUT_WRITE_FAILED` | output | 4 | 结果 JSON / 缩略图写入失败 | 检查磁盘空间与权限 |
| `JOB_NOT_FOUND` | job | 2 | jobId 不存在 | 检查 jobId 或任务是否已清理 |
| `JOB_CANCEL_FAILED` | job | 4 | 无法终止后台进程 | 手动结束对应 pid |
| `INTERNAL_ERROR` | any | 4 | 未归类的异常 | 附带堆栈，请反馈日志文件 |
| `CANCELLED` | any | 130 | 用户或 `cancel` 终止任务 | — |

- 非致命告警使用固定告警码枚举（`WarningCode`），写入结果 JSON `warnings` 与日志：`PROVIDER_FALLBACK`（自动降级后端）、`FRAME_INFERENCE_FAILED`（单帧推理失败已跳过）、`CALIBRATION_LOW_CONFIDENCE`（校准帧偏少/未锁稳）、`THUMBNAIL_FAILED`、`CLIP_FAILED`（单段切片失败但其余继续）、`PARTIAL_DECODE`（视频尾部提前结束）。
- stderr 打印完整错误；`--json` 模式下同时在 stdout 输出 `{"ok": false, "error": {...}}`，退出码对应第 6 节的约定。
- 错误同时写入本次运行的日志文件（ERROR 级别 + 堆栈），并在输出目录保留，便于 agent 或用户回看。
- 后台任务失败时，把 `status: "failed"` 和错误对象写入任务状态文件；`status` / `wait` 返回同样的错误信息，`wait` 以对应非零退出码结束。
- `--provider` 强制指定失败视为致命错误；自动模式下的降级记为 `PROVIDER_FALLBACK` 告警。

### 识别过程日志

- 每次 `analyze` 在输出目录创建日志文件：`<out>/logs/analyze-<YYYYMMDD-HHMMSS>.log`（`--log-file` 可覆盖路径）。日志文件路径写入结果 JSON 的 `summary.log`。
- 格式：每行 `时间戳 [级别] [模块] 消息`；`--log-level` 控制级别（默认 `info`，`--debug` 等价于 `debug`）。可选 `--log-format jsonl` 输出逐行 JSON 方便 agent 解析。
- 记录内容：
  - 启动：CLI 版本、操作系统/架构、Python 版本、依赖版本、选中的 provider、完整配置、模型名与 sha256、视频元数据（路径、时长、fps、分辨率）。
  - 校准：参与校准的帧数、锁定的篮筐框、重校准事件。
  - 识别进度：每 N 帧（默认约每 5 秒或每 100 个采样帧）记录帧号、时间戳、推理耗时、检测到的 ball/rim/person 数量；`debug` 级别记录每个检测框坐标。
  - 状态机决策：阶段 1 候选、阶段 2 确认、超时兜底、冷却跳过、篮网验证采样值与阈值比较，以及每个事件被确认/待确认/拒绝的原因。
  - 剪辑：每段切片的起止时间、ffmpeg 参数、输出路径与耗时。
  - 结束：事件总数、耗时、告警汇总。
- 进度日志做限流（按时间或帧数间隔），保证 1 小时录像的 `info` 日志体积可控；详细逐帧数据只在 `debug` 级别输出。
- stderr 同步输出简洁进度（百分比、阶段），不重复日志文件的全部细节。

## 7. 安装与使用文档（给 AI 读）

`INSTALL.md` 必须让 AI 可以逐条执行并自检，内容包含：

1. 前置检查：Python 版本（3.10+），Windows 用 `py -3 --version`，macOS 用 `python3 --version`；无 Python 时给出官方安装地址。
2. 推荐用 `uv`（可选）：`uv venv` + `uv pip install -r requirements.txt`；没有 `uv` 时用 `python -m venv .venv` + `pip install -r requirements.txt`。
3. 依赖列表与用途：`onnxruntime`、`numpy`、`opencv-python-headless`、`imageio-ffmpeg`。
4. 可选 GPU 安装说明（Windows DirectML / CUDA）。
5. 模型获取：`python hm.py models download`，或手动把 ONNX 放到缓存目录；列出缓存路径和 sha256 校验方式。
6. 验证：`python hm.py doctor`，列出期望输出（Python 版本、依赖版本、ffmpeg 可用、provider、模型校验通过）。
7. 常见错误与处理：模型缺失、sha256 不符、provider 不可用、ffmpeg 缺失、视频路径含中文/空格时的引号写法。

`SKILL.md` 包含：能力说明、何时使用、各命令的参数与返回值、如何读取结果 JSON 与 `summary.log`、如何根据错误对象定位和修复问题、如何用缩略图复核、注意事项（第一版不含球员分组、默认本地运行不上传视频）。

## 8. 处理流程

1. 参数校验与模型准备（必要时下载）。
2. 打开视频，读取 fps / 宽高 / 时长与旋转元数据；按 Swift 规则缩放解码到 1280×720 或 720×1280 并转为显示方向（含 `rotate180`）；按 `startTime` / `endTime` 定位。
3. 逐帧读取并按 PTS 自适应采样：校准期与篮筐活跃期约 32Hz，常态按 `frameSkip` 换算的稀疏间隔；对采样帧执行 YOLO ONNX 推理，得到 ball / rim / person 检测框。
4. 校准阶段：前 `calibrationFrames` 帧收集 rim 框取中位数，锁定篮筐区域；支持 `initialCalibratedBox` 直接继承；开启 `periodicRecalibrationInterval` 时低频重校准。
5. 检测阶段：球追踪 + 双阶段穿框状态机（阶段 1 筐口/邻近区候选，阶段 2 篮网下方穿越确认），应用 `sensitivity` 参数、`eventWindow`、`eventCooldown`。
6. 篮网验证：开启 `netMotionVerification` 时，对每个原始帧（含未推理的跳帧，且在采样判断之前）记录篮网下方区域采样，进球后按阈值判定确认/待确认；`swapsAxes`（90°/270° 旋转元数据）时跳过采样。
7. 事件确认后立即触发后台剪辑任务（与 Swift 一样边识别边剪辑，最多 2 个并发）；需要时同时抽取 `timestamp` 处缩略图。分析循环结束后先结算 pending 事件与篮网复核，再等待全部后台剪辑/缩略图任务落盘。
8. 写结果 JSON 到 stdout（和/或输出目录 `result.json`）。

## 9. 测试与对齐

- 单元测试：校准取中位数、阶段 1/2 状态迁移、三种 sensitivity 边界、冷却、篮网验证阈值、Kalman 预测、错误对象字段完整性、日志文件生成与级别控制。
- 端到端测试：极短样例视频（CPU provider）跑通 analyze + clip，校验输出 JSON 结构和文件存在。
- 对齐测试：选取覆盖篮底 / 新机位机位的测试视频，分别跑 Swift 版与 Python 版，比较进球数量与事件时间（允许 ±1 秒或一个采样窗口），结果记录在 `tests/parity/`。
- CI：GitHub Actions macOS + Windows 矩阵，运行单元测试与端到端测试；测试命令封装在 `highlightmoment-cli/scripts/run_tests.py`，根目录 workflow 仅做薄调用（若启用）。

## 10. 风险与应对

| 风险 | 应对 |
|---|---|
| ONNX 与 CoreML 数值/后处理差异导致漏检或偏移 | 导出后逐张比对输出；对齐测试用多段视频回归 |
| 双阶段状态机 / 自适应采样移植遗漏 | 以 Swift 源码为准逐行核对，并用合成轨迹单测覆盖 |
| Windows 纯 CPU 性能慢 | 进度上报、`--job` 后台模式、`--frame-skip` 可调、文档说明预期耗时 |
| 视频旋转元数据与 rotate180 处理不一致 | 测试时覆盖带旋转元数据和倒挂素材 |
| ffmpeg 重新编码耗时 / 质量 | Swift 用 Passthrough 无损直通；CLI 默认 libx264 crf 18 保证帧精确（允许的小差异），后台最多 2 并发不阻塞识别，参数可配置 |
| 模型下载失败 | 支持手动放置 + `--no-download` + 明确错误提示 |

## 11. 范围外（后续演进）

- 球员分组 / ReID / pose（需单独设计跨平台 embedding，替代 Apple Vision FeaturePrint）
- MCP Server 包装（复用同一 CLI 与 JSON 输出）
- pip 包 / 独立 exe 分发
