# 置信度阈值统一配置修改

## 修改目标
用户要求：
1. 校准阶段使用系统配置的篮筐置信度阈值，而不是硬编码的0.3
2. 将默认的篮筐置信度阈值从0.5改为0.3

## 修改内容

### 1. 默认配置修改 ✅

#### DetectorConfig 类 (lib/models/detection_models.dart)
```dart
// 修改前
const DetectorConfig({
  this.confThresRim = 0.5,  // 原默认值
  ...
});

// 修改后
const DetectorConfig({
  this.confThresRim = 0.3,  // 新默认值，提高校准成功率
  ...
});
```

#### 工厂方法也同步更新
```dart
// 修改前
factory DetectorConfig.withHardwareAcceleration({
  double confThresRim = 0.5,
  ...
});

// 修改后  
factory DetectorConfig.withHardwareAcceleration({
  double confThresRim = 0.3,  // 统一默认值
  ...
});
```

### 2. 设置提供者修改 ✅

#### SettingsProvider 类 (lib/providers/settings_provider.dart)
```dart
// 修改前
_config = DetectorConfig(
  confThresRim: prefs.getDouble('confThresRim') ?? 0.5,  // 原默认值
  ...
);

// 修改后
_config = DetectorConfig(
  confThresRim: prefs.getDouble('confThresRim') ?? 0.3,  // 新默认值
  ...
);
```

### 3. 校准阶段逻辑修改 ✅

#### VideoAnalysisService 类 (lib/services/video_analysis_service.dart)
```dart
// 修改前：硬编码置信度
final detections = await inferenceService.detect(
  frameData.bytes,
  frameData.width,
  frameData.height,
  confThreshold: 0.3,  // 硬编码值
);

// 修改后：使用配置值
final detections = await inferenceService.detect(
  frameData.bytes,
  frameData.width,
  frameData.height,
  confThreshold: config.confThresRim,  // 使用系统配置
);
```

### 4. 日志信息增强 ✅
```dart
// 新增日志信息，显示当前使用的置信度阈值
_log('🔧 篮筐置信度阈值: ${config.confThresRim} (使用系统配置)');
```

### 5. 示例文件同步 ✅

#### example_stream_clipping.dart
```dart
// 修改前
confThresRim: 0.5,

// 修改后
confThresRim: 0.3,  // 与新默认值保持一致
```

## 修改效果

### 配置统一性
- **修改前**：校准阶段硬编码0.3，系统默认0.5，不一致
- **修改后**：校准阶段和系统配置都使用同一个值，完全统一

### 用户体验改善
- **可配置性**：用户可以通过设置界面调整篮筐置信度，影响校准和检测
- **一致性**：校准和检测使用相同的配置逻辑，行为可预期
- **默认优化**：新用户默认获得更好的校准成功率

### 技术架构优化
- **消除硬编码**：移除了校准阶段的硬编码值
- **配置驱动**：所有置信度阈值都由配置系统管理
- **可维护性**：只需要在一个地方修改默认值

## 置信度使用逻辑

### 校准阶段
```
使用：config.confThresRim (默认0.3)
目的：收集篮筐位置样本
要求：足够的检测数量，允许一定误检
```

### 进球检测阶段
```
使用：config.confThresBall (默认0.4) 
目的：检测篮球运动和进球事件
要求：高精度，避免误检
```

## 向后兼容性

### 现有用户
- 已保存的设置会继续使用原有值
- 只有新安装的用户会使用新默认值0.3

### 重置功能
- 用户可以通过"重置为默认配置"获得新的默认值
- 或者手动调整篮筐置信度阈值

## 测试建议

1. **新用户测试**：清除应用数据，验证默认值为0.3
2. **校准测试**：使用之前失败的视频，验证校准成功率提升
3. **配置测试**：在设置界面调整篮筐置信度，验证校准阶段生效
4. **检测精度测试**：确认进球检测精度不受影响