# UI 自定义指南

## 📋 概述

现在你可以自定义日志显示的数量和样式了！

## 🎨 可配置项

### 1. 日志显示数量

**位置**: Settings → Log Display → Max Logs

**范围**: 20 - 500 条

**默认值**: 100 条

**说明**: 控制 Dashboard 中显示的最大日志数量。数量越大，可以看到更多历史日志，但可能影响性能。

### 2. 每条日志的行数

**位置**: Settings → Log Display → Lines per Log

**范围**: 1 - 5 行

**默认值**: 2 行

**说明**: 控制每条日志最多显示几行。行数越多，可以看到更完整的日志内容。

## 🔧 如何调整

### 方法 1: 通过设置界面（推荐）

1. 打开应用
2. 点击侧边栏的 "Settings" 或 "Preferences"
3. 滚动到 "Log Display" 部分
4. 调整滑块：
   - **Max Logs**: 拖动滑块选择 20-500
   - **Lines per Log**: 拖动滑块选择 1-5
5. 设置会自动保存

### 方法 2: 通过代码

编辑 `Models/UIConfig.swift`:

```swift
// 修改默认值
static var dashboardMaxLogs: Int = 200  // 改为 200
static var logLineLimit: Int = 3        // 改为 3 行
```

## 📊 推荐配置

### 紧凑模式（性能优先）

```
Max Logs: 50
Lines per Log: 1
```

**适用场景**:
- 低配置设备
- 长时间运行
- 只关注最新日志

### 默认模式（平衡）

```
Max Logs: 100
Lines per Log: 2
```

**适用场景**:
- 日常使用
- 大多数情况

### 详细模式（信息优先）

```
Max Logs: 200-500
Lines per Log: 3-5
```

**适用场景**:
- 调试问题
- 需要查看详细历史
- 高配置设备

## 🎯 使用技巧

### 1. 根据视频长度调整

- **短视频** (< 5分钟): 50-100 条日志
- **中等视频** (5-15分钟): 100-200 条日志
- **长视频** (> 15分钟): 200-500 条日志

### 2. 根据检测密度调整

- **进球少**: 较少日志即可
- **进球多**: 需要更多日志查看历史

### 3. 性能考虑

如果感觉界面卡顿：
1. 减少 Max Logs 到 50
2. 减少 Lines per Log 到 1
3. 关闭调试模式

## 🔍 日志类型

### 高亮日志（橙色）

包含以下关键词的日志会高亮显示：
- "GOAL" / "进球"
- "DETECTED" / "检测"
- "剪辑完成"
- 🏀 / 🎯 表情符号

### 普通日志（灰色）

其他所有日志信息

### 错误日志（红色）

包含 "错误" 或 "失败" 的日志

## 💾 配置持久化

所有设置会自动保存到 UserDefaults，下次启动应用时会自动加载。

**存储位置**:
- `ui.dashboardMaxLogs` - 最大日志数
- `ui.logLineLimit` - 每行日志行数

## 🔄 重置为默认值

如果想重置为默认配置：

### 方法 1: 通过设置界面

将滑块调整回：
- Max Logs: 100
- Lines per Log: 2

### 方法 2: 通过代码

```swift
// 在代码中调用
UIConfig.applyDefaultMode()
UIConfig.saveToUserDefaults()
```

### 方法 3: 删除配置

```bash
# 在终端运行
defaults delete com.ball.HighlightMoment ui.dashboardMaxLogs
defaults delete com.ball.HighlightMoment ui.logLineLimit
```

## 📱 界面预览

### 紧凑模式
```
[日志 1]
[日志 2]
...
[日志 50]
```

### 默认模式
```
[日志 1 - 第1行]
[日志 1 - 第2行]
[日志 2 - 第1行]
[日志 2 - 第2行]
...
[日志 100]
```

### 详细模式
```
[日志 1 - 第1行]
[日志 1 - 第2行]
[日志 1 - 第3行]
...
[日志 200]
```

## 🐛 故障排除

### 问题 1: 设置不生效

**解决**:
1. 重启应用
2. 检查设置是否保存
3. 查看控制台是否有错误

### 问题 2: 日志显示不完整

**解决**:
1. 增加 Lines per Log
2. 增加 Max Logs
3. 使用滚动查看更多

### 问题 3: 界面卡顿

**解决**:
1. 减少 Max Logs
2. 减少 Lines per Log
3. 关闭调试模式

## 🎨 自定义颜色

如果想自定义日志颜色，编辑 `Models/UIConfig.swift`:

```swift
/// 高亮日志颜色
static var highlightLogColor: Color = .brandOrange  // 改为你喜欢的颜色

/// 普通日志颜色
static var normalLogColor: Color = .gray

/// 错误日志颜色
static var errorLogColor: Color = .red
```

## 📚 相关文件

- `Models/UIConfig.swift` - UI 配置定义
- `Views/SettingsView.swift` - 设置界面
- `Views/DashboardContent.swift` - Dashboard 日志显示

## 💡 最佳实践

1. **开始时使用默认配置**
2. **根据实际使用调整**
3. **定期清理旧日志**（应用会自动限制）
4. **调试时使用详细模式**
5. **正常使用时使用默认或紧凑模式**

## 🎉 总结

现在你可以：
- ✅ 自定义显示的日志数量（20-500）
- ✅ 自定义每条日志的行数（1-5）
- ✅ 通过设置界面轻松调整
- ✅ 配置自动保存和加载
- ✅ 根据需求选择不同模式

享受更灵活的日志查看体验！
