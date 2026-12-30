# ClipHoop 双端 UI 1:1 对齐报告（Windows ↔ macOS / Android ↔ iOS V3）

> 本文档对应本次双端 UI 深度对齐重构（仅修改 `cross/apps/cliphoop-app/`，零改动现有 Swift 源码、零改动 `cross/crates/` / `cross/scripts/` / `cross/models/`）。  
> 对照基准为仓库 `github/master` 上真实的原生 macOS SwiftUI 源码与 iOS V3 SwiftUI 源码。

---

## 一、逐页对照表

### 1. Windows 桌面端（`>= 900px`）←→ macOS 原生 SwiftUI

| macOS 原生 SwiftUI 视图 / 文件 | Windows 桌面端 React 实现文件与路由/组件 | 1:1 对齐要素与品牌/平台适配说明 |
| :--- | :--- | :--- |
| `ModernAutoEditorView.swift` + `ModernSidebar.swift` + `AppTheme` (`HighlightMoment/Shared/Theme`) | `src/components/desktop/DesktopApp.tsx` + `src/styles/theme.css` | 左侧 `240px` 侧栏严格收口为 3 个一级导航（**AI 工作室 / 精彩库 / 设置**）；顶栏显示 `🏀 ClipHoop` 品牌与底部版本卡 + 开发态「桌面/手机」预览切换；进入单场沉浸式审核台时自动折叠侧栏（`sidebarCollapsed`），返回库列表后恢复。完整复刻 macOS 4 套深色主题色板（默认 **球馆炽橙 `#0C0D10`/`#14161A`/`#FA8C17`**、夜场电青、紫金王朝、静谧黑棚）与 `8px` 圆角 `AppButtonStyle`。 |
| `DashboardContent`（空态拖拽区 + `CourtBlueprintWatermark`） | `DesktopApp.tsx` (`mac-idle-dashboard`) + `src/components/shared/HoopBrandMark.tsx` | 居中「准备好剪辑今天的比赛了吗？」标题 + 顶部「拍摄机位指南」浅色胶囊按钮 + `236px` 高虚线拖拽区（内嵌半场矢量水印 `CourtBlueprintWatermark`、`+` 圆形图标、`浏览视频 [Ctrl+O]` 主按钮）+ 底部极简参数摘要条（机位模式 / 检测档位 / 前后留白）。 |
| `CameraGuideSheet.swift`（macOS 750×625 三页签指南弹窗） | `src/components/shared/CameraGuideModal.tsx` (`variant="macos"`) | 3 段式顶部分段开关（**机位架设 / 自由视角 / 识别逻辑**）+ 矢量球场示意图 + 底部橙红渐变「知道了」按钮。 |
| `ImportWizardView.swift` + `RimCalibrationSheet` | `src/components/ImportWizard.tsx` + `src/components/VideoCanvasPlayer.tsx` | 保留完整 4 步导入向导：选单/多段视频（同场合并开关、拖拽排序、段内起止裁剪）→ 180° 倒置预览确认 → 固定/动态机位 + 16 张候选帧手动标筐（3/8/12 质量条）→ 启动分析。 |
| `LiveVisionMonitor.swift` + `LiveDetectionCanvas.swift` + `ReviewTrayRail.swift` | `src/components/shared/LiveDetectionStage.tsx` + `DesktopApp.tsx` 分析态 | 16:9 实时识别监视器（四角括号框 + 篮球轨迹弧线 + **严格遵守仅 `Rim + 置信度` 与 `Player + 置信度` 显示文字微标签，篮球与篮架只画纯几何框零文字**）+ 下方 `theaterControlStrip`（实时 FPS、进球计数、暂停/停止）+ 可折叠 `LIVE LOGS` 终端条 + 右侧 `220px` 最新检出预览轨（最多 5 张卡片）。 |
| `LibraryRootView.swift` + `SessionListView.swift` | `DesktopApp.tsx` (`mac-library-sessions`) | **精彩库 Level 1**：顶部 `320px` 高「最新一场」大海报 Hero 卡片（带「进入审核工作台」主按钮 + 保留/剔除/待审汇总计数 + 重新识别入口）+ 下方 4 列历史场次海报网格卡片。 |
| `ModernResultsView.swift` + `ReviewPlayerSidebar.swift` + `ClipFilmstripGrid` | `DesktopApp.tsx` (`mac-review-workbench`) + `src/components/VideoCanvasPlayer.tsx` + `BilliardBallBadge` | **精彩库 Level 2 沉浸式审核台**：顶部极窄工作栏（`返回精彩库 [Ctrl+[]`、撤销/重做、`剪辑快捷键 [0-9 ?]`、`导出整场` 弹窗入口）；上区影院播放器（`VideoCanvasPlayer` 同样执行「仅球员+分数与篮筐+分数显示标签」）+ 右侧可收起检查器（**球员分组**含 `0–15` 桌球花色徽章 `BilliardBallBadge`、`manualOverride` 锁图标、新建/重命名/合并/重跑分组；**微调**含前置/后置时间滑杆）；下区切片网格默认严格展示最新 5 张卡片 + 「展开全部」切换；完整保留快捷键（方向键 / 空格 / 保留 / 剔除 / 撤销）。 |
| `ExportSheet` / 多模式导出 | `src/components/ExportStudioPanel.tsx`（在审核台顶栏以弹窗呼出） | 支持 单条 / 整场合并 / 按球员 × 原比例（单段优先 `-c copy` 无损直切） / 9:16 篮筐锚点竖屏裁切，直连 PR-2.2 Rust FFmpeg 管道与实时进度条。 |
| `SettingsView.swift` | `DesktopApp.tsx` (`mac-settings-view`) | 中英文分段切换、4 套 macOS 深色主题色卡切换、首页点阵背景开关、检测模式与切片前后留白默认参数、V1 免费公测关于卡片；**已移除 BYOK API Key 配置与 macOS 专属系统权限/菜单栏项**，品牌统一为 `ClipHoop`。 |

---

### 2. Android 移动端（`< 900px`）←→ iOS V3 原生 SwiftUI

| iOS V3 原生 SwiftUI 视图 / 文件 | Android 移动端 React 实现文件与路由/组件 | 1:1 对齐要素与品牌/平台适配说明 |
| :--- | :--- | :--- |
| `IOSGlassTheme.swift` + `IOSComponents.swift` | `src/styles/theme.css` (`.ios-*`) + `src/components/shared/HoopBrandMark.tsx` | 1:1 复刻曜石黑底色 `#080707` + 右上暖橙径向环境光 `#FF6B1A` + 烟熏玻璃卡片（顶部高光内描边 `ios-glass-card`）+ `49px` 纯白主胶囊按钮（`ios-btn-primary`）+ `36px` 磨砂圆钮（`ios-circle-btn`）+ `7px` 橙色呼吸点字标 `IOSBrandWordmark`。 |
| `IOSLaunchSplashView.swift` | `src/components/mobile/MobileApp.tsx` (`mobile-splash`) | 居中 `64×64` `HoopBrandMark` + `CLIPHOOP` 宽字距字标 + 暖橙光晕，`850ms` 自动淡出或轻触立即进入首页。 |
| `IOSRootView.swift`（底部 3-Tab 悬浮药丸 Dock） | `MobileApp.tsx` (`ios-floating-tab-dock`) | `60px` 高度悬浮烟熏玻璃药丸底栏（**首页 / 精彩 / 我的** 3 个一级 Tab）；**所有非一级页面自动隐藏底栏并在左上角展示 `36px` 返回圆钮**。 |
| `HomeTabView.swift` | `MobileApp.tsx` (`activeTab === 'home'`) | 顶部 `CLIPHOOP` 字标 + 拍摄指南圆钮 + 开发态桌面端预览切回按钮；时段问候语；`16:10.2` 最近一场大卡片（轻触直达抖音式竖屏审片）；双快捷磁贴（`全部比赛` / `拍摄指南`）；底部**唯一纯白主胶囊 CTA「导入比赛」**。 |
| `HighlightsGamesTabView.swift` | `MobileApp.tsx` (`activeTab === 'games'`) | `HIGHLIGHTS` 字标 + 烟熏玻璃**场次名称实时搜索框** + `16:9` 电影感场次卡片流（轻触进入单场工作区），严格遵循 iOS V3 原则不重复放导入按钮。 |
| `MeTabView.swift` | `MobileApp.tsx` (`activeTab === 'me'`) | `MY COURT` 字标 + 右上设置齿轮；旗舰数据大卡（`50px` 粗体 `TOTAL MAKES` 总进球数 + 6 柱 `RECENT FORM` 近期状态柱状图 + `场次 / 场均 / 成片` 三列指标）；单行 `V1 创始公测 · 免费` 信息条；4 行分组菜单（识别参数 / 拍摄指南 / 语言切换 / 清理缓存）+ 版本页脚；**已移除付费订阅/BYOK 文案**。 |
| `IOSCameraGuideSheet.swift` | `src/components/shared/CameraGuideModal.tsx` (`variant="ios"`) | 固定机位（高亮锁筐示意图）vs 动态机位双卡片 + `4K / 1080p / <=720p` 三档画质建议卡 + 2 枚注意事项药丸（避免背光 / 固定稳定）+ 底部吸底纯白「知道了」主胶囊。 |
| `StudioImportSheetView.swift` | `MobileApp.tsx` (`mobile-import-page`) | 返回圆钮 + `240px` 视频头图与一键 `180°` 倒置翻转预览 + `01/02` 编号多段同场切片列表（含拖拽/调整顺序、段内裁剪、删除）+ 可展开机位/手动标筐与检测预设抽屉 + 底部纯白「开始识别进球」主胶囊。 |
| `StudioAnalysisProgressView.swift` | `MobileApp.tsx` (`mobile-analysis-page`) | 返回圆钮 + `92px` 发光进度圆环 + **实时 FPS 药丸** + 最新 3 条检出进球列表 + 底部暂停 / 停止（释放 Android 前台服务与抽帧资源）控制栏。 |
| `GameWorkspaceView.swift` | `MobileApp.tsx` (`ios-game-workspace`) | 返回圆钮 + `216px` 场次 Hero 图 + 列表/网格视图切换 + 页内球员分组筛选条与一键分组入口 + `01~NN` 进球清单（单条一键转发）+ 底部「导出整场」纯白主胶囊。 |
| `ClipReviewView.swift`（抖音式竖屏审片） | `MobileApp.tsx` (`mobile-swipe-review`) | 全屏竖向切球（支持触摸上下滑动 + 上下方向键 + 快捷切球按钮）；左上 `36px` 返回圆钮（`aria-label="返回"`）+ 顶部进球序号/球员 HUD；**右侧 `46px` 半透明磨砂两字按钮组（剔除 / 转发 / 保存）**；**底部 `3px` 极细橙色渐变可拖拽进度条（`swipe-hairline-progress`）**；**点「剔除」后自动平滑切到下一条**。 |
| `ShooterGroupingView.swift` | `MobileApp.tsx` 球员分组弹层 | 一键端侧球员分组、needsReview 待确认筛选、新建/重命名/合并球员、点选切片改归属并写入 `manualOverride` 保护。 |
| `ExportHighlightSheet.swift` | `MobileApp.tsx` (`ios-export-sheet`) | 返回圆钮 + 原画质高清 / 9:16 竖屏裁切双模式 + 单条/整场/按球员范围选择 + 「分享给球友」4 磁贴面板，直连 PR-2.3 Android Media3 Transformer 导出并写入系统相册。 |
| `IOSSettingsView.swift` | `MobileApp.tsx` 设置弹层 | 语言切换、默认检测档位、切片前后留白参数、离线全内置模型状态说明与清理缓存（无 BYOK / 无 iOS 专属系统项）。 |

---

## 二、本次 UI 对齐的隐含品味与设计决策清单

以下列出重构中在老板「Windows 对齐 macOS、Android 对齐 iOS V3」总体指令下，受 Web/Tauri 跨端特性与快捷键平台差异影响而做的 8 项具体工程与视觉取舍，方便逐条把关：

### 1. macOS 原生 `NSVisualEffectView` / iOS `.ultraThinMaterial` 在 WebView 中的材质还原
- **① 当前决策**：桌面端使用深邃实色层次（`#0C0D10` / `#14161A`）叠加微弱白线描边（`rgba(255,255,255,0.08)`），移动端使用 `backdrop-filter: blur(22px) saturate(135%)` + 顶部 `1px` 镜面高光渐变（`ios-glass-card`），并在 WebView 不支持滤镜时保留不透明度 `0.78–0.88` 的深色底色回退。
- **② 备选方案**：A. 依赖 Tauri 原生窗口 Acrylic/Mica 透明穿透；B. 完全去掉毛玻璃改纯色扁平卡片。
- **③ 取舍理由与权衡**：Windows 10/11 不同版本 WebView2 Acrylic 性能与边框表现不一致，且 Android WebView 无原生毛玻璃 API；CSS 烟熏玻璃 + 顶部高光在 Chromium WebView2 / Android System WebView 上帧率稳定、视觉最贴近 iOS V3，仅在低端安卓机上若出现掉帧可进一步降级 blur 半径。

### 2. Windows 快捷键符号映射（`⌘` → `Ctrl`）
- **① 当前决策**：macOS 原生键帽提示（如 `⌘O`、`⌘[`、`⌘Z`）在 Windows 桌面端统一渲染为 `Ctrl+O`、`Ctrl+[`、`Ctrl+Z`，同时键盘事件监听同时兼容 `ctrlKey || metaKey`（便于老板在 macOS 浏览器本地验货时用 `⌘` 也能直接触发）。
- **② 备选方案**：A. 原样保留 `⌘` 符号；B. 彻底移除所有键帽提示。
- **③ 取舍理由与权衡**：Windows 用户对 `⌘` 陌生，保留 `keycap` 徽章能延续 macOS 专业剪辑台效率感，双监听则保证在 macOS 宿主机浏览器预览时零割裂。

### 3. 桌面端审核台「导出整场」与「拍摄指南」采用模态 Sheet 覆盖而非新增一级侧栏 Tab
- **① 当前决策**：左侧边栏严格只保留 macOS 原生的 3 个一级 Tab（`AI Studio / Library / Settings`）；导出面板以审核台顶栏按钮呼出的 Modal Sheet 呈现，拍摄指南以空态工作区右上角胶囊按钮呼出。
- **② 备选方案**：保留 PR-2.1 早期在顶栏平铺的 5 个 Tab（含独立 `Import Wizard` 与 `Export Studio` Tab）。
- **③ 取舍理由与权衡**：平铺 Tab 是此前「不像 mac 端」的直接原因之一；按 macOS 原生信息架构收口为 3 侧栏 + 2 级库（场次列表 → 沉浸式审核台自动折叠侧栏）后，主画面占比与层级完全贴合 macOS。

### 4. 识别画面叠加层（`LiveDetectionStage` 与 `VideoCanvasPlayer`）的严格微标签约束
- **① 当前决策**：两处叠加层统一执行 macOS `LiveDetectionCanvas` 规则——仅 `rim`（绿 `#30D159`）与 `player`（蓝 `#389CFF`）绘制顶部文字微标签（`类别 + 置信度%`），`ball`（橙 `#FA8C17`）与篮架框仅画纯几何边框与轨迹弧线、**不渲染任何文字标签**，并纳入 Vitest 单测强制守护。
- **② 备选方案**：给所有检测框（含篮球与篮架）都挂文字标签，或全部隐藏标签。
- **③ 取舍理由与权衡**：篮球目标极小且高速运动，挂标签会严重遮挡球体与篮筐穿网瞬间；仅保留篮筐与球员微标签与 macOS 原生视觉完全一致，信息密度最克制。

### 5. 移动端审片页返回按钮形态（圆钮图标 + `aria-label` vs 文字按钮）
- **① 当前决策**：所有移动端非一级页左上角统一使用 `36×36px` 烟熏玻璃圆形返回按钮（`ChevronLeft` 图标 + 无障碍 `aria-label="返回"`/`"Back"`），隐藏底部 3-Tab 悬浮药丸 Dock。
- **② 备选方案**：使用带「← 返回」文字的宽胶囊按钮。
- **③ 取舍理由与权衡**：全屏竖屏审片页顶部需要同时展示进球标题与球员胶囊，iOS V3 采用 `36px` 圆形磨砂返回钮视觉最轻盈不遮挡画面，同时通过 `aria-label` 保障读屏与自动化测试可定位。

### 6. 桌面端 `BilliardBallBadge`（0–15 桌球花色球员编号）的纯 SVG 复刻
- **① 当前决策**：在 `HoopBrandMark.tsx` 中用纯 SVG 精确复刻 macOS `ReviewPlayerSidebar` 的 0–15 桌球花色徽章（1–8 纯色球、9–15 条纹球、高光点与白底编号圆），与快捷键 `0–9` 归属球员形成直接视觉映射。
- **② 备选方案**：用普通彩色圆点 + 首字母占位。
- **③ 取舍理由与权衡**：桌球编号是 macOS 审核台极有辨识度的视觉记忆点，纯 SVG 体积不足 2KB 且在任意 DPI 下锐利无锯齿。

### 7. 开发态「桌面 / 手机」预览切换按钮的放置位置
- **① 当前决策**：桌面端放在侧栏最底部状态区（紧邻版本信息），移动端放在首页顶栏右侧与拍摄指南并排的小圆钮，仅在非 Tauri 浏览器预览模式（或显式传入回调）时显示；真机 Tauri Windows/Android 打包态自动隐藏不污染正式 UI。
- **② 备选方案**：在页面顶部额外加一条全局固定横幅专门放切换按钮。
- **③ 取舍理由与权衡**：全局横幅会侵占竖屏安全区并破坏 iOS V3 顶部沉浸式暖橙光晕与 macOS 侧栏顶对齐；嵌入低干扰功能位既能让老板在 `http://127.0.0.1:5179/` 一键来回验货，又不破坏双端构图比例。

### 8. 双端默认入口页的差异化对齐
- **① 当前决策**：桌面端（`>= 900px`）默认落在 macOS 的 **AI 工作室（空态拖拽区）**，点击左侧「精彩库」进入 2 级库与沉浸式审核台；移动端（`< 900px`）闪屏后默认落在 iOS V3 的 **首页**（展示最近一场大卡 + 唯一「导入比赛」纯白主胶囊），点大卡直入抖音式竖屏审片。
- **② 备选方案**：双端统一默认直接打开第一场比赛的审核页。
- **③ 取舍理由与权衡**：桌面端偏「专业工作站（先导素材再入库审片）」，移动端偏「随手看球 + 立即导新场」，完全遵循两个原生端已验证的用户心智路径。

---

## 三、实测验收结果

以下所有命令均在当前 worktree 实际执行通过：

| 检查项 | 执行命令 | 实测结果 |
| :--- | :--- | :--- |
| 前端 TypeScript 类型检查 | `cd cross/apps/cliphoop-app && pnpm run typecheck` | **PASS**（0 errors） |
| 前端生产构建 | `cd cross/apps/cliphoop-app && pnpm run build` | **PASS**（Vite 产物正常生成） |
| 前端单元测试（含双端 1:1 交互与叠加层规则） | `cd cross/apps/cliphoop-app && pnpm test` | **PASS**（4 个测试文件 / **19 passed, 0 failed**） |
| Rust 后端单测（持久化 + FFmpeg 媒体管线） | `cd cross/apps/cliphoop-app/src-tauri && cargo test` | **PASS**（**8 passed, 0 failed**） |
| Rust Clippy 静态检查 | `cd cross/apps/cliphoop-app/src-tauri && cargo clippy --all-targets -- -D warnings` | **PASS**（**0 warnings**） |
| Android Rust 交叉编译检查 | `cargo check --target aarch64-linux-android`（指定本机 Android SDK/NDK 28/Corretto-17） | **PASS**（0 errors） |
| 改动边界校验 | `git status --short` + `ls cross/ cross/apps/` | **PASS**（仅 `cross/apps/cliphoop-app/`，零改动仓库内其他任何目录与 Swift 文件） |
| 本地预览服务 | `http://127.0.0.1:5179/` | 监听正常，刷新即可体验双端 UI |
