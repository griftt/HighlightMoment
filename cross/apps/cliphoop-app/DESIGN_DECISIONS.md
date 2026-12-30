# ClipHoop PR-2.1 ~ PR-3.3 隐含品味与设计决策清单

> 本文档系统复盘 PR-2.1 至 PR-3.3 实现过程中，所有需求文档未显式写死、由工程侧自行拍板的视觉、交互、架构与工程取舍。每条均按 **① 当前决策 / ② 备选方案 / ③ 选择理由与权衡** 展开，便于老板逐条审阅与纠偏。

---

## 一、UI 视觉细节与动效品味

### 1.1 曜石黑阶梯色板 + 克制语义色
- **① 当前决策**：主底色采用极深曜石黑 `#050608` / `#0A0C11`，面板使用烟熏玻璃 `rgba(18, 21, 29, 0.72)` + `backdrop-filter: blur(22px)` + `1px solid rgba(255, 255, 255, 0.09)` 细描边；所有主 CTA 统一纯白胶囊（`#FFFFFF` 底 + `#06070A` 粗字）；语义强调色严格收敛为 3 种——篮球橙 `#FF8A2B`（篮筐/进球高亮）、翡翠绿 `#34D399`（确认保留/锁定/完成）、绯红 `#F87171`（剔除/终止），数值指标统一使用等宽字体 + `tabular-nums`。
- **② 备选方案**：
  - 方案 A：沿用 macOS 旧版多套霓虹深色主题（电青/紫金/炽橙四套皮肤切换 + 首页动态字符矩阵）。
  - 方案 B：纯黑白极简风（完全去掉橙色，只保留黑白灰）。
- **③ 选择理由与权衡**：多套霓虹皮肤会稀释 ClipHoop 跨端新品牌的辨识度且增加双端维护成本；纯黑白则会导致篮筐标注框、进球数与普通按钮缺乏视觉焦点。当前方案在“专业视频工作台高级感”和“篮球运动识别度”之间平衡最好。**待老板确认**：是否需要在 V1 阶段提供多套主题切换，还是坚持单一曜石黑品牌色？

### 1.2 轻克制动效节奏（140–220ms）
- **① 当前决策**：按钮与卡片交互采用 `140ms ease` 的微位移（`-1px`）与按压缩放（`scale(0.98)`），180° 翻转与触控缩放采用 `160–220ms ease`，不做大幅弹簧过冲或长时转场。
- **② 备选方案**：引入 Framer Motion 做物理弹簧动画与页面路由共享元素转场。
- **③ 选择理由与权衡**：高频审片与快捷切球场景中，过重动效会造成操作粘滞并增大 WebView 包体与低端安卓机掉帧风险；纯 CSS 轻量过渡零依赖、低功耗。权衡是移动端页面切换没有原生 iOS 侧滑跟手转场，若后续需要更接近原生手感可在 WebView 路由层按需补轻动画。

---

## 二、响应式断点与双端布局取舍

### 2.1 `900px` 响应式断点 + 浏览器内预览视图切换器
- **① 当前决策**：以 `DESKTOP_BREAKPOINT_PX = 900` 作为桌面端（`>= 900px`）与移动端（`< 900px`）唯一结构切换线；同时在桌面顶栏保留了一个极小图标切换器（桌面/移动图标），允许在浏览器预览或桌面宽屏下手动强制预览移动端界面。
- **② 备选方案**：
  - 方案 A：完全按运行平台（Windows vs Android）硬切布局，不随窗口宽度切换。
  - 方案 B：按标准平板断点 `768px` 切换。
- **③ 选择理由与权衡**：Windows 用户缩窄窗口时自动降级到单栏移动态不会挤爆三栏审核台，且浏览器开发/评审无需频繁开 DevTools 即可一键验证移动端交互。权衡是桌面正式版若不希望终端用户误点切换到手机界面，可在合入发布前把顶栏的 `viewportOverride` 切换按钮限定为 `import.meta.env.DEV` 仅开发态显示。

### 2.2 桌面审核台“最新 5 卡片 + 展开全量”排序方向
- **① 当前决策**：桌面审核台“最新片段”卡片流按 `clip.index` 降序排列（最新进球排在最前），默认严格截断显示最多 5 张卡片（`MAX_DEFAULT_LATEST_CLIPS = 5`），超过 5 条时显示一键展开全量 / 收起切换按钮。
- **② 备选方案**：按时间正序显示前 5 张卡片；或固定 5 张卡片分页翻页。
- **③ 选择理由与权衡**：倒序能保证刚检出的最新高光第一时间落入视线，展开/收起比分页更利于配合方向键连续审片。**待老板确认**：审完整场球时，老板更习惯卡片流从“第 1 球正序”还是“最新球倒序”展示？

### 2.3 移动端启动页（Splash）交互方式
- **① 当前决策**：移动端首次进入展示居中 ClipHoop 品牌标 + V1 免费公测徽章 + 纯白胶囊按钮“进入 ClipHoop”，由用户点击进入（单测中通过 `skipMobileSplash` 跳过）。
- **② 备选方案**：纯 800ms 自动淡出启动页，无需点击按钮。
- **③ 选择理由与权衡**：在当前 Mock 预览阶段，保留按钮方便评审查看启动页视觉；**正式发版建议**改为跟真实冷启动初始化（加载本地 JSON 存储 + 探测插件）绑定，初始化完即自动淡出进入首页，减少用户每次打开多点一次的摩擦。

### 2.4 移动端抖音式竖屏审片兜底操控
- **① 当前决策**：支持手指上下滑动切球 + 鼠标滚轮切球 + 右上角半透明 `↑/↓` 辅助按钮；右侧竖排三个半透明两字按钮（`剔除`/`转发`/`保存`），点击`剔除`立即将片段置为 `excluded`、自动跳至下一条未剔除片段，并在底部弹出带“撤销”按钮的 3.4s Toast；底部边缘为 `2px` 极细纯白进度条。
- **② 备选方案**：仅保留纯手势上下滑，隐藏 `↑/↓` 按钮；或剔除后弹出二次确认框。
- **③ 选择理由与权衡**：单手高频刷片最忌讳弹窗打断，“即点即剔除 + 自动下一条 + 瞬时撤销 Toast”效率最高；右上角轻量 `↑/↓` 按钮可照顾桌面浏览器预览与单手大屏难以大跨度滑动的用户，若嫌顶部视觉略满可在 Android 真机隐藏。

---

## 三、4 步导入向导与手动标筐（3/8/12）

### 3.1 步骤推进护栏规则
- **① 当前决策**：
  - Step 1（选片）：至少选择 1 个视频才可进入下一步；支持 HTML5 拖拽排序与无障碍 `↑/↓` 排序按钮，以及每段独立起止时间裁剪滑块；
  - Step 3（篮筐）：动态机位自动禁用手动标筐；固定机位开启手动标筐后，允许 **0 张**（回退自动识别）或 **>= 3 张**（达到可用档）进入分析，若处于 **1–2 张**半成品状态则拦截并提示还差几张，同时进度条显式标出 **3（可用）/ 8（优秀）/ 12（完美）** 三档刻度。
- **② 备选方案**：只要打开手动标筐就强制标满 3 张（0 张也拦截）；或允许标 1 张就直接开跑。
- **③ 选择理由与权衡**：1–2 张极易因单帧误差导致框偏移，因此设 3 张下限保护识别准确率；而 0 张允许回退自动锁筐避免误点开关卡死流程。

### 3.2 移动端手动标筐缩放交互
- **① 当前决策**：在 `ImportWizard` 第 3 步为手动标筐提供 `1× / 2× / 3×` 显式缩放按钮，以球场篮筐区域（`50% 30%`）为中心 CSS 放大画布配合触控拖拽画框。
- **② 备选方案**：在 Canvas 内手写双指 Pinch-to-Zoom + 惯性平移矩阵。
- **③ 选择理由与权衡**：按钮三档缩放与拖拽画框零手势冲突（避免双指误触画出幽灵框），实现简洁可靠；后续若需更精细的侧角远景标筐，可在 `VideoCanvasPlayer` 内叠加原生双指捏合手势。

---

## 四、桌面 FFmpeg 媒体管线与 Canvas 播放器

### 4.1 连续推帧格式选择（默认 MJPEG `image2pipe`，保留 RGBA 选项）
- **① 当前决策**：`FrameStreamManager` 默认采用 `ffmpeg -f image2pipe -vcodec mjpeg -q:v 5 pipe:1`，通过扫描 JPEG SOI（`0xFFD8`）与 EOI（`0xFFD9`）边界切帧，Base64 经 Tauri `Channel<StreamFramePayload>` 推给前端 `<canvas>` 绘制；同时在协议中完整保留 `Rgba` 原始帧通道。
- **② 备选方案**：
  - 方案 A：全量推未压缩 RGBA 原始帧（640×360×4 ≈ 920KB/帧，24fps ≈ 22MB/s）。
  - 方案 B：起本地 HTTP/Range 文件服务器直接用 `<video>` 标签播放。
- **③ 选择理由与权衡**：MJPEG 单帧仅 ~18–35KB，IPC 吞吐比 RGBA 小 30 倍，且比 `<video>` 原生标签更容易绕开 Windows WebView2 对 HEVC / 10bit / DJI 特殊封装的解码兼容性坑，还能统一控制 180° 翻转、精准 seek 与帧级叠加框。权衡是 Base64 + `Image.onload` 有轻微主线程解码开销；若未来在 4K 60fps 审片发现卡顿，可将 Tauri `Channel` 切换为二进制 `ipc::Response` + `createImageBitmap(Blob)` 进一步提速。

### 4.2 音频同步方案（独立 WAV 抽取 + WebAudio `AudioSyncClock`）
- **① 当前决策**：切换片段时由 FFmpeg 抽取最长 30s 的立体声 44.1kHz WAV 音频段，前端 `AudioSyncClock` 用 `AudioContext.decodeAudioData` 缓存后，与播放/暂停/seek/倍速（`0.5×–2×`）联动控制；浏览器 Mock 或无音频源时静默降级不报错。
- **② 备选方案**：在 Rust 侧直接用 `rodio`/`cpal` 走系统音频输出，避免音频走 IPC。
- **③ 选择理由与权衡**：ClipHoop 审核的都是 5–8 秒高光短片，WAV 体积小、WebAudio 原生支持变速与静音且无需引入跨平台原生音频驱动依赖（减少 Windows/macOS 编译与打包风险）。权衡是对于长原片预览（>30s），后续如需全程带声播放，应改为按窗口分段预加载或走 Rust 原生音频时钟。

### 4.3 默认 `-threads 4` 与硬件解码静默回退
- **① 当前决策**：所有 FFmpeg 子进程强制传入 `-threads 4` 防止打满用户 CPU；单帧 seek 与推帧流优先尝试 `-hwaccel d3d11va`（Windows）/ `-hwaccel videotoolbox`（macOS），一旦进程退出码非 0 或无输出帧即自动降级纯 CPU 重试。
- **② 备选方案**：不限线程（`-threads 0`）追求极限速度；或硬件解码失败时直接弹窗报错让用户手动关硬解。
- **③ 选择理由与权衡**：篮球视频用户经常边导片边聊天/开播，限制 4 线程能保证整机流畅度与发热可控；静默回退让旧显卡/缺驱动的 Windows 机器零配置可用。

### 4.4 桌面导出器回退链与 180° 零重编码策略
- **① 当前决策**：
  - 单段原比例导出：优先 `-c copy` 无损直切，遇到 180° 倒置使用 `-display_rotation:v:0 180` 写入 MP4 Display Matrix 旋转元数据（零重编码，实测 **45 ms**）；
  - 多段合并或 9:16 裁切导出：先对平台候选硬件编码器（Windows：`h264_nvenc → h264_qsv → h264_amf → libx264`；macOS：`h264_videotoolbox → libx264`）执行 1 帧 128×128 空编码冒烟测试，选出首个真实可用编码器；即便正式导出中途硬编失败，也会自动二次回退 `libx264`；
  - 9:16 裁切以归一化 `rimAnchorX` 为水平中心计算裁切窗口并钳制在画面内，最终统一 `scale=1080:1920:flags=lanczos,setsar=1`。
- **② 备选方案**：180° 倒置统一走 `hflip,vflip` 重编码（兼容性 100%，但慢 15 倍）；或仅用 `-encoders` 文本匹配不跑冒烟测试。
- **③ 选择理由与权衡**：Windows 上许多 FFmpeg 发行版内置了 `h264_nvenc` 编译选项，但无 N 卡或旧驱动机器运行必崩，1 帧冒烟测试（<80ms）能彻底杜绝“检测有编码器但实际导出失败”；`-display_rotation` 零重编码极快，唯一权衡是极少数老旧第三方播放器不认 MP4 Display Matrix（如遇到可后续加一个“兼容模式重编码旋转”开关）。

---

## 五、Android Media3 插件边界与系统护栏

### 5.1 Kotlin 插件落位 `src-tauri/gen/android/.../media/` 而非独立外置 Crate
- **① 当前决策**：将 5 个 Kotlin 原生模块放在 `src-tauri/gen/android/app/src/main/java/com/cliphoop/app/media/`，由 `src-tauri/src/android/mod.rs` 以标准 Tauri v2 `register_android_plugin("com.cliphoop.app.media", "ClipHoopMediaPlugin")` 注册，依赖在 `app/build.gradle.kts` 直接声明 `media3 1.5.1`。
- **② 备选方案**：单独拆成一个独立的 `tauri-plugin-cliphoop-android` 本地 Crate（含独立 `android/build.gradle.kts` 与 `Cargo.toml`）。
- **③ 选择理由与权衡**：当前任务边界要求严格收敛在 `cross/apps/cliphoop-app/` 内且不修改 `cross/Cargo.toml`；直接放在应用内标准 Android 源码包结构简单、Gradle 零子项目耦合、每次 `tauri android build` 稳定保留并参与 R8 裁剪（已配好 `proguard-rules.pro`）。若未来拆多 App 复用该插件，只需 10 分钟即可整体迁出为独立 Crate。

### 5.2 SAF 零拷贝读取与 Media3 9:16 裁切坐标系
- **① 当前决策**：所有相册/文件导入通过 SAF `OpenDocument` / `PickVisualMedia` 返回 `content://` URI，探测与 MediaCodec 抽帧均通过 `contentResolver.openFileDescriptor(uri, "r")` 直接传入 `FileDescriptor`，绝不拷贝 GB 级原片；Media3 9:16 裁切将 `rimAnchorX`（`0..1`）换算为 Media3 `Crop` 的 NDC 坐标 `[-1, 1]` 并做边界钳制，再叠加 `Presentation.createForWidthAndHeight(1080, 1920, LAYOUT_SCALE_TO_FIT_WITH_CROP)`。
- **② 备选方案**：把选中的视频先拷贝到 `context.cacheDir` 再用路径传给 Rust/Media3。
- **③ 选择理由与权衡**：球场单场 4K 60fps 录像常达 4–12GB，拷贝进 cache 会瞬间爆手机存储并卡死导入页；直接消费 `content://` URI 和 `ParcelFileDescriptor` 零额外磁盘占用。

### 5.3 前台服务类型分级与热/内存护栏
- **① 当前决策**：`AndroidManifest.xml` 同时声明 `FOREGROUND_SERVICE_DATA_SYNC` 与 `FOREGROUND_SERVICE_MEDIA_PROCESSING`（覆盖 Android 13–15 / API 33–36+）；运行时在 API 35+ 启用 `MEDIA_PROCESSING | DATA_SYNC`，API 29–34 启用 `DATA_SYNC`；通过 `PowerManager.OnThermalStatusChangedListener` 将系统热状态映射为 4 级（`normal` / `throttle_light` / `throttle_heavy` / `pause_recommended`）推送前端，并在 `ComponentCallbacks2.onTrimMemory` 达到低内存/后台阈值时触发缓存清理事件。
- **② 备选方案**：只声明 `dataSync` 单类型；不做热监控。
- **③ 选择理由与权衡**：Android 15 对长时间本地视频处理严格要求 `mediaProcessing` 前台服务类型（含 6 小时配额合规），同时保留 `dataSync` 兼容 Android 14 及以下；热降速信号可为合入 `cliphoop-core` 后的 NNAPI/XNNPACK 推理提供动态降帧依据。

### 5.4 MediaCodec 720p RGB 抽帧器回退策略
- **① 当前决策**：`AndroidFrameExtractor` 优先走 `MediaExtractor` + `MediaCodec`（`COLOR_FormatYUV420Flexible` 直接输出 YUV `Image` 采样缩放并可选 180° 翻转成 packed `RGB_888`），通过 `FrameInferenceSink` 回调喂给推理层；若遇到个别厂商机型不支持 `getOutputImage` 灵活格式，自动回退 `MediaMetadataRetriever.getScaledFrameAtTime`。
- **② 备选方案**：走 OpenGL ES SurfaceTexture + EGL FBO 离屏渲染读像素。
- **③ 选择理由与权衡**：当前 YUV `Image` 路径纯 Kotlin/Android SDK 实现、无 EGL 上下文线程陷阱，且已为 `cliphoop-core` 预留了精确的 `ExtractedRgbFrame(width, height, rgbBytes)` 回调契约。权衡是 CPU 侧 YUV→RGB 缩放比 GLES Shader 略慢，待真机压测若单帧 YUV→RGB 超过 8ms，可将内部转换替换为 OpenGL ES FBO 或 Rust NEON 转换而不改动对外接口。

---

## 六、本地持久化、Mock 降级与国际化决策

### 6.1 跨平台原子 JSON 持久化 vs SQLite
- **① 当前决策**：在 `src-tauri/src/storage/mod.rs` 使用单文件 `app_data_dir()/cliphoop_store.json`，写盘走 `cliphoop_store.json.tmp` + `fs::rename` 原子提交，内存由 `Mutex` 保护，覆盖 `Sessions` / `Clips` / `RimMarkSet` / `ShooterGroups` / `ReviewState` / `PersistedSettings`（含 `schema_version = 1`）。
- **② 备选方案**：引入 `rusqlite`（bundled SQLite C 源码交叉编译 Windows + Android NDK）。
- **③ 选择理由与权衡**：单用户球局数据通常在几十场、几千个切片以内（JSON 体积 < 1MB），原子 JSON 零 C 交叉编译坑、Android/Windows 百分百一致、排查问题肉眼可读。权衡是高频并发写入时是全量序列化写盘；若未来单机超过 500 场球局或上万切片，可按 `schema_version` 平滑迁移到按场次分文件 JSON 或 SQLite。

### 6.2 `manualOverride` 防重跑覆盖语义
- **① 当前决策**：用户手动改球员归属、新建球员并分配、重命名或合并球员时，自动在对应片段与球员上标记 `manualOverride = true`；重跑 AI 球员分组（`run_shooter_grouping_preserving_overrides`）与重新识别时，跳过所有 `manualOverride = true` 的手动纠错结果。
- **② 备选方案**：重跑分组前弹窗警告并清空所有手动编辑（macOS 旧逻辑）。
- **③ 选择理由与权衡**：用户手工调好几条难分片段后最怕重跑一次全白干，保留 `manualOverride` 更符合直觉；若用户确实想彻底重置，只需后续加一个“清除手动锁定并全量重分”二级选项即可。

### 6.3 三路 IPC 自动路由与 Mock 降级
- **① 当前决策**：`src/bridge/ipc.ts` 通过 `isTauriRuntime()` 与 `isAndroidRuntime()` 自动分流为 `desktop`（PR-2.2 FFmpeg）/ `android`（PR-2.3 Media3 插件）/ `web-mock`（内存状态机 + 程序化 Canvas 球场动画）；单测通过 `createMockIpcAdapter()` 工厂每次创建隔离实例。
- **② 备选方案**：用 Vite 环境变量手工切换 Mock 与真实后端。
- **③ 选择理由与权衡**：运行时自动检测让 `pnpm dev` 在普通 Chrome 里即可全流程交互验收，打包进 Tauri Desktop/Android 后零配置自动切换原生实现。

### 6.4 国际化迁移与遗留事项标注
- **① 当前决策**：编写可复现脚本 `scripts/migrate-i18n.mjs`，从 `HighlightMoment/*.lproj/Localizable.strings` 迁移 550 条原文，精准剔除 47 条 BYOK / API Key / 外部大模型词条，替换品牌为 `ClipHoop`、移除 `Apple Silicon`/`Finder` 等 macOS 专有措辞，并补齐 55 条 V1 免费公测与双端新词条，最终产出 20 个命名空间共 **558 条**对齐键值；非中文系统语言一律回退 `en`。
- **② 备选方案**：平铺 558 条扁平 Key（不拆命名空间）；或改用 `i18next` 框架。
- **③ 选择理由与权衡**：轻量自研 `formatMessage` 同时兼容 Apple `%@/%d/%.1f` 与 `{0}` 占位符，包体几乎为 0（比引入 `i18next` 省 ~45KB），且结构化命名空间更清晰。
- **待正式发版前确认的两项配置**：
  1. `tauri.conf.json` 的 `plugins.updater.pubkey` 当前为合法格式占位公钥，正式上线 Windows NSIS 自动更新前需替换为官方签名私钥对应的 minisign 公钥；
  2. `identifier` 按要求设为 `com.cliphoop.app`，Tauri CLI 在 macOS 宿主构建时会给出 `.app` 后缀提示（对 Windows 和 Android 无任何影响，保持即可）。

---

## 七、Release 体积瘦身策略与权衡

- **① 当前决策**：
  - Rust `src-tauri/Cargo.toml`：`[profile.release]` 启用 `opt-level = "s"`、`lto = true`、`codegen-units = 1`、`panic = "abort"`、`strip = true`；
  - Android Gradle `release` 构建类型：仅打 `arm64-v8a`（`abiFilters.add("arm64-v8a")`），开启 R8 代码混淆/裁剪（`isMinifyEnabled = true`）与资源压缩（`isShrinkResources = true`），排除冗余 `META-INF/*` 与 `DebugProbesKt.bin`，并在 `proguard-rules.pro` 显式保护 `@TauriPlugin` / `@InvokeArg` / `ClipHoopMediaPlugin` / `ClipHoopAnalysisService`；
  - `debug` 构建保持全量调试符号与默认配置完全不受影响。
- **② 备选方案**：同时打包 `arm64-v8a + armeabi-v7a` 双架构；或关闭 R8 避免反射裁剪风险。
- **③ 选择理由与权衡**：2025+ 主流安卓手机（API 26+ 且跑端侧 YOLO/OSNet 推理）几乎 100% 为 64 位 `arm64-v8a`，单架构 + LTO + strip + R8 实测将 APK 体积从 **Debug 278 MB** 压缩至 **Release 7.3 MB**（降幅 **97.4%**，其中剥离后的 `libcliphoop_app_lib.so` 为 **5.1 MB**），同时 `proguard-rules.pro` 显式保留了 Tauri JNI 与 Jackson `@InvokeArg` 反射类，避免 R8 误裁剪。
