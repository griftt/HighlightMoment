# SDK 迁移检查清单

## ✅ 迁移步骤

### 第 1 步：添加 SDK 依赖

- [ ] 在 Xcode 中添加 VideoAnalysisSDK 包
- [ ] 验证 SDK 可以正常导入
- [ ] 构建项目确保无错误

**操作**:
```bash
# 打开项目
open ../HighlightMoment.xcodeproj

# 在 Xcode 中：
# File → Add Package Dependencies...
# 添加 VideoAnalysisSDK
```

### 第 2 步：集成配置适配器

- [ ] 确认 `SDKConfigAdapter.swift` 已添加到项目
- [ ] 验证配置转换方法可用
- [ ] 测试配置转换

**验证**:
```swift
let detConfig = DetectorConfig.default
let sdkConfig = detConfig.toSDKConfig()
print(sdkConfig)
```

### 第 3 步：更新 ViewModel

- [ ] 使用 `ProcessingViewModelSDK` 替换旧的 ViewModel
- [ ] 更新 View 中的 ViewModel 引用
- [ ] 测试基本功能

**修改文件**:
- `Views/ModernAutoEditorView.swift`
- `Views/DashboardContent.swift`
- 其他使用 ProcessingViewModel 的 View

**示例**:
```swift
// 旧版本
@StateObject private var viewModel = ProcessingViewModel()

// 新版本
@StateObject private var viewModel = ProcessingViewModelSDK()
```

### 第 4 步：移除旧代码

- [ ] 备份旧的服务实现
- [ ] 移除不再使用的文件
- [ ] 清理导入语句

**可以移除的文件**:
- `Services/VideoAnalysisService.swift` (旧版本)
- `Services/InferenceService.swift` (旧版本)
- `Services/VideoAnalysisCoordinator.swift` (如果不再使用)
- `Services/Implementations/VideoAnalysisServiceImpl.swift` (如果不再使用)
- `Services/Implementations/CoreMLInferenceService.swift` (如果不再使用)

**注意**: 先备份再删除！

### 第 5 步：测试功能

- [ ] 测试视频选择
- [ ] 测试分析启动
- [ ] 测试进度显示
- [ ] 测试日志输出
- [ ] 测试进球检测
- [ ] 测试剪辑生成
- [ ] 测试暂停/恢复
- [ ] 测试停止功能
- [ ] 测试错误处理

### 第 6 步：验证配置

- [ ] 测试默认配置
- [ ] 测试宽松配置
- [ ] 测试严格配置
- [ ] 测试自定义配置
- [ ] 验证参数生效

### 第 7 步：性能测试

- [ ] 测试内存使用
- [ ] 测试处理速度
- [ ] 测试长视频处理
- [ ] 测试并发剪辑

### 第 8 步：文档更新

- [ ] 更新 README
- [ ] 更新使用文档
- [ ] 添加 SDK 相关说明

## 📋 配置映射验证

### 推理参数

- [ ] confThresRim → inferenceConfig.confidenceThreshold
- [ ] confThresBall → inferenceConfig.confidenceThreshold
- [ ] NMS 阈值正确设置

### 性能参数

- [ ] frameSkip 正确映射
- [ ] calibrationFrames 正确映射

### 时间参数

- [ ] startTime 正确映射
- [ ] endTime 正确映射

### 事件检测参数

- [ ] shotWindow → eventWindow
- [ ] shotCooldown → eventCooldown
- [ ] minInteractionInterval 正确映射

### 空间参数

- [ ] goalZoneHeight → targetZoneHeight
- [ ] goalZoneHorizontalExpansion → targetZoneHorizontalExpansion
- [ ] interactionDistanceThreshold 正确映射
- [ ] rimExpansionFactor → targetExpansionFactor
- [ ] closeProximityThreshold 正确映射

### 剪辑参数

- [ ] clipLeadTime → leadTime
- [ ] clipTrailTime → trailTime
- [ ] maxConcurrentExports 正确映射
- [ ] exportTimeout 正确映射

### 标签配置

- [ ] targetLabels 正确设置（篮筐标签）
- [ ] objectLabels 正确设置（篮球标签）

### 调试参数

- [ ] debugMode 正确映射

## 🔍 测试用例

### 基础功能测试

```swift
// 测试 1: 默认配置
let config = DetectorConfig.default
let sdkConfig = config.toSDKConfig()
// 验证所有参数正确转换

// 测试 2: 自定义配置
var config = DetectorConfig.default
config.confThresRim = 0.20
config.shotWindow = 3.0
let sdkConfig = config.toSDKConfig()
// 验证自定义参数生效

// 测试 3: 时间范围
var config = DetectorConfig.default
config.startTime = 60.0
config.endTime = 300.0
let sdkConfig = config.toSDKConfig()
// 验证时间范围正确
```

### 回调测试

```swift
// 测试所有回调是否正常触发
var logReceived = false
var progressReceived = false
var eventReceived = false
var clipReceived = false
var completionReceived = false

let callbacks = VideoAnalysisCallbacks(
    onLog: { _ in logReceived = true },
    onProgress: { _ in progressReceived = true },
    onEvent: { _ in eventReceived = true },
    onClipCreated: { _ in clipReceived = true },
    onCompletion: { _ in completionReceived = true },
    onError: { _ in }
)

// 运行分析并验证所有回调都被触发
```

## 🐛 常见问题

### 问题 1: SDK 导入失败

**检查**:
- [ ] SDK 是否已添加到项目依赖
- [ ] 项目是否成功构建
- [ ] 是否需要清理缓存

**解决**:
```bash
./run.sh clean
./run.sh build
```

### 问题 2: 配置转换错误

**检查**:
- [ ] SDKConfigAdapter 是否正确实现
- [ ] 所有参数是否都有映射
- [ ] 参数类型是否匹配

**解决**:
查看 `Models/SDKConfigAdapter.swift` 确保所有参数正确映射

### 问题 3: 回调未触发

**检查**:
- [ ] 回调是否在主线程更新 UI
- [ ] 是否使用了 weak self
- [ ] 是否有循环引用

**解决**:
```swift
onLog: { [weak self] log in
    DispatchQueue.main.async {
        self?.logs.append(log)
    }
}
```

### 问题 4: 性能下降

**检查**:
- [ ] frameSkip 是否设置合理
- [ ] maxConcurrentExports 是否过大
- [ ] 是否开启了不必要的调试模式

**解决**:
使用 performance 预设配置：
```swift
let config = DetectorConfig.performance
```

## 📊 迁移进度追踪

### 代码迁移

- [ ] 配置适配器 (SDKConfigAdapter.swift) ✅
- [ ] ViewModel 实现 (ProcessingViewModelSDK.swift) ✅
- [ ] View 更新
- [ ] 旧代码清理

### 测试完成度

- [ ] 单元测试
- [ ] 集成测试
- [ ] UI 测试
- [ ] 性能测试

### 文档完成度

- [ ] SDK 集成指南 ✅
- [ ] 迁移检查清单 ✅
- [ ] API 参考文档
- [ ] 使用示例

## 🎯 完成标准

### 功能完整性

- [ ] 所有原有功能正常工作
- [ ] 新功能可以正常使用
- [ ] 无明显 bug

### 性能标准

- [ ] 处理速度不低于旧版本
- [ ] 内存使用合理
- [ ] 无内存泄漏

### 代码质量

- [ ] 代码结构清晰
- [ ] 注释完整
- [ ] 符合编码规范

### 文档完整性

- [ ] 所有文档已更新
- [ ] 示例代码可运行
- [ ] 说明清晰易懂

## 📝 迁移日志

记录迁移过程中的重要变更：

```
日期: 2026-02-11
- ✅ 创建 SDKConfigAdapter
- ✅ 创建 ProcessingViewModelSDK
- ✅ 创建集成文档
- ⏳ 待更新 View 层
- ⏳ 待测试完整功能
```

## 🚀 下一步行动

1. **立即执行**:
   - [ ] 在 Xcode 中添加 VideoAnalysisSDK 依赖
   - [ ] 验证 SDK 可以导入
   - [ ] 运行基础测试

2. **短期目标** (1-2天):
   - [ ] 更新所有 View 使用新 ViewModel
   - [ ] 完成功能测试
   - [ ] 修复发现的问题

3. **中期目标** (3-5天):
   - [ ] 清理旧代码
   - [ ] 优化性能
   - [ ] 完善文档

4. **长期目标** (1-2周):
   - [ ] 添加新功能
   - [ ] 性能优化
   - [ ] 用户反馈收集

## 💡 提示

- 每完成一个步骤就打勾 ✅
- 遇到问题记录在迁移日志中
- 定期备份代码
- 保持与团队沟通
