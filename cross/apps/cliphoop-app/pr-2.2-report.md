# PR-2.2 完成报告：桌面 FFmpeg 媒体管线 + Canvas 视频播放器

## 1. 改动边界确认
- 仅改动 `cross/apps/cliphoop-app/` 下文件（`git status --short` 仅显示 `?? cross/`），未触碰 `cross/crates/`、`cross/scripts/`、`cross/models/` 或现有 macOS/iOS 文件；未执行 `git commit` / `git push`。

## 2. 新增与更新模块
- **Rust 媒体管线（`src-tauri/src/media/`，桌面实现按 `#[cfg(not(target_os = "android"))]` 隔离）**：
  - `types.rs`：全平台共享 DTO（`MediaProbeResult`、`ExtractedFrame`、`ExtractedAudioClip`、`StreamControlRequest`、`StreamFramePayload`、`DesktopExportJobSpec`、`DesktopExportOutcome`、`MediaCapabilities`）。
  - `locator.rs`：优先探测内置 `resources/ffmpeg/`，次选环境变量，最终回退系统 `PATH`（含 macOS Homebrew 路径）；默认 `-threads 4`；自动探测硬件解码（Windows `d3d11va` / macOS `videotoolbox`）与最优 H.264 编码器（Windows `h264_nvenc` / `h264_qsv` / `h264_amf`，macOS `h264_videotoolbox`，经 1 帧冒烟测试后失败安全回退 `libx264`）。
  - `probe.rs`：`ffprobe` JSON 解析宽高、fps、时长、旋转角（兼容 `tags.rotate` 与 FFmpeg 7–9 `side_data_list` display matrix，归一化到 `0..360`）、音频轨与编解码信息。
  - `decoder.rs`：硬件优先 + CPU 安全回退的精准 seek 单帧解码（JPEG / WebP / RGBA）、16 张手动标筐候选帧采样、WAV 音频段提取。
  - `stream.rs`：`FrameStreamManager` 连续 MJPEG / RGBA 推帧流，通过 Tauri `Channel<StreamFramePayload>` 推给前端，支持播放/暂停/倍速（`0.25x–4x`）/取消立即 `kill + wait` 子进程（带 `Drop` 兜底防泄漏）。
  - `exporter.rs`：单段原比例优先 `-c copy` 无损直切（180° 倒置通过 `-display_rotation:v:0` 写旋转元数据零重编码）；合并与 9:16 篮筐锚点裁切（严格 `1080x1920`）优先硬件编码器并支持运行时回退 `libx264`，通过 `cliphoop://export-progress` 推送实时进度与取消清理。
  - `ipc/commands.rs` & `lib.rs`：注册 12 个 `media_*` Command，Android 侧返回清晰降级错误，保持命令表一致。
- **前端播放器与交互叠加层**：
  - `src/components/VideoCanvasPlayer.tsx`：基于 `<canvas>` 接收 Tauri `Channel` 推帧渲染（Mock 模式平滑降级为实时程序化球场画面），支持 180° 实时翻转预览、9:16 篮筐锚点安全框、篮筐/球员识别框叠加、手动拖拽 `RimMarkBox` + 16 候选帧 + **3 / 8 / 12** 质量进度条、WebAudio `AudioSyncClock` 同步播放，并在卸载/切段时自动调用 `cancelVideoStream`。
  - `src/bridge/{types,ipc,mockAdapter}.ts` 与 `src/components/desktop/DesktopApp.tsx`：完整打通媒体 IPC 契约与桌面审核台/导入向导接入。

## 3. 实测验证结果

| 验证项 | 实测命令 | 结果与关键指标 |
| :--- | :--- | :--- |
| Rust 媒体集成与单测 | `cd src-tauri && cargo test -- --nocapture` | **PASS（6/6 通过，耗时 4.45s）** |
| 精准 seek 实测 | `accurate_seek_extracts_single_jpeg_rgba_and_16_candidate_frames_plus_audio` | 单帧 JPEG 精准 seek **277 ms**（`used_hwaccel=true` VideoToolbox，18,881 bytes）；RGBA 字节数精确匹配；16 候选帧与 RIFF WAV 音频提取通过 |
| 原比例 `-c copy` + 180° 元数据导出 | `desktop_export_lossless_copy_with_180_metadata_and_9x16_1080x1920_crop_and_cancel` | **45 ms**（`encoder=copy`，`stream_copy_used=true`，`ffprobe` 校验 `1280x720`、`rotation_deg=180`、含 AAC 音频） |
| 9:16 篮筐锚点合并导出 | 同上 | **682 ms**（`encoder=h264_videotoolbox`，`ffprobe` 严格校验 `1080x1920`、含 AAC 音频、100% 进度事件） |
| 流与导出取消防泄漏 | `frame_stream_pushes_frames_and_cancels_immediately_without_leaking_children` + `pgrep -x ffmpeg` | 立即终止并清理未完成输出文件，`active_count=0`，`no-stray-ffmpeg` |
| Rust Clippy 零警告 | `cargo clippy --all-targets -- -D warnings` | **PASS（0 warning / 0 error）** |
| Android 编译兼容性 | `cargo check --target aarch64-linux-android` | **PASS（1.83s，桌面 FFmpeg 按 `cfg(not(target_os = "android"))` 干净隔离）** |
| 前端类型检查、构建与单测 | `pnpm run typecheck && pnpm run build && pnpm test` | **PASS（3 个测试文件，13/13 通过，零 stderr）** |
