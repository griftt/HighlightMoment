# 校准阶段置信度阈值逻辑详解

## 1. 整体架构

```
视频分析流程：
┌─────────────────┐    ┌─────────────────┐    ┌─────────────────┐
│   校准阶段      │ →  │   进球检测阶段   │ →  │   剪辑生成      │
│ (前30帧)        │    │ (完整视频)       │    │                 │
│ 置信度: 0.3     │    │ 置信度: 0.4/0.5  │    │                 │
│ 目标: 锁定篮筐   │    │ 目标: 检测进球   │    │                 │
└─────────────────┘    └─────────────────┘    └─────────────────┘
```

## 2. 置信度阈值的使用位置

### 2.1 校准阶段 (video_analysis_service.dart:265)
```dart
// 校准阶段：使用低置信度阈值
final detections = await inferenceService.detect(
  frameData.bytes,
  frameData.width,
  frameData.height,
  confThreshold: 0.3,  // 🔥 关键：校准专用低阈值
);
```

### 2.2 进球检测阶段 (video_analysis_service.dart:373, 448)
```dart
// 进球检测阶段：使用正常置信度阈值
final detections = await inferenceService.detect(
  frameData.bytes,
  frameData.width,
  frameData.height,
  confThreshold: config.confThresBall,  // 0.4 (篮球检测)
);
```

## 3. 置信度阈值的作用机制

### 3.1 AI模型输出处理
```dart
// 在推理服务中，置信度阈值用于过滤检测结果
if (maxConf < confThreshold) continue;  // 低于阈值的检测被丢弃
```

### 3.2 置信度阈值对检测结果的影响

| 置信度阈值 | 检测结果数量 | 检测质量 | 适用场景 |
|-----------|-------------|----------|----------|
| 0.9       | 很少        | 极高     | 高精度要求 |
| 0.5       | 中等        | 高       | 正常检测 |
| 0.3       | 较多        | 中等     | 校准阶段 |
| 0.1       | 很多        | 低       | 极宽松检测 |

## 4. 校准阶段为什么使用低置信度？

### 4.1 校准阶段的目标
```
校准阶段目标：收集足够的篮筐位置样本来确定篮筐的大致位置
- 不需要极高精度
- 需要足够的样本数量
- 允许一定的误检，后续会通过统计方法过滤
```

### 4.2 问题场景分析
```
用户遇到的问题：
- 原置信度阈值：0.5
- 检测结果：5/30 = 16.7%
- 失败原因：置信度要求过高，很多篮筐被过滤掉

优化后：
- 新置信度阈值：0.3
- 预期检测结果：12-18/30 = 40-60%
- 成功原因：更多篮筐样本被保留
```

## 5. 具体的数据流

### 5.1 校准阶段数据流
```
视频帧 → AI模型推理 → 原始检测结果 → 置信度过滤(0.3) → 篮筐样本收集
                                    ↓
                              保留更多样本，提高校准成功率
```

### 5.2 进球检测阶段数据流
```
视频帧 → AI模型推理 → 原始检测结果 → 置信度过滤(0.4/0.5) → 精确的篮球/篮筐检测
                                    ↓
                              保持高精度，确保进球检测准确
```

## 6. 代码中的具体实现

### 6.1 校准阶段调用
```dart
// 位置：_performCalibrationPhase 方法
await for (final frameData in _extractFramesForCalibrationNative(videoPath, fps, calibrationFrameSkip)) {
  // 运行推理（校准阶段只关注篮筐检测）
  final detections = await inferenceService.detect(
    frameData.bytes,
    frameData.width,
    frameData.height,
    confThreshold: 0.3,  // 🎯 校准专用低阈值
  );
  
  // 处理校准逻辑
  goalDetectionService.processFrame(frameDetection);
}
```

### 6.2 进球检测阶段调用
```dart
// 位置：_performDetectionWithFFmpeg 和 _performDetectionWithNative 方法
final detections = await inferenceService.detect(
  frameData.bytes,
  frameData.width,
  frameData.height,
  confThreshold: config.confThresBall,  // 🎯 正常检测阈值 (0.4)
);
```

## 7. 配置参数对比

### 7.1 DetectorConfig 中的配置
```dart
class DetectorConfig {
  final double confThresRim = 0.5;   // 篮筐检测阈值（进球检测阶段用）
  final double confThresBall = 0.4;  // 篮球检测阈值（进球检测阶段用）
  // 注意：校准阶段不使用这些配置，而是硬编码 0.3
}
```

### 7.2 实际使用的阈值
```
校准阶段：
- 篮筐检测：0.3 (硬编码，不使用 config.confThresRim)

进球检测阶段：
- 篮球检测：0.4 (使用 config.confThresBall)
- 篮筐检测：0.5 (使用 config.confThresRim，但实际代码中可能用 confThresBall)
```

## 8. 为什么这样设计？

### 8.1 两阶段检测的优势
```
1. 校准阶段：宽松检测，快速定位篮筐
   - 低置信度 → 更多样本 → 更高成功率
   
2. 检测阶段：精确检测，准确识别进球
   - 高置信度 → 高精度 → 减少误检
```

### 8.2 避免的问题
```
如果校准阶段也用高置信度：
- 样本不足 → 校准失败 → 整个分析失败
- 用户体验差 → 需要重新选择视频

如果检测阶段也用低置信度：
- 误检增加 → 假进球 → 用户困惑
- 精度下降 → 产品质量问题
```

## 9. 总结

校准阶段使用 0.3 的低置信度阈值是一个精心设计的策略：
- **目的**：确保收集到足够的篮筐样本进行位置校准
- **原理**：牺牲单个检测的精度，换取整体校准的成功率
- **效果**：从 16.7% 检测率提升到预期 40-60% 检测率
- **安全性**：不影响后续进球检测的精度，因为使用不同的阈值