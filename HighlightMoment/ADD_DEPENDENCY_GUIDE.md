# 在 Xcode 中添加依赖 - 图文指南

## 🎯 快速开始

### 第一步：打开项目

```bash
open ../HighlightMoment.xcodeproj
```

## 📦 添加 Swift Package 依赖

### 方法 A: 通过 Xcode UI（推荐）

#### 1. 打开包管理界面

在 Xcode 中：
```
File → Add Package Dependencies...
```

或者：
```
项目导航器 → 选择项目文件 → 选择 Target → Package Dependencies 标签 → 点击 "+"
```

#### 2. 搜索或输入包 URL

在搜索框中输入：
- 包的 Git URL（如：`https://github.com/Alamofire/Alamofire.git`）
- 或者包名（Xcode 会搜索 GitHub）

#### 3. 选择版本规则

- **Up to Next Major Version**: `1.0.0 < 2.0.0` （推荐）
- **Up to Next Minor Version**: `1.0.0 < 1.1.0`
- **Exact Version**: 精确版本
- **Branch**: 特定分支
- **Commit**: 特定提交

#### 4. 添加到 Target

选择要添加包的 Target（通常是 `HighlightMoment`）

#### 5. 完成

点击 "Add Package"，Xcode 会自动下载并集成包。

### 方法 B: 编辑项目文件（高级）

不推荐手动编辑，容易出错。

## 🔧 移除依赖

### 移除 Swift Package

1. 在项目导航器中选择项目文件
2. 选择 Target
3. 点击 "Package Dependencies" 标签
4. 选择要移除的包
5. 点击 "-" 按钮

### 移除缺失的依赖（当前项目问题）

当前项目有一个缺失的依赖 `VideoAnalysisSDK`，需要移除：

1. 打开项目：
   ```bash
   open ../HighlightMoment.xcodeproj
   ```

2. 在 Xcode 中：
   - 选择项目文件（左侧导航栏顶部的蓝色图标）
   - 选择 "HighlightMoment" target
   - 点击 "Package Dependencies" 标签
   - 找到 "VideoAnalysisSDK"（可能显示为红色或警告）
   - 选中它并点击 "-" 删除

3. 保存并重新构建：
   ```bash
   ./run.sh build
   ```

## 📚 常用包推荐

### 网络请求

```
Alamofire
https://github.com/Alamofire/Alamofire.git
版本: 5.8.0 或更高
```

### JSON 处理

```
SwiftyJSON
https://github.com/SwiftyJSON/SwiftyJSON.git
版本: 5.0.0 或更高
```

### 图表

```
Charts
https://github.com/danielgindi/Charts.git
版本: 5.0.0 或更高
```

### 图片加载

```
Kingfisher
https://github.com/onevcat/Kingfisher.git
版本: 7.0.0 或更高
```

### SwiftUI 扩展

```
SwiftUIX
https://github.com/SwiftUIX/SwiftUIX.git
版本: 最新
```

## 💡 使用依赖

### 导入包

在 Swift 文件中：

```swift
import Alamofire
import SwiftyJSON
import Charts
```

### 示例：使用 Alamofire

```swift
import Alamofire

func fetchData() {
    AF.request("https://api.example.com/data")
        .responseJSON { response in
            switch response.result {
            case .success(let value):
                print("Success: \(value)")
            case .failure(let error):
                print("Error: \(error)")
            }
        }
}
```

### 示例：使用 SwiftyJSON

```swift
import SwiftyJSON

let jsonString = """
{
    "name": "John",
    "age": 30
}
"""

if let data = jsonString.data(using: .utf8) {
    let json = try? JSON(data: data)
    let name = json?["name"].stringValue
    let age = json?["age"].intValue
}
```

## 🔍 验证依赖

### 检查依赖是否正确添加

1. 在 Xcode 中查看 Package Dependencies 标签
2. 确保所有包都显示为绿色（已解析）
3. 尝试导入包：
   ```swift
   import PackageName
   ```

### 解决依赖问题

如果依赖无法解析：

1. 清理缓存：
   ```bash
   rm -rf ~/Library/Caches/org.swift.swiftpm
   rm -rf ~/Library/Developer/Xcode/DerivedData
   ```

2. 在 Xcode 中：
   ```
   File → Packages → Reset Package Caches
   File → Packages → Update to Latest Package Versions
   ```

3. 重新构建：
   ```bash
   ./run.sh clean
   ./run.sh build
   ```

## 🎨 项目特定建议

### 当前项目不需要额外依赖

HighlightMoment 项目主要使用系统框架：

```swift
import SwiftUI          // UI 框架
import AVFoundation     // 视频处理
import CoreML           // 机器学习
import Vision           // 视觉识别
```

这些都是 Apple 提供的系统框架，无需添加外部依赖。

### 如果需要添加功能

根据需求选择：

**数据可视化**（显示统计图表）：
```
Charts - https://github.com/danielgindi/Charts.git
```

**网络功能**（上传/下载视频）：
```
Alamofire - https://github.com/Alamofire/Alamofire.git
```

**数据持久化**（保存配置）：
```
使用系统的 UserDefaults 或 CoreData，无需额外依赖
```

## 🛠️ 故障排除

### 问题 1: 包无法下载

**原因**: 网络问题或 Git 配置问题

**解决**:
```bash
# 检查 Git 配置
git config --global --list

# 测试网络连接
ping github.com

# 使用代理（如果需要）
git config --global http.proxy http://proxy.example.com:8080
```

### 问题 2: 版本冲突

**原因**: 不同包依赖同一个包的不同版本

**解决**:
1. 更新所有包到最新版本
2. 或者指定兼容的版本范围

### 问题 3: 构建失败

**原因**: 包与项目配置不兼容

**解决**:
1. 检查包的最低系统要求
2. 更新 Xcode 到最新版本
3. 查看包的文档和 Issues

## 📖 更多资源

- [Swift Package Manager 文档](https://swift.org/package-manager/)
- [Xcode 包管理指南](https://developer.apple.com/documentation/xcode/adding-package-dependencies-to-your-app)
- [Swift Package Index](https://swiftpackageindex.com/) - 搜索 Swift 包

## ✅ 检查清单

在添加依赖后，确保：

- [ ] 包已成功下载（Package Dependencies 显示绿色）
- [ ] 可以成功导入包
- [ ] 项目可以成功构建
- [ ] 运行时没有错误
- [ ] 提交代码前测试所有功能

## 🎯 下一步

1. 运行 `./fix-dependencies.sh` 检查当前依赖问题
2. 在 Xcode 中移除缺失的 VideoAnalysisSDK
3. 根据需要添加新的依赖
4. 重新构建并测试：`./run.sh build`
