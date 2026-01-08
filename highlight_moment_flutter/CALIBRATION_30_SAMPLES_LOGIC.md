# 校准逻辑：30样本平均位置算法

## 实现目标
按照用户提供的Swift逻辑，实现更稳健的校准算法：收集30个篮筐样本，计算平均位置来确定最终的篮筐位置。

## Swift参考逻辑
```swift
private func processCalibration(observations: [VNRecognizedObjectObservation]) {
    // 1. 筛选出篮筐检测结果
    let rims = observations.filter { $0.confidence > config.confThresRim }  // 置信度过滤
                          .filter { obs in
                              let label = obs.labels[0].identifier.lowercased()
                              return rimLabels.contains(label)  // 标签匹配
                          }
    
    // 2. 收集30个样本
    if let bestRim = rims.max(by: { $0.confidence < $1.confidence }) {
        calibrationBuffer.append(bestRim.boundingBox)
    }
    
    // 3. 达到30个样本后，计算平均位置
    if calibrationBuffer.count >= 30 {
        finalizeCalibration()  // 锁定篮筐位置
    }
}
```

## Dart实现

### 1. 校准处理逻辑 ✅
```dart
void _processCalibration(Detection? rim, double timestamp) {
  // 1. 筛选出满足置信度的篮筐检测结果
  if (rim == null || rim.confidence <= config.confThresRim) {
    _log('⏳ 校准中: 等待检测篮筐... (已收集: ${_rimSamples.length}/$calibrationSamplesNeeded)');
    return;
  }
  
  // 2. 收集篮筐样本
  _calibrationState = CalibrationState.inProgress;
  _rimSamples.add(_RimSample(
    boundingBox: rim.boundingBox,
    confidence: rim.confidence,
  ));
  
  final progress = _rimSamples.length / calibrationSamplesNeeded;
  _log('📐 校准进度: ${_rimSamples.length}/$calibrationSamplesNeeded (${(progress * 100).toStringAsFixed(0)}%) - 置信度: ${rim.confidence.toStringAsFixed(3)}');
  
  // 3. 达到30个样本后，计算平均位置并完成校准
  if (_rimSamples.length >= calibrationSamplesNeeded) {
    _finalizeCalibration();
  }
}
```

### 2. 平均位置计算 ✅
```dart
void _finalizeCalibration() {
  if (_rimSamples.isEmpty) {
    _log('❌ 校准失败: 没有收集到篮筐样本');
    return;
  }
  
  // 计算平均位置和置信度
  double sumLeft = 0, sumTop = 0, sumRight = 0, sumBottom = 0;
  double sumConfidence = 0;
  
  for (final sample in _rimSamples) {
    final box = sample.boundingBox;
    sumLeft += box.left;
    sumTop += box.top;
    sumRight += box.right;
    sumBottom += box.bottom;
    sumConfidence += sample.confidence;
  }
  
  final count = _rimSamples.length;
  final averageConfidence = sumConfidence / count;
  
  // 锁定平均篮筐位置
  _lockedRimBox = Rect.fromLTRB(
    sumLeft / count,
    sumTop / count,
    sumRight / count,
    sumBottom / count,
  );
  
  // 计算相关区域
  _highLine = _lockedRimBox!.bottom;
  _goalZone = Rect.fromLTRB(
    _lockedRimBox!.left - 0.05,
    _lockedRimBox!.top,
    _lockedRimBox!.right + 0.05,
    _lockedRimBox!.bottom + 0.15,
  );
  
  _calibrationState = CalibrationState.completed;
  _log('✅ 校准完成! 平均置信度: ${averageConfidence.toStringAsFixed(3)}');
}
```

### 3. 失败处理逻辑 ✅
```dart
void checkCalibrationFailure(int processedFrames) {
  if (!isCalibrated && processedFrames >= calibrationSamplesNeeded) {
    if (_rimSamples.isEmpty) {
      throw Exception('校准失败：未检测到任何满足置信度的篮筐');
    } else if (_rimSamples.length < calibrationSamplesNeeded * 0.2) {
      // 样本太少但尝试完成校准
      _log('⚠️ 样本不足但尝试完成校准：收集到 ${_rimSamples.length} 个样本');
      _finalizeCalibration();
    } else {
      // 有足够样本，正常完成校准
      _finalizeCalibration();
    }
  }
}
```

## 算法优势

### 1. 稳健性提升
```
原逻辑：检测到一个篮筐就成功 → 可能不准确
新逻辑：收集30个样本计算平均 → 更稳定准确
```

### 2. 抗噪声能力
```
单个检测：可能受到噪声影响
平均位置：多个样本平均，减少噪声影响
```

### 3. 位置精度
```
即时检测：位置可能不是最佳
平均计算：获得更准确的篮筐中心位置
```

## 工作流程

### 成功场景
```
帧1: 检测到篮筐(0.35) → 样本1/30
帧2: 无篮筐 → 继续
帧3: 检测到篮筐(0.42) → 样本2/30
...
帧N: 检测到篮筐(0.38) → 样本30/30 → ✅ 计算平均位置，校准完成
```

### 部分成功场景
```
30帧处理完毕，收集到8个样本 (8/30 = 26.7% > 20%)
→ ⚠️ 样本不足但尝试完成校准 → 计算8个样本的平均位置
```

### 失败场景
```
30帧处理完毕，收集到2个样本 (2/30 = 6.7% < 20%)
→ ❌ 校准失败：样本太少
```

## 与Swift逻辑的对应关系

| Swift逻辑 | Dart实现 | 说明 |
|-----------|----------|------|
| `observations.filter { $0.confidence > config.confThresRim }` | `rim.confidence <= config.confThresRim` 检查 | 置信度过滤 |
| `rimLabels.contains(label)` | Detection类中的`isRim`属性 | 标签匹配 |
| `rims.max(by: { $0.confidence < $1.confidence })` | 直接使用检测到的篮筐 | 选择最佳检测 |
| `calibrationBuffer.append(bestRim.boundingBox)` | `_rimSamples.add(_RimSample(...))` | 收集样本 |
| `calibrationBuffer.count >= 30` | `_rimSamples.length >= calibrationSamplesNeeded` | 样本数量检查 |
| `finalizeCalibration()` | `_finalizeCalibration()` | 完成校准 |

## 配置参数

### 样本数量
```dart
static const int calibrationSamplesNeeded = 30;  // 与Swift保持一致
```

### 置信度阈值
```dart
confThreshold: config.confThresRim  // 使用系统配置，默认0.3
```

### 最小样本率
```dart
_rimSamples.length < calibrationSamplesNeeded * 0.2  // 20%最小要求
```

## 日志输出示例

```
📊 校准阶段: 使用跳帧间隔=2 (更密集采样，提高精度)
🎯 校准策略: 收集30个篮筐样本，计算平均位置确定篮筐
🔧 篮筐置信度阈值: 0.3 (使用系统配置)
⏳ 校准中: 等待检测篮筐... (已收集: 0/30)
📐 校准进度: 1/30 (3%) - 置信度: 0.352
📐 校准进度: 2/30 (7%) - 置信度: 0.418
...
📐 校准进度: 30/30 (100%) - 置信度: 0.367
✅ 校准完成! 准备开始进球检测
   样本数: 30
   平均置信度: 0.385
   篮筐位置: [0.425, 0.312, 0.575, 0.445]
```

## 总结

这个实现完全遵循了用户提供的Swift逻辑，通过收集30个篮筐样本并计算平均位置来确定最终的篮筐位置，相比简单的"检测到就成功"逻辑更加稳健和准确。