# VideoAnalysisSDK 打包与分发指南

本指南详细说明如何将 VideoAnalysisSDK 打包并分发给其他开发者使用。

## 📦 分发方式概览

VideoAnalysisSDK 支持以下几种分发方式：

| 方式 | 适用场景 | 优点 | 缺点 |
|------|---------|------|------|
| **Swift Package Manager (SPM)** | 开源项目 | 最简单，自动依赖管理 | 需要 Git 仓库 |
| **XCFramework** | 商业项目 | 支持多平台，可闭源 | 打包稍复杂 |
| **CocoaPods** | 传统项目 | 生态成熟 | 需要维护 podspec |
| **手动集成** | 快速测试 | 无需配置 | 不便更新 |

---

## 方式 1: Swift Package Manager (推荐)

### 1.1 准备 Git 仓库

```bash
# 1. 初始化 Git 仓库（如果还没有）
cd VideoAnalysisSDK
git init

# 2. 添加所有文件
git add .
git commit -m "Initial commit: VideoAnalysisSDK v1.0.0"

# 3. 创建远程仓库（GitHub/GitLab/Gitee）
# 在 GitHub 上创建新仓库，然后：
git remote add origin https://github.com/yourusername/VideoAnalysisSDK.git
git branch -M main
git push -u origin main

# 4. 创建版本标签
git tag 1.0.0
git push origin 1.0.0
```

### 1.2 验证 Package.swift

确保 `Package.swift` 配置正确：

```swift
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VideoAnalysisSDK",
    platforms: [
        .iOS(.v14),
        .macOS(.v11),
        .tvOS(.v14)
    ],
    products: [
        .library(
            name: "VideoAnalysisSDK",
            targets: ["VideoAnalysisSDK"]),
    ],
    targets: [
        .target(
            name: "VideoAnalysisSDK",
            dependencies: [],
            resources: [
                // 如果需要包含 CoreML 模型
                .process("Resources")
            ]),
        .testTarget(
            name: "VideoAnalysisSDKTests",
            dependencies: ["VideoAnalysisSDK"]),
    ]
)
```

### 1.3 使用方式

其他开发者可以通过以下方式集成：

#### Xcode 项目集成

1. 打开 Xcode 项目
2. File → Add Package Dependencies...
3. 输入仓库 URL: `https://github.com/yourusername/VideoAnalysisSDK.git`
4. 选择版本规则（推荐 "Up to Next Major Version"）
5. 点击 "Add Package"

#### Package.swift 集成

```swift
dependencies: [
    .package(url: "https://github.com/yourusername/VideoAnalysisSDK.git", from: "1.0.0")
],
targets: [
    .target(
        name: "YourApp",
        dependencies: ["VideoAnalysisSDK"]),
]
```

---

## 方式 2: XCFramework（商业分发）

XCFramework 是 Apple 推荐的二进制框架格式，支持多平台和架构。

### 2.1 创建构建脚本

创建 `build_xcframework.sh`：

```bash
#!/bin/bash

# 配置
FRAMEWORK_NAME="VideoAnalysisSDK"
OUTPUT_DIR="./build"
XCFRAMEWORK_PATH="${OUTPUT_DIR}/${FRAMEWORK_NAME}.xcframework"

# 清理旧文件
rm -rf "${OUTPUT_DIR}"
mkdir -p "${OUTPUT_DIR}"

echo "🔨 开始构建 XCFramework..."

# 1. 构建 iOS 设备版本
echo "📱 构建 iOS (arm64)..."
xcodebuild archive \
    -scheme ${FRAMEWORK_NAME} \
    -destination "generic/platform=iOS" \
    -archivePath "${OUTPUT_DIR}/ios-arm64" \
    SKIP_INSTALL=NO \
    BUILD_LIBRARY_FOR_DISTRIBUTION=YES

# 2. 构建 iOS 模拟器版本
echo "📱 构建 iOS Simulator (arm64 + x86_64)..."
xcodebuild archive \
    -scheme ${FRAMEWORK_NAME} \
    -destination "generic/platform=iOS Simulator" \
    -archivePath "${OUTPUT_DIR}/ios-simulator" \
    SKIP_INSTALL=NO \
    BUILD_LIBRARY_FOR_DISTRIBUTION=YES

# 3. 构建 macOS 版本
echo "💻 构建 macOS (arm64 + x86_64)..."
xcodebuild archive \
    -scheme ${FRAMEWORK_NAME} \
    -destination "generic/platform=macOS" \
    -archivePath "${OUTPUT_DIR}/macos" \
    SKIP_INSTALL=NO \
    BUILD_LIBRARY_FOR_DISTRIBUTION=YES

# 4. 创建 XCFramework
echo "📦 创建 XCFramework..."
xcodebuild -create-xcframework \
    -framework "${OUTPUT_DIR}/ios-arm64.xcarchive/Products/Library/Frameworks/${FRAMEWORK_NAME}.framework" \
    -framework "${OUTPUT_DIR}/ios-simulator.xcarchive/Products/Library/Frameworks/${FRAMEWORK_NAME}.framework" \
    -framework "${OUTPUT_DIR}/macos.xcarchive/Products/Library/Frameworks/${FRAMEWORK_NAME}.framework" \
    -output "${XCFRAMEWORK_PATH}"

echo "✅ XCFramework 构建完成！"
echo "📍 输出路径: ${XCFRAMEWORK_PATH}"

# 5. 创建压缩包
echo "🗜️ 创建压缩包..."
cd "${OUTPUT_DIR}"
zip -r "${FRAMEWORK_NAME}.xcframework.zip" "${FRAMEWORK_NAME}.xcframework"
echo "✅ 压缩包创建完成: ${FRAMEWORK_NAME}.xcframework.zip"

# 6. 计算校验和
echo "🔐 计算 SHA256 校验和..."
shasum -a 256 "${FRAMEWORK_NAME}.xcframework.zip"
```

### 2.2 执行构建

```bash
# 赋予执行权限
chmod +x build_xcframework.sh

# 执行构建
./build_xcframework.sh
```

### 2.3 分发 XCFramework

#### 方式 A: 直接分发文件

1. 将 `VideoAnalysisSDK.xcframework.zip` 发送给客户
2. 客户解压后拖入 Xcode 项目
3. 在 Target → General → Frameworks, Libraries, and Embedded Content 中添加

#### 方式 B: 通过 SPM 分发（推荐）

创建 `Package.swift`：

```swift
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VideoAnalysisSDK",
    platforms: [
        .iOS(.v14),
        .macOS(.v11),
        .tvOS(.v14)
    ],
    products: [
        .library(
            name: "VideoAnalysisSDK",
            targets: ["VideoAnalysisSDK"]),
    ],
    targets: [
        .binaryTarget(
            name: "VideoAnalysisSDK",
            url: "https://github.com/yourusername/VideoAnalysisSDK/releases/download/1.0.0/VideoAnalysisSDK.xcframework.zip",
            checksum: "你的SHA256校验和"
        )
    ]
)
```

上传到 GitHub Releases：

```bash
# 1. 创建 Release
gh release create 1.0.0 \
    ./build/VideoAnalysisSDK.xcframework.zip \
    --title "VideoAnalysisSDK v1.0.0" \
    --notes "首次发布"

# 2. 获取下载链接和校验和
# 更新 Package.swift 中的 url 和 checksum
```

---

## 方式 3: CocoaPods

### 3.1 创建 Podspec

创建 `VideoAnalysisSDK.podspec`：

```ruby
Pod::Spec.new do |s|
  s.name             = 'VideoAnalysisSDK'
  s.version          = '1.0.0'
  s.summary          = '篮球视频分析 SDK - 推理、检测、剪辑一体化解决方案'
  s.description      = <<-DESC
    VideoAnalysisSDK 是一个专为篮球视频分析设计的完整 SDK，
    集成了 CoreML 推理、进球检测和自动剪辑功能。
  DESC

  s.homepage         = 'https://github.com/yourusername/VideoAnalysisSDK'
  s.license          = { :type => 'MIT', :file => 'LICENSE' }
  s.author           = { 'Your Name' => 'your.email@example.com' }
  s.source           = { :git => 'https://github.com/yourusername/VideoAnalysisSDK.git', :tag => s.version.to_s }

  s.ios.deployment_target = '14.0'
  s.osx.deployment_target = '11.0'
  s.tvos.deployment_target = '14.0'

  s.swift_version = '5.9'

  s.source_files = 'Sources/VideoAnalysisSDK/**/*.swift'
  s.resources = 'Sources/VideoAnalysisSDK/Resources/**/*'

  s.frameworks = 'Foundation', 'AVFoundation', 'CoreML', 'Vision', 'CoreImage'
end
```

### 3.2 验证 Podspec

```bash
# 验证 podspec
pod spec lint VideoAnalysisSDK.podspec

# 如果有警告但想忽略
pod spec lint VideoAnalysisSDK.podspec --allow-warnings
```

### 3.3 发布到 CocoaPods

```bash
# 1. 注册 CocoaPods Trunk（首次）
pod trunk register your.email@example.com 'Your Name'

# 2. 推送到 CocoaPods
pod trunk push VideoAnalysisSDK.podspec

# 3. 如果有警告但想忽略
pod trunk push VideoAnalysisSDK.podspec --allow-warnings
```

### 3.4 使用方式

其他开发者在 `Podfile` 中添加：

```ruby
platform :ios, '14.0'
use_frameworks!

target 'YourApp' do
  pod 'VideoAnalysisSDK', '~> 1.0'
end
```

然后执行：

```bash
pod install
```

---

## 方式 4: 手动集成

### 4.1 准备分发包

```bash
# 创建分发目录
mkdir -p VideoAnalysisSDK-Manual
cd VideoAnalysisSDK-Manual

# 复制源代码
cp -r ../Sources/VideoAnalysisSDK ./Sources

# 复制文档
cp ../README.md ./
cp ../LICENSE ./
cp ../CHANGELOG.md ./

# 创建集成说明
cat > INTEGRATION.md << 'EOF'
# 手动集成指南

## 步骤 1: 添加源文件

1. 将 `Sources/VideoAnalysisSDK` 文件夹拖入你的 Xcode 项目
2. 确保选中 "Copy items if needed"
3. 选择正确的 Target

## 步骤 2: 配置依赖

在 Target → Build Phases → Link Binary With Libraries 中添加：
- AVFoundation.framework
- CoreML.framework
- Vision.framework
- CoreImage.framework

## 步骤 3: 使用

```swift
import VideoAnalysisSDK

// 开始使用
let service = try VideoAnalysisSDK.createVideoAnalysisService(...)
```
EOF

# 打包
cd ..
zip -r VideoAnalysisSDK-Manual-v1.0.0.zip VideoAnalysisSDK-Manual
```

### 4.2 分发

将 `VideoAnalysisSDK-Manual-v1.0.0.zip` 发送给客户，附上 `INTEGRATION.md` 说明。

---

## 📝 版本管理最佳实践

### 语义化版本

遵循 [Semantic Versioning](https://semver.org/)：

- **主版本号 (Major)**: 不兼容的 API 变更
- **次版本号 (Minor)**: 向后兼容的功能新增
- **修订号 (Patch)**: 向后兼容的问题修正

示例：
- `1.0.0` - 首次发布
- `1.1.0` - 新增功能（兼容）
- `1.1.1` - Bug 修复
- `2.0.0` - 破坏性变更

### 发布流程

```bash
# 1. 更新版本号
# 修改 Package.swift、podspec 等文件中的版本号

# 2. 更新 CHANGELOG.md
cat >> CHANGELOG.md << 'EOF'
## [1.1.0] - 2024-02-10

### Added
- 新增云端推理支持
- 新增足球检测模式

### Fixed
- 修复内存泄漏问题
- 修复剪辑时间不准确的问题
EOF

# 3. 提交变更
git add .
git commit -m "Release v1.1.0"

# 4. 创建标签
git tag 1.1.0
git push origin main
git push origin 1.1.0

# 5. 创建 GitHub Release
gh release create 1.1.0 \
    --title "v1.1.0" \
    --notes-file CHANGELOG.md

# 6. 发布到 CocoaPods（如果使用）
pod trunk push VideoAnalysisSDK.podspec
```

---

## 📚 文档和示例

### 必备文档

确保提供以下文档：

- ✅ `README.md` - 快速开始和基本用法
- ✅ `CHANGELOG.md` - 版本变更记录
- ✅ `LICENSE` - 许可证
- ✅ `ARCHITECTURE.md` - 架构设计
- ✅ `DISTRIBUTION_GUIDE.md` - 本文档
- ✅ `Examples/` - 示例代码

### 示例项目

创建一个完整的示例项目：

```bash
# 创建示例项目目录
mkdir -p Examples/BasketballAnalysisDemo

# 创建 Package.swift
cat > Examples/BasketballAnalysisDemo/Package.swift << 'EOF'
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BasketballAnalysisDemo",
    platforms: [.iOS(.v14)],
    dependencies: [
        .package(path: "../../")  // 本地依赖
    ],
    targets: [
        .executableTarget(
            name: "BasketballAnalysisDemo",
            dependencies: ["VideoAnalysisSDK"]),
    ]
)
EOF
```

---

## 🔒 私有分发（企业内部）

### 方式 A: 私有 Git 仓库

```bash
# 使用私有 GitHub/GitLab 仓库
git remote add origin https://github.com/yourcompany/VideoAnalysisSDK.git

# 客户端使用时需要配置访问权限
# 在 Package.swift 中使用私有仓库 URL
.package(url: "https://github.com/yourcompany/VideoAnalysisSDK.git", from: "1.0.0")
```

### 方式 B: 私有 CocoaPods Spec Repo

```bash
# 1. 创建私有 Spec Repo
pod repo add yourcompany-specs https://github.com/yourcompany/cocoapods-specs.git

# 2. 推送到私有 Repo
pod repo push yourcompany-specs VideoAnalysisSDK.podspec

# 3. 客户端 Podfile 配置
source 'https://github.com/yourcompany/cocoapods-specs.git'
source 'https://github.com/CocoaPods/Specs.git'

pod 'VideoAnalysisSDK', '~> 1.0'
```

### 方式 C: 内部文件服务器

```bash
# 1. 构建 XCFramework
./build_xcframework.sh

# 2. 上传到内部服务器
scp build/VideoAnalysisSDK.xcframework.zip \
    user@internal-server:/path/to/frameworks/

# 3. 在 Package.swift 中使用内部 URL
.binaryTarget(
    name: "VideoAnalysisSDK",
    url: "https://internal-server.com/frameworks/VideoAnalysisSDK.xcframework.zip",
    checksum: "..."
)
```

---

## ✅ 发布前检查清单

### 代码质量

- [ ] 所有测试通过 (`swift test`)
- [ ] 代码格式化一致
- [ ] 无编译警告
- [ ] API 文档完整

### 文档

- [ ] README.md 更新
- [ ] CHANGELOG.md 更新
- [ ] 示例代码可运行
- [ ] API 文档生成

### 版本管理

- [ ] 版本号更新（Package.swift, podspec）
- [ ] Git 标签创建
- [ ] GitHub Release 创建

### 测试

- [ ] 在真实设备上测试
- [ ] 在模拟器上测试
- [ ] 多个 iOS 版本测试
- [ ] 内存泄漏检查

---

## 🚀 快速发布脚本

创建 `release.sh` 自动化发布流程：

```bash
#!/bin/bash

VERSION=$1

if [ -z "$VERSION" ]; then
    echo "用法: ./release.sh <version>"
    echo "示例: ./release.sh 1.0.0"
    exit 1
fi

echo "🚀 开始发布 VideoAnalysisSDK v${VERSION}..."

# 1. 运行测试
echo "🧪 运行测试..."
swift test || exit 1

# 2. 更新版本号
echo "📝 更新版本号..."
# 这里可以添加自动更新版本号的脚本

# 3. 提交变更
echo "💾 提交变更..."
git add .
git commit -m "Release v${VERSION}"

# 4. 创建标签
echo "🏷️ 创建标签..."
git tag ${VERSION}

# 5. 推送到远程
echo "📤 推送到远程..."
git push origin main
git push origin ${VERSION}

# 6. 构建 XCFramework
echo "🔨 构建 XCFramework..."
./build_xcframework.sh

# 7. 创建 GitHub Release
echo "📦 创建 GitHub Release..."
gh release create ${VERSION} \
    ./build/VideoAnalysisSDK.xcframework.zip \
    --title "v${VERSION}" \
    --notes "See CHANGELOG.md for details"

# 8. 发布到 CocoaPods（可选）
# echo "☕ 发布到 CocoaPods..."
# pod trunk push VideoAnalysisSDK.podspec

echo "✅ 发布完成！"
echo "📍 GitHub Release: https://github.com/yourusername/VideoAnalysisSDK/releases/tag/${VERSION}"
```

使用方式：

```bash
chmod +x release.sh
./release.sh 1.0.0
```

---

## 📞 技术支持

### 提供支持渠道

在 README.md 中添加：

```markdown
## 技术支持

- 📧 Email: support@yourcompany.com
- 💬 Slack: [加入我们的 Slack](https://yourcompany.slack.com)
- 🐛 Issues: [GitHub Issues](https://github.com/yourusername/VideoAnalysisSDK/issues)
- 📖 文档: [完整文档](https://docs.yourcompany.com/videoanalysis-sdk)
```

---

## 🎯 总结

### 推荐方案

| 场景 | 推荐方式 | 原因 |
|------|---------|------|
| 开源项目 | SPM (源码) | 简单、透明、易维护 |
| 商业闭源 | SPM (XCFramework) | 保护源码、支持多平台 |
| 企业内部 | 私有 Git + SPM | 安全、可控 |
| 快速测试 | 手动集成 | 无需配置 |

### 下一步

1. 选择合适的分发方式
2. 按照本指南完成配置
3. 测试集成流程
4. 发布第一个版本
5. 收集用户反馈

---

**祝你的 SDK 发布顺利！** 🎉
