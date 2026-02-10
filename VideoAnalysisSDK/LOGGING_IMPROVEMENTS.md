# 日志系统改进说明

## 改进概述

本次更新为 VideoAnalysisSDK 添加了完整的日志输出系统，覆盖从配置初始化到检测完成的整个流程。

## 改进的模块

### 1. VideoAnalysisService (视频分析服务)

**改进内容**:
- ✅ 启动时打印完整配置信息（推理配置、分析配置、调试模式）
- ✅ 视频加载阶段显示文件信息、时长、分析范围
- ✅ 逐帧分析开始时显示分辨率和跳帧策略
- ✅ 每100帧打印一次检测统计
- ✅ 完成时显示详细统计（处理帧数、耗时、平均FPS、事件数）
- ✅ 事件处理时显示详细信息（校准进度、事件时间戳、剪辑状态）

**日志示例**:
```
============================================================
🎬 开始视频分析
============================================================
📹 视频文件: test_basketball.mp4
📊 配置信息:
   • 推理配置:
     - 置信度阈值: 0.15
     - NMS阈值: 0.45
   ...
============================================================
```

### 2. CoreMLInferenceService (推理服务)

**改进内容**:
- ✅ 初始化时打印推理配置（置信度、NMS、内存优化、标签过滤）
- ✅ 模型加载成功/失败状态
- ✅ 推理结果统计（检测数量、过滤结果）

**日志示例**:
```
🧠 初始化推理服务
   • 置信度阈值: 0.15
   • NMS阈值: 0.45
   • 最大检测数: 50
   • 内存优化: 开启
   • 标签过滤: basketball, rim
✅ 推理模型加载成功
```

### 3. AnalysisLogicService (分析逻辑服务)

**改进内容**:
- ✅ 初始化时打印检测参数（目标标签、对象标签、校准帧数、事件窗口等）
- ✅ 校准阶段显示详细进度（每5帧更新，显示检测到的对象和置信度）
- ✅ 事件检测阶段显示对象位置、交互检测、区域判定、时间窗口检查
- ✅ 调试模式下显示更详细的检测信息

**日志示例**:
```
🎯 初始化分析逻辑服务
   • 目标标签: rim, hoop, basket
   • 对象标签: ball, basketball
   • 校准帧数: 30
   • 事件窗口: 2.5s

🔍 帧检测: 总对象=3 [rim, person, basketball], 目标对象=1
✅ 校准样本 5/30: rim (置信度: 0.85)
   🟢 校准进度: 10/30 (33%)

⚽ 对象: basketball (置信度: 0.78) at (0.450, 0.280)
⚡ 交互检测: 距离=0.052 < 阈值=0.2
🎯 对象进入目标区域: (0.450, 0.280)
⏱️  时间差检查: 0.15s (窗口: 0.05s - 2.5s)
🎉 事件判定成功！
```

### 4. VideoClipService (剪辑服务)

**改进内容**:
- ✅ 初始化时打印剪辑配置（前后时间、并发数、输出目录）
- ✅ 每个剪辑任务显示详细信息（时间戳、范围、时长、文件名）
- ✅ 剪辑完成显示耗时、文件大小、保存路径
- ✅ 剪辑失败显示错误原因

**日志示例**:
```
✂️  初始化剪辑服务
   • 前置时间: 5.0s
   • 后置时间: 3.0s
   • 最大并发数: 2
   • 输出目录: /Users/xxx/Documents/VideoClips/GoalDetectionTest

   ✂️  剪辑 #1:
      • 时间戳: 12.50s
      • 范围: 7.50s - 15.50s
      • 时长: 8.00s
      • 文件名: clip_1_12s.mp4
      ✅ 剪辑完成 (耗时: 2.35s)
      • 文件大小: 2MB
      • 保存路径: /Users/xxx/Documents/VideoClips/GoalDetectionTest/clip_1_12s.mp4
```

## 日志级别

### 标准模式 (debugMode = false)
只显示关键信息：
- 初始化配置
- 校准进度（每10帧）
- 事件检测
- 剪辑状态
- 完成统计

### 调试模式 (debugMode = true)
显示详细信息：
- 每帧检测结果
- 对象位置和置信度
- 交互距离计算
- 区域判定详情
- 时间窗口检查

## 日志符号系统

| 符号 | 模块 | 含义 |
|------|------|------|
| 🎬 | VideoAnalysis | 开始分析 |
| 📹 | VideoAnalysis | 视频文件 |
| 📊 | VideoAnalysis | 统计信息 |
| 🧠 | Inference | 推理服务 |
| 🎯 | Logic | 分析逻辑 |
| ✂️ | Clip | 剪辑服务 |
| 📂 | VideoAnalysis | 文件操作 |
| 🚀 | VideoAnalysis | 开始处理 |
| 🔍 | Logic | 检测信息 |
| 🟢 | Logic | 校准进度 |
| ✅ | All | 成功完成 |
| ⚽ | Logic | 对象检测 |
| ⚡ | Logic | 交互检测 |
| 📍 | Logic | 区域检测 |
| ⏱️ | Logic | 时间检查 |
| 🎉 | Logic | 事件判定 |
| ⏳ | VideoAnalysis | 进度更新 |
| ❌ | All | 错误信息 |
| ⚠️ | All | 警告信息 |

## 性能监控指标

日志中包含的关键性能指标：

1. **处理帧数**: 实际处理的视频帧数
2. **处理时长**: 从开始到结束的总耗时
3. **平均FPS**: 处理速度（帧/秒）
4. **剪辑耗时**: 每个剪辑任务的耗时
5. **文件大小**: 生成的剪辑文件大小
6. **校准进度**: 校准阶段的进度百分比
7. **检测统计**: 每100帧的检测对象数量

## 使用建议

### 开发阶段
```swift
let config = VideoAnalysisConfig(
    inferenceConfig: .default,
    debugMode: true  // 开启调试模式
)
```

### 生产环境
```swift
let config = VideoAnalysisConfig(
    inferenceConfig: .default,
    debugMode: false  // 关闭调试模式
)
```

### 性能调优
关注以下日志指标：
- 平均FPS < 20: 考虑增加 `frameSkip`
- 剪辑耗时 > 5s: 考虑减少 `maxConcurrentExports`
- 内存占用高: 确保 `enableMemoryOptimization = true`

### 问题排查
1. **校准失败**: 查看 "🔍 帧检测" 日志，检查是否检测到目标对象
2. **误检**: 查看 "⚽ 对象检测" 日志，检查置信度和位置
3. **漏检**: 查看 "⏱️ 时间差检查" 日志，检查时间窗口设置
4. **剪辑失败**: 查看 "❌ 剪辑失败" 日志，检查时间范围

## 文件清单

本次改进涉及的文件：

1. `Sources/VideoAnalysisSDK/Core/VideoAnalysis/VideoAnalysisService.swift`
2. `Sources/VideoAnalysisSDK/Core/Inference/CoreMLInferenceService.swift`
3. `Sources/VideoAnalysisSDK/Core/Logic/AnalysisLogicService.swift`
4. `Sources/VideoAnalysisSDK/Core/VideoClip/VideoClipService.swift`
5. `LOGGING_EXAMPLE.md` (新增)
6. `LOGGING_IMPROVEMENTS.md` (本文件)
7. `run_test.sh` (测试脚本)

## 测试方法

运行测试查看完整日志：

```bash
# 方法1: 使用测试脚本
./run_test.sh

# 方法2: 直接运行测试
swift test --filter testGoalDetectionAndClipping

# 方法3: 运行所有测试
swift test
```

## 后续改进建议

1. **日志级别**: 添加 VERBOSE、INFO、WARNING、ERROR 级别
2. **日志文件**: 支持将日志输出到文件
3. **日志格式**: 支持 JSON 格式输出
4. **性能分析**: 添加更详细的性能分析日志
5. **可视化**: 提供日志可视化工具
