# VideoAnalysisSDK 更新指南

## 方法一：通过 Xcode 更新（推荐）

### 1. 打开项目
```bash
open HighlightMoment.xcodeproj
```

### 2. 在 Xcode 中更新 SDK

#### 如果 SDK 是通过 Swift Package Manager 添加的：

1. 在 Xcode 菜单栏选择：`File` → `Packages` → `Update to Latest Package Versions`
2. 或者右键点击项目导航器中的包依赖 → `Update Package`

#### 如果 SDK 是本地包引用：

1. 在 Finder 中找到 SDK 的本地路径
2. 使用 Git 更新 SDK：
   ```bash
   cd /path/to/VideoAnalysisSDK
   git pull origin main
   ```
3. 在 Xcode 中：`File` → `Packages` → `Reset Package Caches`

#### 如果 SDK 是通过 Git URL 添加的：

1. 在项目导航器中，选择项目文件（蓝色图标）
2. 选择 `Package Dependencies` 标签
3. 找到 `VideoAnalysisSDK`
4. 点击包名称，查看当前版本
5. 点击右侧的版本规则（Version Rules）
6. 选择更新策略：
   - `Up to Next Major Version`: 自动更新到下一个主版本之前
   - `Up to Next Minor Version`: 自动更新到下一个次版本之前
   - `Exact Version`: 固定版本
   - `Branch`: 跟踪特定分支
7. 点击 `Update to Latest Package Versions`

## 方法二：手动指定版本

### 1. 查看可用版本
如果 SDK 在 GitHub 上：
```bash
# 查看所有标签/版本
git ls-remote --tags https://github.com/username/VideoAnalysisSDK.git
```

### 2. 在 Xcode 中指定版本
1. 项目导航器 → 选择项目 → `Package Dependencies`
2. 双击 `VideoAnalysisSDK`
3. 在弹出窗口中选择：
   - `Exact Version`: 输入具体版本号（如 `1.2.3`）
   - `Up to Next Major`: 输入当前版本（如 `1.0.0`），会自动更新到 `2.0.0` 之前
   - `Branch`: 输入分支名（如 `main` 或 `develop`）

## 方法三：通过命令行更新（如果使用 SPM）

### 1. 清理构建缓存
```bash
cd /path/to/HighlightMoment
rm -rf .build
rm -rf ~/Library/Developer/Xcode/DerivedData/HighlightMoment-*
```

### 2. 更新包
```bash
swift package update
```

### 3. 重新生成 Xcode 项目（如果需要）
```bash
swift package generate-xcodeproj
```

## 方法四：移除并重新添加

如果更新遇到问题，可以尝试移除后重新添加：

### 1. 移除旧的 SDK
1. 在 Xcode 项目导航器中，选择项目文件
2. 选择 `Package Dependencies` 标签
3. 选中 `VideoAnalysisSDK`
4. 点击 `-` 按钮移除

### 2. 重新添加 SDK
1. `File` → `Add Package Dependencies...`
2. 输入 SDK 的 URL 或选择本地路径
3. 选择版本规则
4. 点击 `Add Package`

## 验证更新

### 1. 检查版本
在代码中添加：
```swift
import VideoAnalysisSDK

// 如果 SDK 提供了版本信息
print("SDK Version: \(VideoAnalysisSDK.version)")
```

### 2. 清理并重新构建
```bash
# 在 Xcode 中
# Product → Clean Build Folder (Shift + Cmd + K)
# Product → Build (Cmd + B)
```

或使用命令行：
```bash
xcodebuild clean -project HighlightMoment.xcodeproj -scheme HighlightMoment
xcodebuild build -project HighlightMoment.xcodeproj -scheme HighlightMoment
```

## 常见问题

### 问题 1: 更新后编译错误
**解决方案**：
1. 清理派生数据：
   ```bash
   rm -rf ~/Library/Developer/Xcode/DerivedData/HighlightMoment-*
   ```
2. 重置包缓存：`File` → `Packages` → `Reset Package Caches`
3. 重新构建项目

### 问题 2: 包依赖冲突
**解决方案**：
1. 检查 `Package.resolved` 文件
2. 删除 `Package.resolved` 并重新解析依赖
3. 确保所有依赖的版本兼容

### 问题 3: 无法找到包
**解决方案**：
1. 检查网络连接
2. 验证 SDK 的 URL 是否正确
3. 如果是私有仓库，检查访问权限

## 更新后的适配工作

### 1. 检查 API 变化
查看 SDK 的 CHANGELOG 或 Release Notes，了解：
- 新增的 API
- 废弃的 API
- 破坏性变更

### 2. 更新适配器代码
如果 SDK API 有变化，需要更新：
- `Models/SDKConfigAdapter.swift`
- `ViewModels/ProcessingViewModel.swift`

### 3. 运行测试
```bash
# 如果有测试
xcodebuild test -project HighlightMoment.xcodeproj -scheme HighlightMoment
```

## 推荐的更新流程

1. **备份当前代码**
   ```bash
   git add .
   git commit -m "Backup before SDK update"
   ```

2. **查看 SDK 更新日志**
   - 阅读 Release Notes
   - 了解破坏性变更

3. **更新 SDK**
   - 使用上述方法之一更新

4. **清理并重新构建**
   - 清理缓存
   - 重新构建项目

5. **测试功能**
   - 运行应用
   - 测试视频分析功能
   - 检查日志输出

6. **提交更改**
   ```bash
   git add .
   git commit -m "Update VideoAnalysisSDK to version X.X.X"
   ```

## 快速命令

```bash
# 一键更新流程（在项目根目录执行）
#!/bin/bash

echo "🔄 开始更新 VideoAnalysisSDK..."

# 1. 清理缓存
echo "🧹 清理缓存..."
rm -rf ~/Library/Developer/Xcode/DerivedData/HighlightMoment-*

# 2. 在 Xcode 中更新（需要手动操作）
echo "📦 请在 Xcode 中执行："
echo "   File → Packages → Update to Latest Package Versions"

# 3. 重新构建
echo "🔨 重新构建项目..."
xcodebuild clean -project HighlightMoment.xcodeproj -scheme HighlightMoment
xcodebuild build -project HighlightMoment.xcodeproj -scheme HighlightMoment

echo "✅ 更新完成！"
```

保存为 `update-sdk.sh` 并执行：
```bash
chmod +x update-sdk.sh
./update-sdk.sh
```
