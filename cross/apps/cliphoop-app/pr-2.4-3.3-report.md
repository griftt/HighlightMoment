# PR-2.4 / PR-3.1 / PR-3.2 / PR-3.3 业务闭环完成报告

## 1. 改动边界确认
- 严格限定在 `cross/apps/cliphoop-app/` 下（`git status --short` 仅显示 `?? cross/`），未修改 `cross/crates/`、`cross/scripts/`、`cross/models/` 或现有 macOS/iOS 文件；未执行 `git commit` / `git push`。

## 2. 新增与升级模块清单
1. **跨平台本地持久化存储（`src-tauri/src/storage/mod.rs` & `state.rs` & `ipc/commands.rs`）**：
   - `StorageEngine`：基于 `app_data_dir()/cliphoop_store.json` 原子写盘（`.tmp` + `rename`），持久化 `Sessions`、`Clips`、`RimMarkSet`、`ShooterGroups`、`ReviewState`、`PersistedSettings`。
   - 新增 8 个持久化与分组命令：`storage_load_settings`、`storage_save_settings`、`storage_delete_session`、`storage_save_rim_mark_set`、`storage_save_review_state`、`storage_rename_player_group`、`storage_run_shooter_grouping`（严格保留 `manual_override = true` 不被重跑覆盖）、`storage_reanalyze_session`。
2. **PR-2.4 双端 4 步导入向导（`src/state/importWizardMachine.ts` & `src/components/ImportWizard.tsx`）**：
   - Step 1（选片）：多段选片、同场合并开关、拖拽与上下键排序、每段起止时间裁剪；
   - Step 2（画面）：180° 倒置实时预览确认（接入 `VideoCanvasPlayer`）；
   - Step 3（篮筐）：固定/动态机位切换 + 16 张候选帧手动标筐（3/8/12 质量条、桌面拖拽画框 + 移动端 `1×/2×/3×` 触控缩放切筐）；
   - Step 4（分析）：实时进度条、实时 FPS、已检出进球数、暂停/继续与立即取消释放资源。
3. **PR-3.1 完整审核工作台（`src/state/reviewUndoStack.ts` & `DesktopApp.tsx` & `MobileApp.tsx`）**：
   - 场次卡片列表支持聚合计数、行内重命名、删除与重新识别入口；
   - 桌面端最新片段卡片流默认严格最多展示 5 张卡片（`MAX_DEFAULT_LATEST_CLIPS = 5`）并提供展开全量/收起切换；
   - 三态审核（保留 / 待审 / 剔除）、`ReviewUndoStack` 撤销/重做（覆盖 verdict / player / retrim）、片段头尾微调、桌面快捷键（`←/→` 切球、`Enter` 保留、`X` 剔除、`Ctrl/Cmd+Z` 撤销、`Ctrl/Cmd+Shift+Z` 重做、`1-9` 快捷分配球员）；
   - 移动端保持抖音式上下滑动切球审片（右侧半透明两字按钮 `剔除`/`转发`/`保存` + 底部 2px 极细进度条 + 剔除后自动播下一条）。
4. **PR-3.2 端侧球员分组 & PR-3.3 多模式导出面板（`src/state/exportPlanner.ts` & `src/components/ExportStudioPanel.tsx`）**：
   - 一键触发球员分组（带进度条）、球员头像筛选条与 `needsReview` 角标、新建/重命名/合并球员、点选改归属并标记 `manualOverride` 防止重跑覆盖；
   - `buildExportPlan` 编排单条 / 整场合并 / 按球员 × 原比例 / 9:16 篮筐锚点导出计划，直接调用 `client.exportDesktopVideo` / `cancelDesktopExport`（桌面自动走 PR-2.2 FFmpeg，Android 自动走 PR-2.3 Media3 Transformer，浏览器自动降级 Mock）。

## 3. 实测验证结果

| 验证项 | 命令 | 结果 |
| :--- | :--- | :--- |
| 前端类型检查与构建 | `pnpm run typecheck && pnpm run build` | **PASS**（Vite 产出 1,652 modules，0 TS 错误） |
| 前端单元测试（Vitest） | `pnpm test` | **PASS（4 个测试文件，19/19 通过）**：覆盖 i18n、VideoCanvasPlayer、ImportWizard 状态机、ReviewUndoStack、ExportPlanner、manualOverride 防覆盖、最新 5 卡片折叠展开、桌面/移动全流程 |
| Rust 后端单测（含持久化与 FFmpeg） | `cd src-tauri && cargo test` | **PASS（8/8 通过，5.34s）**：含重启持久化 JSON 回读验证、manual_override 防重跑覆盖、FFmpeg 探测/seek/直切/9:16 导出 |
| Rust Clippy 零警告 | `cargo clippy --all-targets -- -D warnings` | **PASS（0 warning / 0 error）** |
| Android Rust 交叉检查 | `cargo check --target aarch64-linux-android` | **PASS（2.11s）** |
| Android Debug APK 构建 | `pnpm tauri android build --debug --target aarch64 --apk` | **PASS（16s）**，产出 `app-universal-debug.apk`（**278 MB**） |
