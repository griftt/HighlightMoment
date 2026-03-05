# HighlightMoment 编程规范

## 目录
1. [代码风格](#代码风格)
2. [文件组织](#文件组织)
3. [命名规范](#命名规范)
4. [注释规范](#注释规范)
5. [Swift 最佳实践](#swift-最佳实践)
6. [测试规范](#测试规范)
7. [工具配置](#工具配置)

---

## 代码风格

### 基本规则
- 使用 Swift 默认缩进 (4 spaces)
- 使用 UTF-8 编码
- 文件末尾保留换行符
- 移除尾部空白

### 空格与括号
```swift
// ✅ 正确
if condition {
    // code
}

// ❌ 错误
if(condition){
    // code
}

// 括号内无空格
let arr = [1, 2, 3]
func foo(param: Int) -> Int
```

### 导入语句
```swift
import SwiftUI
import Combine
import CoreML
// 按字母顺序排列第三方库
```

---

## 文件组织

### 目录结构
```
HighlightMoment/
├── Models/          # 数据模型
├── ViewModels/      # 视图模型
├── Views/          # SwiftUI 视图
├── Components/     # 可复用组件
├── Helpers/        # 工具类
├── Resources/     # 资源文件
└── Tests/          # 单元测试
```

### 文件头
```swift
//
//  FileName.swift
//  HighlightMoment
//
//  Created by YourName on YYYY/MM/DD.
//
```

### 代码区块顺序
1. Imports
2. Type/Class/Struct 定义
3. Properties (static → instance)
4. Initialization
5. Public Methods
6. Private Methods

---

## 命名规范

### 通用规则
- 使用驼峰命名 (camelCase)
- 使用语义化命名，避免缩写 (除非是通用缩写如: URL, ID, API)
- 避免使用下划线

### 类型命名
- Class/Struct/Enum: UpperCamelCase
- Protocol: 以 Protocol 结尾 或 I 开头 (如: ViewModelProtocol)
- Extension: 原类型 + 功能描述

### 变量/函数命名
- 变量/常量: lowerCamelCase
- 函数: 动词开头 (如: startAnalysis, handleTap)
- Bool 变量: isXxx, hasXxx, shouldXxx

---

## 注释规范

### 必要注释场景
- 复杂业务逻辑
- 性能优化相关代码
- 安全相关逻辑
- 非 очевид 的算法

### MARK 使用
```swift
class ProcessingViewModel: ObservableObject {
    
    // MARK: - UI 绑定状态
    @Published var logs: [String] = []
    @Published var progress: Double = 0.0
    
    // MARK: - SDK 服务
    private var sdkService: VideoAnalysisServiceProtocol?
    
    // MARK: - 配置
    private var config: DetectorConfig = .default
    
    // MARK: - 启动分析
    func startAnalysis(fileURL: URL) {
        // ...
    }
}
```

---

## Swift 最佳实践

### 属性声明
```swift
// ✅ 显式类型标注
@Published var logs: [String] = []
var config: DetectorConfig = .default

// ✅ 私有属性
private let clipManager = ClipManager.shared
private var sdkService: VideoAnalysisServiceProtocol?
```

### 访问控制
```swift
// 内部使用 private
private var internalState: String

// 对外暴露使用 public var 或 @Published
@Published var logs: [String] = []
```

### 可选类型
```swift
// ✅ 使用 guard/if let 解包
guard let sdkService = self.sdkService else { return }

// ❌ 避免强制解包
// sdkService! // 不要这样写
```

### 闭包
```swift
// ✅ 尾随闭包
DispatchQueue.global(qos: .userInitiated).async { [weak self] in
    guard let self = self else { return }
    // code
}

// ✅ 简写 (单参数)
array.map { $0 * 2 }
```

### 错误处理
```swift
// ✅ 使用 do-catch
do {
    let service = try VideoAnalysisSDK.createVideoAnalysisService(...)
} catch {
    self.errorMessage = error.localizedDescription
}

// ✅ 使用 try? 简化
let config = try? JSONDecoder().decode(Config.self, from: data)
```

---

## 测试规范

### 测试框架
- 使用 Swift Testing (@Test)

### 测试文件命名
- `XXXTests.swift` - 单元测试
- `XXXUITests.swift` - UI 测试

### 测试结构
```swift
import Testing

struct HighlightMomentTests {

    @Test func example() async throws {
        #expect(1 + 1 == 2)
    }
}
```

---

## 工具配置

### SwiftLint
```bash
brew install swiftlint
swiftlint
```

### SwiftFormat
```bash
brew install swiftformat
swiftformat .
```

### 格式化脚本
```bash
# 格式化所有 Swift 文件
swiftformat HighlightMoment/ --config .swiftformat

# 检查代码风格
swiftlint --config .swiftlint.yml
```

---

## 自动化工具

### 建议的 Git Hooks
- pre-commit: 运行 swiftformat
- pre-push: 运行 swiftlint

### 配置文件位置
- `.swiftlint.yml` - SwiftLint 配置
- `.swiftformat` - SwiftFormat 配置
