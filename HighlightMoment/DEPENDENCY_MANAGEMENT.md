# 依赖管理指南

## 📦 项目类型

这是一个 **Xcode 项目**（`.xcodeproj`），不是 Swift Package。

## 🔧 添加依赖的方法

### 方法 1: Swift Package Manager (SPM) - 推荐

这是最现代和推荐的方式。

#### 1.1 在 Xcode 中添加远程包

1. 打开项目：
   ```bash
   open ../HighlightMoment.xcodeproj
   ```

2. 在 Xcode 中：
   - 选择项目文件（左侧导航栏顶部）
   - 选择 "HighlightMoment" target
   - 点击 "Package Dependencies" 标签
   - 点击 "+" 按钮
   - 输入包的 Git URL
   - 选择版本规则
   - 点击 "Add Package"

#### 1.2 常用的 Swift Package 示例

```swift
// Alamofire (网络请求)
https://github.com/Alamofire/Alamofire.git

// SwiftyJSON (JSON 解析)
https://github.com/SwiftyJSON/SwiftyJSON.git

// Kingfisher (图片加载)
https://github.com/onevcat/Kingfisher.git

// Charts (图表)
https://github.com/danielgindi/Charts.git
```

#### 1.3 使用命令行添加包

```bash
# 在项目根目录
xcodebuild -resolvePackageDependencies -project ../HighlightMoment.xcodeproj
```

### 方法 2: CocoaPods

如果需要使用 CocoaPods：

#### 2.1 安装 CocoaPods

```bash
sudo gem install cocoapods
```

#### 2.2 创建 Podfile

在项目根目录创建 `Podfile`：

```ruby
platform :macos, '12.0'

target 'HighlightMoment' do
  use_frameworks!
  
  # 添加你需要的依赖
  # pod 'Alamofire', '~> 5.8'
  # pod 'SwiftyJSON', '~> 5.0'
end
```

#### 2.3 安装依赖

```bash
cd ..
pod install
```

#### 2.4 使用 Workspace

安装后会生成 `.xcworkspace` 文件，以后使用：

```bash
open ../HighlightMoment.xcworkspace
```

### 方法 3: 手动添加框架

#### 3.1 添加本地框架

1. 将 `.framework` 或 `.xcframework` 文件拖到项目中
2. 在 Target Settings → General → Frameworks, Libraries, and Embedded Content
3. 点击 "+" 添加框架

#### 3.2 添加源代码

直接将第三方库的源代码文件添加到项目中。

## 🔍 当前项目的依赖问题

### 问题：缺失的本地包

项目引用了一个不存在的本地 Swift Package：

```
VideoAnalysisSDK/build/VideoAnalysisSDK
```

### 解决方案

#### 选项 1: 移除缺失的依赖

1. 打开 Xcode：
   ```bash
   open ../HighlightMoment.xcodeproj
   ```

2. 在 Xcode 中：
   - 选择项目文件
   - 选择 "HighlightMoment" target
   - 点击 "Package Dependencies" 标签
   - 找到 "VideoAnalysisSDK" 并删除

3. 或者使用命令行编辑：
   ```bash
   # 备份项目文件
   cp ../HighlightMoment.xcodeproj/project.pbxproj ../HighlightMoment.xcodeproj/project.pbxproj.backup
   ```

#### 选项 2: 创建本地包（如果需要）

如果你确实需要这个包，可以创建它：

```bash
# 在项目根目录
mkdir -p VideoAnalysisSDK/build/VideoAnalysisSDK
cd VideoAnalysisSDK/build/VideoAnalysisSDK

# 创建 Package.swift
cat > Package.swift << 'EOF'
// swift-tools-version: 5.7
import PackageDescription

let package = Package(
    name: "VideoAnalysisSDK",
    platforms: [
        .macOS(.v12)
    ],
    products: [
        .library(
            name: "VideoAnalysisSDK",
            targets: ["VideoAnalysisSDK"]),
    ],
    targets: [
        .target(
            name: "VideoAnalysisSDK",
            dependencies: []),
    ]
)
EOF

# 创建源代码目录
mkdir -p Sources/VideoAnalysisSDK
touch Sources/VideoAnalysisSDK/VideoAnalysisSDK.swift
```

## 📚 推荐的依赖（针对视频分析项目）

### 视频处理

```swift
// 无需额外依赖，使用系统框架：
import AVFoundation
import CoreML
import Vision
```

### UI 增强

```swift
// Charts - 数据可视化
https://github.com/danielgindi/Charts.git

// SwiftUIX - SwiftUI 扩展
https://github.com/SwiftUIX/SwiftUIX.git
```

### 工具库

```swift
// SwiftyJSON - JSON 处理
https://github.com/SwiftyJSON/SwiftyJSON.git

// Alamofire - 网络请求（如果需要）
https://github.com/Alamofire/Alamofire.git
```

## 🛠️ 实用命令

### 查看当前依赖

```bash
# 查看 Swift Package 依赖
xcodebuild -project ../HighlightMoment.xcodeproj -list

# 解析包依赖
xcodebuild -resolvePackageDependencies -project ../HighlightMoment.xcodeproj
```

### 清理依赖缓存

```bash
# 清理 Swift Package 缓存
rm -rf ~/Library/Caches/org.swift.swiftpm
rm -rf ~/Library/Developer/Xcode/DerivedData

# 重新解析依赖
xcodebuild -resolvePackageDependencies -project ../HighlightMoment.xcodeproj
```

### 更新依赖

在 Xcode 中：
- File → Packages → Update to Latest Package Versions

或命令行：
```bash
xcodebuild -resolvePackageDependencies -project ../HighlightMoment.xcodeproj -disableAutomaticPackageResolution
```

## 📝 最佳实践

### 1. 优先使用 SPM

Swift Package Manager 是 Apple 官方推荐的方式，集成简单，无需额外工具。

### 2. 版本管理

使用语义化版本：
- `1.0.0 ..< 2.0.0` - 主版本锁定
- `1.0.0 ..< 1.1.0` - 次版本锁定
- `.exact("1.0.0")` - 精确版本

### 3. 最小化依赖

只添加真正需要的依赖，避免：
- 功能重复的库
- 过大的库（如果只需要小功能）
- 不活跃维护的库

### 4. 定期更新

定期检查和更新依赖，修复安全漏洞。

## 🔧 修复当前项目

### 快速修复脚本

创建一个脚本来移除缺失的依赖：

```bash
#!/bin/bash
# fix-dependencies.sh

echo "🔧 修复项目依赖..."

# 备份项目文件
cp ../HighlightMoment.xcodeproj/project.pbxproj ../HighlightMoment.xcodeproj/project.pbxproj.backup

echo "✅ 已备份项目文件"
echo "💡 请在 Xcode 中手动移除 VideoAnalysisSDK 依赖"
echo ""
echo "步骤："
echo "1. open ../HighlightMoment.xcodeproj"
echo "2. 选择项目 → Package Dependencies"
echo "3. 删除 VideoAnalysisSDK"
echo "4. 保存并重新构建"
```

## 📖 相关资源

- [Swift Package Manager 官方文档](https://swift.org/package-manager/)
- [CocoaPods 官方网站](https://cocoapods.org/)
- [Xcode 依赖管理指南](https://developer.apple.com/documentation/xcode/adding-package-dependencies-to-your-app)

## 💡 常见问题

### Q: 为什么没有 Package.swift？

A: 因为这是一个 Xcode 项目，不是 Swift Package。Xcode 项目使用 `.xcodeproj` 文件管理配置。

### Q: 如何查看已添加的依赖？

A: 在 Xcode 中查看 Project → Package Dependencies 标签。

### Q: 依赖冲突怎么办？

A: 
1. 检查版本兼容性
2. 更新到最新版本
3. 使用 `xcodebuild -resolvePackageDependencies` 重新解析

### Q: 可以混用 SPM 和 CocoaPods 吗？

A: 可以，但不推荐。尽量统一使用一种方式。

## 🎯 下一步

1. 在 Xcode 中移除缺失的 VideoAnalysisSDK 依赖
2. 根据需要添加新的依赖
3. 重新构建项目：`./run.sh build`
