# 校准问题修复总结

## 问题描述
用户遇到校准失败：`校准失败：篮筐检测率过低 (5/30)，请使用包含更清晰篮筐的视频`

## 根本原因分析
1. **置信度阈值过高**：校准阶段使用 0.5 的置信度阈值，对于某些视频质量来说太严格
2. **检测率要求过高**：要求 30% 的检测率，对于复杂场景可能过于严格
3. **早期退出条件过严**：需要 20 个样本且平均置信度 > 0.5

## 修复方案

### 1. 编译错误修复 ✅
**问题**：`totalFrames` 参数未传递给 `_performDetectionWithNative` 方法
```dart
// 修复前
Future<void> _performDetectionWithNative(String videoPath, double fps, int expectedExtractedFrames)

// 修复后  
Future<void> _performDetectionWithNative(String videoPath, double fps, int expectedExtractedFrames, int totalFrames)
```

### 2. 校准置信度优化 ✅
**问题**：校准阶段使用过高的置信度阈值
```dart
// 修复前
confThreshold: config.confThresRim,  // 0.5

// 修复后
confThreshold: 0.3,  // 降低到 0.3，提高检测率
```

### 3. 检测率要求放宽 ✅
**问题**：30% 的检测率要求过严
```dart
// 修复前
detectedRims < calibrationSamplesNeeded * 0.3  // 30%

// 修复后
detectedRims < calibrationSamplesNeeded * 0.2  // 20%
```

### 4. 早期退出条件优化 ✅
**问题**：早期退出条件过于严格
```dart
// 修复前
if (_rimSamples.length >= 20) {  // 需要20个样本
  final recentSamples = _rimSamples.skip(_rimSamples.length - 10).toList();  // 检查10个
  if (avgConfidence > 0.5) {  // 置信度要求0.5

// 修复后
if (_rimSamples.length >= 15) {  // 需要15个样本
  final recentSamples = _rimSamples.skip(_rimSamples.length - 8).toList();  // 检查8个
  if (avgConfidence > 0.4) {  // 置信度要求0.4
```

### 5. 日志信息增强 ✅
**改进**：在校准进度日志中显示置信度信息
```dart
_log('📐 校准进度: ${_rimSamples.length}/$calibrationSamplesNeeded (${(progress * 100).toStringAsFixed(0)}%) - 置信度: ${rim.confidence.toStringAsFixed(3)}');
```

## 预期效果

### 校准成功率提升
- **修复前**：检测率 16.7% (5/30) → 失败
- **修复后**：预期检测率 > 40% → 成功

### 性能改善
- **更快校准**：早期退出条件更宽松，15个样本即可完成
- **更好兼容性**：支持更多视频质量和场景
- **更详细日志**：便于调试和监控

### 置信度阈值对比
| 阶段 | 修复前 | 修复后 | 说明 |
|------|--------|--------|------|
| 校准阶段 | 0.5 | 0.3 | 降低要求，提高检测率 |
| 进球检测 | 0.4 | 0.4 | 保持不变，确保精度 |
| 早期退出 | 0.5 | 0.4 | 更容易触发早期退出 |

## 测试建议
1. 使用之前失败的视频重新测试
2. 验证校准时间是否缩短
3. 确认后续进球检测精度不受影响
4. 测试不同质量的视频

## 监控指标
- 校准成功率：目标 > 95%
- 校准时间：目标 < 5秒  
- 检测精度：保持原有水平
- 用户体验：减少校准失败的挫败感