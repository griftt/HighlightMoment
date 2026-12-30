# PR-2.3 完成报告：Android 原生媒体插件与系统护栏

## 1. 改动边界确认
- 仅在 `cross/apps/cliphoop-app/` 下新增与修改文件（`git status --short` 仅显示 `?? cross/`），未触碰 `cross/crates/`、`cross/scripts/`、`cross/models/` 或现有 macOS/iOS 文件；未执行 `git commit` / `git push`。

## 2. Kotlin Tauri v2 Mobile Plugin 模块清单
位于 `cross/apps/cliphoop-app/src-tauri/gen/android/app/src/main/java/com/cliphoop/app/media/`（用户源码目录，每次 `tauri android build` 稳定保留编译）：
1. **`AndroidMediaStoreHelper.kt`**（10.5 KB）：
   - SAF `ACTION_OPEN_DOCUMENT`（支持多选与 `takePersistableUriPermission`）及 Android Photo Picker `PickVisualMedia` / `PickMultipleVisualMedia` 选片；
   - 通过 `ParcelFileDescriptor` + `MediaMetadataRetriever` 零拷贝流式探测 `content://` URI 视频元信息（宽、高、时长、fps、rotation、音频轨、文件大小），绝不拷贝 GB 级原片；
   - 通过 `MediaStore.Video.Media`（API 29+ `IS_PENDING` 原子写入 `Movies/ClipHoop`，API 26–28 兼容 `MediaScannerConnection.scanFile`）将导出成片写入系统相册并刷新媒体库。
2. **`AndroidVideoPipeline.kt`**（15.5 KB）：
   - 引入 `androidx.media3:media3-exoplayer:1.5.1`、`media3-transformer:1.5.1`、`media3-effect:1.5.1`、`media3-common:1.5.1`；
   - **ExoPlayer 硬件播放控制器**：支持整场切片队列预加载（`DefaultLoadControl`）、切球选段、播放/暂停、精准 seek、倍速（`0.25x–4.0x`）与 180° 状态管理；
   - **Media3 Transformer 硬件导出管线**：支持单段裁剪（`ClippingConfiguration`）、多段拼接（`EditedMediaItemSequence`）、180° 旋转（`ScaleAndRotateTransformation`）、9:16 篮筐锚点 NDC `Crop` + 严格 `1080x1920` `Presentation` 缩放、`ProgressHolder` 实时进度推送（`android-export-progress`）、立即取消清理及导出完成后自动写入系统相册。
3. **`ClipHoopAnalysisService.kt`**（11.1 KB）：
   - 声明 `foregroundServiceType="dataSync|mediaProcessing"` 前台保活服务（API 35+ 自动启用 `FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING | DATA_SYNC`，API 29–34 使用 `DATA_SYNC`），提供通知栏实时进度条与一键取消动作；
   - 监听 `PowerManager.OnThermalStatusChangedListener` 输出热降速等级（`normal` / `throttle_light` / `throttle_heavy` / `pause_recommended`）并推送 `android-thermal-status`；
   - 实现 `ComponentCallbacks2.onTrimMemory` 触发释放 ONNX 与缩略图缓存事件 `android-memory-trim`。
4. **`AndroidFrameExtractor.kt`**（14.2 KB）：
   - 基于 `MediaExtractor` + `MediaCodec` 直接通过 `ParcelFileDescriptor` 读取 `content://` URI，按目标间隔硬解并缩放/翻转（180°）为 `<=1280x720` 紧凑 `RGB_888` 帧（含 `MediaMetadataRetriever` 安全回退）；
   - 预留清晰函数式接口 `FrameInferenceSink.onRgb720pFrame(frame: ExtractedRgbFrame): Boolean`，供后续合入 `cliphoop-core` 直接喂给 NNAPI / XNNPACK 推理。
5. **`ClipHoopMediaPlugin.kt`**（13.5 KB）：
   - 标准 `@TauriPlugin` 类，通过 `@Command` 与 `@ActivityCallback` 暴露 12 个原生指令并与 Rust 侧插件桥接。

## 3. Rust 桥接、Manifest 与前端路由
- **Rust 插件桥接（`src-tauri/src/android/mod.rs` & `lib.rs`）**：注册 `cliphoop-android-media` Tauri v2 Mobile Plugin（Android 侧 `register_android_plugin("com.cliphoop.app.media", "ClipHoopMediaPlugin")` 并以 `run_mobile_plugin_async` 桥接 12 个 `android_*` Command；桌面侧按 `#[cfg]` 零警告隔离）。
- **AndroidManifest.xml（适配 Android 13–15 / API 33–36+）**：补齐 `FOREGROUND_SERVICE`、`FOREGROUND_SERVICE_DATA_SYNC`、`FOREGROUND_SERVICE_MEDIA_PROCESSING`、`POST_NOTIFICATIONS`、`READ_MEDIA_VIDEO`、`READ_MEDIA_VISUAL_USER_SELECTED`、旧版 `maxSdkVersion` 存储回退权限及 `ClipHoopAnalysisService` 服务声明。
- **前端 `src/bridge/ipc.ts`**：新增 `isAndroidRuntime` / `detectRuntimePlatform` 三路自动路由（Android Tauri 走 `android_*` 插件命令，桌面 Tauri 沿用 PR-2.2 `media_*` FFmpeg 管线，浏览器预览走 Mock 适配器）。

## 4. 实测验证结果

| 验证项 | 命令 | 结果 |
| :--- | :--- | :--- |
| Android Debug APK 完整构建 | `pnpm tauri android build --debug --target aarch64 --apk` | **PASS（耗时 47s）**，产出 `src-tauri/gen/android/app/build/outputs/apk/universal/debug/app-universal-debug.apk`（**276 MB**，含 arm64-v8a debug `libcliphoop_app_lib.so` + Media3 + 5 个 Kotlin 模块） |
| Android Rust 交叉检查 | `cargo check --target aarch64-linux-android` | **PASS（1.75s，0 错误 0 警告）** |
| 桌面端 Rust 单测 | `cargo test` | **PASS（6/6 通过，4.67s）** |
| 桌面端 Clippy 零警告 | `cargo clippy --all-targets -- -D warnings` | **PASS（0 warning / 0 error）** |
| 前端类型检查、构建与单测 | `pnpm run typecheck && pnpm run build && pnpm test` | **PASS（3 个测试文件，14/14 通过）** |
