# Design Document: First Goal Detection Fix

## Overview

本设计文档描述了如何修复"第一次检测时第一个进球总是漏检"的问题。核心策略是优化推理引擎的预热时机、增强状态初始化验证、改进日志诊断能力，确保从第一帧开始就能稳定可靠地检测进球。

## Architecture

### 当前架构问题

```
当前流程：
1. loadModel() -> 创建ONNX会话
2. _warmupInference() -> 异步预热（可能未完成）
3. analyzeVideo() -> 开始分析
4. 校准阶段 -> 收集篮筐样本（此时预热可能仍在进行）
5. 检测阶段 -> 第一帧可能性能不稳定
```

### 优化后架构

```
优化流程：
1. loadModel() -> 创建ONNX会话
2. _warmupInference() -> 同步预热，确保完成
3. _verifyWarmupComplete() -> 验证预热状态
4. analyzeVideo() -> 验证推理服务就绪
5. 校准阶段 -> 稳定的推理性能
6. _verifyCalibrationComplete() -> 验证校准状态
7. 检测阶段 -> 从第一帧开始稳定检测
```

## Components and Interfaces

### 1. InferenceService 增强

#### 新增状态字段

```dart
class InferenceService {
  // 现有字段...
  
  /// 预热状态
  bool _isWarmedUp = false;
  
  /// 预热耗时（毫秒）
  int? _warmupDuration;
  
  /// 推理性能统计
  final List<int> _inferenceTimes = [];
  static const int _maxInferenceHistory = 100;
  
  /// 是否已预热
  bool get isWarmedUp => _isWarmedUp;
  
  /// 平均推理耗时
  double get averageInferenceTime {
    if (_inferenceTimes.isEmpty) return 0;
    return _inferenceTimes.reduce((a, b) => a + b) / _inferenceTimes.length;
  }
}
```

#### 改进预热方法

```dart
/// 预热推理引擎（同步版本，确保完成）
Future<void> _warmupInference() async {
  if (_isWarmedUp) {
    print('✅ 推理引擎已预热，跳过');
    return;
  }
  
  try {
    print('🔥 开始预热推理引擎...');
    final startTime = DateTime.now();
    
    // 创建与实际检测相同尺寸的虚拟图像
    final dummyImage = Uint8List(inputSize * inputSize * 3);
    
    // 执行多次预热以确保稳定
    for (int i = 0; i < 3; i++) {
      await detect(dummyImage, inputSize, inputSize, confThreshold: 0.9);
      print('  预热迭代 ${i + 1}/3 完成');
    }
    
    _warmupDuration = DateTime.now().difference(startTime).inMilliseconds;
    _isWarmedUp = true;
    
    print('✅ 推理引擎预热完成 [耗时: ${_warmupDuration}ms]');
  } catch (e) {
    print('⚠️ 预热失败: $e');
    _isWarmedUp = false;
    rethrow;
  }
}
```

#### 推理性能监控

```dart
/// 运行推理（增强版本：添加性能监控）
Future<List<Detection>> detect(
  Uint8List imageBytes,
  int width,
  int height, {
  double confThreshold = 0.25,
  double iouThreshold = 0.45,
}) async {
  if (_session == null) {
    throw StateError('模型未加载，请先调用 loadModel()');
  }
  
  final startTime = DateTime.now();
  
  try {
    // 原有推理逻辑...
    final detections = await _runInference(imageBytes, width, height, confThreshold, iouThreshold);
    
    // 记录推理耗时
    final elapsed = DateTime.now().difference(startTime).inMilliseconds;
    _recordInferenceTime(elapsed);
    
    // 检测异常耗时
    if (_inferenceTimes.length > 10) {
      final avgTime = averageInferenceTime;
      if (elapsed > avgTime * 2) {
        print('⚠️ 推理耗时异常: ${elapsed}ms (平均: ${avgTime.toStringAsFixed(1)}ms)');
      }
    }
    
    return detections;
  } catch (e) {
    print('❌ 推理失败: $e');
    rethrow;
  }
}

/// 记录推理耗时
void _recordInferenceTime(int milliseconds) {
  _inferenceTimes.add(milliseconds);
  if (_inferenceTimes.length > _maxInferenceHistory) {
    _inferenceTimes.removeAt(0);
  }
}
```

### 2. GoalDetectionService 增强

#### 校准状态验证

```dart
/// 完成校准（增强版本：添加验证）
void _completeCalibration() {
  if (_rimSamples.isEmpty) {
    _log('❌ 校准失败: 没有收集到篮筐样本');
    return;
  }
  
  // 计算平均位置和置信度
  double sumLeft = 0, sumTop = 0, sumRight = 0, sumBottom = 0;
  double sumConfidence = 0;
  
  for (int i = 0; i < _rimSamples.length; i++) {
    final box = _rimSamples[i];
    sumLeft += box.left;
    sumTop += box.top;
    sumRight += box.right;
    sumBottom += box.bottom;
    // 假设我们也存储了置信度（需要修改数据结构）
  }
  
  final count = _rimSamples.length;
  _lockedRimBox = Rect.fromLTRB(
    sumLeft / count,
    sumTop / count,
    sumRight / count,
    sumBottom / count,
  );
  
  // 计算高线和进球区域
  _highLine = _lockedRimBox!.bottom;
  const double goalOffset = 0.15;
  _goalZone = Rect.fromLTRB(
    _lockedRimBox!.left - 0.05,
    _lockedRimBox!.top,
    _lockedRimBox!.right + 0.05,
    _lockedRimBox!.bottom + goalOffset,
  );
  
  // 重置检测状态（关键修复）
  _lastInteractionTime = -10.0;
  _lastGoalTime = -10.0;
  _ballTrack.clear();
  
  _calibrationState = CalibrationState.completed;
  
  // 输出详细的校准信息
  _log('✅ 校准完成!');
  _log('   样本数: $count');
  _log('   篮筐位置: [${_lockedRimBox!.left.toStringAsFixed(3)}, ${_lockedRimBox!.top.toStringAsFixed(3)}, ${_lockedRimBox!.right.toStringAsFixed(3)}, ${_lockedRimBox!.bottom.toStringAsFixed(3)}]');
  _log('   高线 Y: ${_highLine!.toStringAsFixed(3)}');
  _log('   进球区域: [${_goalZone!.top.toStringAsFixed(3)}, ${_goalZone!.bottom.toStringAsFixed(3)}]');
  _log('   检测状态已重置: lastInteractionTime=${_lastInteractionTime}, lastGoalTime=${_lastGoalTime}');
  
  // 验证校准结果
  _verifyCalibration();
  
  onCalibrationComplete?.call(_lockedRimBox!);
}

/// 验证校准结果
void _verifyCalibration() {
  final issues = <String>[];
  
  if (_lockedRimBox == null) {
    issues.add('篮筐位置未设置');
  } else {
    // 检查篮筐位置是否合理
    if (_lockedRimBox!.width < 0.01 || _lockedRimBox!.width > 0.5) {
      issues.add('篮筐宽度异常: ${_lockedRimBox!.width.toStringAsFixed(3)}');
    }
    if (_lockedRimBox!.height < 0.01 || _lockedRimBox!.height > 0.5) {
      issues.add('篮筐高度异常: ${_lockedRimBox!.height.toStringAsFixed(3)}');
    }
  }
  
  if (_highLine == null) {
    issues.add('高线未设置');
  }
  
  if (_goalZone == null) {
    issues.add('进球区域未设置');
  }
  
  if (issues.isNotEmpty) {
    _log('⚠️ 校准验证发现问题:');
    for (final issue in issues) {
      _log('   - $issue');
    }
  } else {
    _log('✅ 校准验证通过');
  }
}
```

#### 第一个进球检测增强

```dart
/// 处理进球检测（增强版本：特别关注第一个进球）
void _processGoalDetection(
  Detection? ball,
  Detection? rim,
  double timestamp,
  int frameIndex,
) {
  final isFirstGoal = _goalEvents.isEmpty;
  
  // 更新篮球轨迹
  if (ball != null) {
    _updateBallTrack(ball, timestamp);
    
    // 判断1: 篮球是否在篮筐上方或接触篮筐
    final ballCenter = ball.center;
    if (_highLine != null && _lockedRimBox != null) {
      if (ballCenter.dy < _highLine! || _lockedRimBox!.contains(ballCenter)) {
        final previousInteractionTime = _lastInteractionTime;
        _lastInteractionTime = timestamp;
        
        if (config.debugMode) {
          _log('🟠 篮球与篮筐交互: Y=${ballCenter.dy.toStringAsFixed(3)}, highLine=${_highLine!.toStringAsFixed(3)}, 上次交互=${previousInteractionTime.toStringAsFixed(2)}s');
        }
        
        // 第一个进球特别日志
        if (isFirstGoal && previousInteractionTime < 0) {
          _log('🎯 [第一个进球] 首次检测到篮球与篮筐交互');
        }
      }
    }
  }
  
  // 判断2: 检测是否进球
  if (ball != null && _checkGoalByZone(ball, timestamp)) {
    final goalEvent = GoalEvent(
      timestamp: timestamp,
      frameIndex: frameIndex,
      confidence: ball.confidence,
    );
    
    _goalEvents.add(goalEvent);
    _goalStreamController.add(goalEvent);
    _lastGoalTime = timestamp;
    
    // 第一个进球特别日志
    if (isFirstGoal) {
      _log('🎉🎉🎉 [第一个进球] 检测成功! 🎉🎉🎉');
      _log('   时间: ${timestamp.toStringAsFixed(2)}s');
      _log('   帧索引: $frameIndex');
      _log('   置信度: ${ball.confidence.toStringAsFixed(3)}');
      _log('   篮球位置: ${ball.center.dx.toStringAsFixed(3)}, ${ball.center.dy.toStringAsFixed(3)}');
    } else {
      _log('🏀 进球! 时间: ${timestamp.toStringAsFixed(2)}s (第${_goalEvents.length}个)');
    }
    
    // 清空轨迹
    _ballTrack.clear();
    _lastInteractionTime = -10.0;
  }
}
```

### 3. VideoAnalysisService 增强

#### 分析前验证

```dart
/// 分析视频（增强版本：添加预检查）
Future<List<GoalEvent>> analyzeVideo(
  String videoPath, {
  bool enableStreamClipping = true,
}) async {
  if (_isProcessing) {
    throw StateError('已有分析任务在运行');
  }
  
  _isProcessing = true;
  _isCancelled = false;
  
  final totalStartTime = DateTime.now();
  _log('\n🚀 ========== 开始视频分析 ==========');
  
  try {
    // 重置检测服务
    goalDetectionService.reset();
    
    // 1. 验证推理服务状态
    _log('🔍 步骤1: 验证推理服务状态...');
    await _verifyInferenceService();
    
    // 2. 加载模型（如果未加载）
    if (!inferenceService.isModelLoaded) {
      _log('📦 步骤2: 加载检测模型...');
      _emitProgress(AnalysisState.loadingModel, '加载检测模型...', 0);
      await inferenceService.loadModel();
    } else {
      _log('✅ 步骤2: 模型已加载，跳过');
    }
    
    // 3. 确保推理引擎已预热
    if (!inferenceService.isWarmedUp) {
      _log('⚠️ 推理引擎未预热，这不应该发生！');
      throw StateError('推理引擎未预热');
    }
    
    _log('✅ 步骤3: 推理引擎已预热');
    
    // 继续原有流程...
    // ...
  } catch (e) {
    _emitProgress(AnalysisState.error, '分析失败: $e', 0);
    _log('❌ 分析失败: $e');
    rethrow;
  } finally {
    _isProcessing = false;
  }
}

/// 验证推理服务状态
Future<void> _verifyInferenceService() async {
  final issues = <String>[];
  
  if (!inferenceService.isModelLoaded) {
    issues.add('模型未加载');
  }
  
  if (!inferenceService.isWarmedUp) {
    issues.add('推理引擎未预热');
  }
  
  if (issues.isNotEmpty) {
    final message = '推理服务验证失败: ${issues.join(", ")}';
    _log('❌ $message');
    throw StateError(message);
  }
  
  _log('✅ 推理服务验证通过');
  _log('   模型已加载: ${inferenceService.isModelLoaded}');
  _log('   推理引擎已预热: ${inferenceService.isWarmedUp}');
  _log('   预热耗时: ${inferenceService._warmupDuration}ms');
}
```

#### 校准阶段性能监控

```dart
/// 帧分析循环（增强版本：添加校准阶段性能监控）
await for (final frameData in _extractFramesOptimized(videoPath, tempDir, fps)) {
  if (_isCancelled) break;
  
  final originalFrameIndex = extractedFrameIndex * config.frameSkip;
  final timestamp = originalFrameIndex / fps;
  
  // 运行推理
  final inferenceStartTime = DateTime.now();
  final detections = await inferenceService.detect(
    frameData.bytes,
    frameData.width,
    frameData.height,
    confThreshold: config.confThresBall,
  );
  final inferenceElapsed = DateTime.now().difference(inferenceStartTime).inMilliseconds;
  totalInferenceTime += inferenceElapsed;
  
  processedFrames++;
  
  // 校准阶段：输出更详细的性能信息
  if (!goalDetectionService.isCalibrated) {
    if (processedFrames <= 10 || processedFrames % 5 == 0) {
      _log('📐 校准帧 $processedFrames: 推理耗时=${inferenceElapsed}ms, 检测到=${detections.length}个对象');
      
      // 输出第一帧的详细信息
      if (processedFrames == 1) {
        _log('🎯 [第一帧] 推理耗时: ${inferenceElapsed}ms');
        _log('   平均推理耗时: ${inferenceService.averageInferenceTime.toStringAsFixed(1)}ms');
        if (inferenceElapsed > inferenceService.averageInferenceTime * 1.5) {
          _log('⚠️ [第一帧] 推理耗时偏高，但这是正常的');
        }
      }
    }
  }
  
  // 构建帧检测结果
  final frameDetection = FrameDetection(
    timestamp: timestamp,
    frameIndex: originalFrameIndex,
    detections: detections,
  );
  
  // 处理检测结果
  goalDetectionService.processFrame(frameDetection);
  
  // 校准完成时输出统计
  if (goalDetectionService.isCalibrated && processedFrames == goalDetectionService.calibrationSamplesNeeded) {
    final avgCalibrationTime = totalInferenceTime / processedFrames;
    _log('📊 校准阶段统计:');
    _log('   处理帧数: $processedFrames');
    _log('   总耗时: ${totalInferenceTime}ms');
    _log('   平均每帧: ${avgCalibrationTime.toStringAsFixed(1)}ms');
    _log('   推理服务平均: ${inferenceService.averageInferenceTime.toStringAsFixed(1)}ms');
  }
  
  // 更新进度...
  extractedFrameIndex++;
}
```

## Data Models

### 推理性能数据

```dart
/// 推理性能统计
class InferenceStats {
  final int totalInferences;
  final double averageTime;
  final int minTime;
  final int maxTime;
  final bool isWarmedUp;
  
  const InferenceStats({
    required this.totalInferences,
    required this.averageTime,
    required this.minTime,
    required this.maxTime,
    required this.isWarmedUp,
  });
}
```

### 校准统计数据

```dart
/// 校准统计信息
class CalibrationStats {
  final int sampleCount;
  final double averageConfidence;
  final Rect averagePosition;
  final bool isValid;
  
  const CalibrationStats({
    required this.sampleCount,
    required this.averageConfidence,
    required this.averagePosition,
    required this.isValid,
  });
}
```

## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system-essentially, a formal statement about what the system should do. Properties serve as the bridge between human-readable specifications and machine-verifiable correctness guarantees.*

### Property 1: 预热完成保证

*For any* video analysis session, when the analysis starts, the inference engine SHALL be in a warmed-up state.

**Validates: Requirements 1.1, 1.3, 1.4**

### Property 2: 校准状态完整性

*For any* completed calibration, all critical state variables (_lockedRimBox, _highLine, _goalZone) SHALL be non-null and within valid ranges.

**Validates: Requirements 2.3, 4.3**

### Property 3: 第一帧推理性能

*For any* video analysis, the first frame inference time SHALL be within 2x of the average inference time after warmup.

**Validates: Requirements 6.3**

### Property 4: 状态重置完整性

*For any* calibration completion, all detection state variables (_lastInteractionTime, _lastGoalTime, _ballTrack) SHALL be reset to initial values.

**Validates: Requirements 3.1**

### Property 5: 第一个进球检测

*For any* video with at least one goal, if the goal occurs after calibration is complete, the goal SHALL be detected.

**Validates: Requirements 3.2, 3.3, 3.4**

### Property 6: 推理性能一致性

*For any* sequence of inferences after warmup, the variance in inference time SHALL be less than 50% of the mean.

**Validates: Requirements 6.1, 6.2, 6.4**

### Property 7: 日志完整性

*For any* first goal detection, the system SHALL output logs containing: warmup status, calibration stats, first interaction time, and goal detection details.

**Validates: Requirements 5.1, 5.2, 5.3, 5.4, 5.5**

## Error Handling

### 预热失败处理

```dart
try {
  await _warmupInference();
} catch (e) {
  _log('❌ 预热失败: $e');
  _isWarmedUp = false;
  throw StateError('推理引擎预热失败，无法继续: $e');
}
```

### 校准失败处理

```dart
if (_rimSamples.length < calibrationSamplesNeeded / 2) {
  _log('❌ 校准失败: 样本数不足 (${_rimSamples.length}/${calibrationSamplesNeeded})');
  throw StateError('校准失败：无法检测到足够的篮筐样本');
}
```

### 状态验证失败处理

```dart
if (!_verifyCalibration()) {
  _log('⚠️ 校准验证失败，但继续执行（可能影响检测准确性）');
  // 不抛出异常，允许继续，但记录警告
}
```

## Testing Strategy

### Unit Tests

1. **预热状态测试**
   - 测试 `_warmupInference()` 正确设置 `_isWarmedUp` 标志
   - 测试重复调用 `_warmupInference()` 不会重复执行
   - 测试预热失败时正确抛出异常

2. **校准验证测试**
   - 测试 `_verifyCalibration()` 检测空篮筐位置
   - 测试 `_verifyCalibration()` 检测异常尺寸
   - 测试校准完成后状态变量正确重置

3. **状态重置测试**
   - 测试 `reset()` 方法清空所有状态
   - 测试校准完成后检测状态正确初始化
   - 测试多次分析之间状态隔离

### Property-Based Tests

1. **Property 1: 预热完成保证**
   - 生成随机视频分析请求
   - 验证每次分析开始时推理引擎已预热
   - 标签: **Feature: first-goal-detection-fix, Property 1: Warmup completion guarantee**

2. **Property 2: 校准状态完整性**
   - 生成随机校准样本
   - 验证校准完成后所有关键变量非空且有效
   - 标签: **Feature: first-goal-detection-fix, Property 2: Calibration state integrity**

3. **Property 5: 第一个进球检测**
   - 生成包含进球的测试视频
   - 验证第一个进球被正确检测
   - 标签: **Feature: first-goal-detection-fix, Property 5: First goal detection**

### Integration Tests

1. **完整流程测试**
   - 加载模型 → 预热 → 分析视频 → 验证第一个进球被检测
   - 验证日志输出包含所有关键信息

2. **重复执行测试**
   - 多次执行相同视频的分析
   - 验证第一个进球检测结果一致

3. **性能回归测试**
   - 记录第一帧推理耗时
   - 对比修复前后的性能差异

### Test Configuration

- 所有property-based tests运行至少100次迭代
- 使用Dart的test包和faker包生成测试数据
- 集成测试使用真实的测试视频文件
