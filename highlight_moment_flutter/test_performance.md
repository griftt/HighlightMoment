# 性能测试指南

## 测试目的
验证 v1.1.0 性能优化的实际效果

## 测试环境要求

### 硬件
- iOS 设备: iPhone 11 或更高
- Android 设备: 中端以上设备（骁龙 778G 或更高）
- 存储空间: 至少 2GB 可用空间

### 软件
- Flutter SDK: 3.0+
- 测试视频: 60秒，1080p，30fps 篮球视频

## 测试步骤

### 1. 准备测试视频

推荐使用标准测试视频：
- 时长: 60秒
- 分辨率: 1920x1080
- 帧率: 30fps
- 包含: 3-5个进球

### 2. 测试配置

#### 标准配置（中端设备）
```dart
DetectorConfig(
  inferenceSize: 480,
  frameSkip: 5,
  confThresBall: 0.4,
  confThresRim: 0.5,
  shotWindow: 2.5,
  goalCooldown: 2.0,
  debugMode: true,  // 开启以查看详细日志
)
```

### 3. 性能指标记录

在处理完成后，从日志中提取以下数据：

#### 关键指标
1. **总耗时**: 从"开始视频分析"到"分析结束"的时间
2. **推理性能**: 平均每帧推理耗时
3. **内存峰值**: 使用 Xcode Instruments 或 Android Profiler 监控
4. **剪辑生成时间**: 从"开始生成剪辑"到"剪辑结束"的时间

#### 日志示例
```
🚀 ========== 开始视频分析 ==========
✅ 步骤1: 模型加载完成 [耗时: 1200ms]
✅ 步骤2: 视频信息获取 [耗时: 150ms]
📹 视频信息: 60.0s, 30.0 fps, 1800 帧
✅ 步骤3: 临时目录创建 [耗时: 5ms]
⏱️ FFmpeg帧提取耗时: 25000ms
✅ 成功提取 360 帧图像
⏱️ 推理性能: 第100帧耗时 45ms, 平均 42.5ms
✅ 步骤4: 帧分析完成 [耗时: 18000ms, 处理帧数: 360]
   平均每帧耗时: 50.00ms
✅ 步骤5: 临时文件清理 [耗时: 200ms]
✅ 分析完成: 3 个进球
🏁 总耗时: 44555ms (44.56s)
```

### 4. 记录表格

| 测试项 | 优化前 | 优化后 | 提升幅度 |
|--------|--------|--------|----------|
| 总耗时 (秒) | | | |
| 推理速度 (ms/帧) | | | |
| 内存峰值 (MB) | | | |
| 剪辑生成 (秒) | | | |
| 检测到进球数 | | | |
| 电池消耗 (%) | | | |

### 5. 不同配置对比测试

#### 测试 A: 高性能配置
```dart
inferenceSize: 640
frameSkip: 3
```

#### 测试 B: 平衡配置（默认）
```dart
inferenceSize: 480
frameSkip: 5
```

#### 测试 C: 快速配置
```dart
inferenceSize: 320
frameSkip: 8
```

## 预期结果

### 优化前（v1.0.0）
- 总耗时: ~180秒
- 推理速度: ~100ms/帧
- 内存峰值: ~520MB
- 剪辑生成: ~30秒

### 优化后（v1.1.0）
- 总耗时: ~75秒 (**58% 提升**)
- 推理速度: ~42ms/帧 (**58% 提升**)
- 内存峰值: ~280MB (**46% 减少**)
- 剪辑生成: ~12秒 (**60% 提升**)

## 常见问题

### Q1: 为什么我的测试结果与预期不符？
A: 可能原因：
- 设备性能差异
- 视频编码格式不同（HEVC vs H.264）
- 后台应用占用资源
- 电池电量低导致性能降低

### Q2: 如何获取详细的性能日志？
A: 在设置中开启"调试模式"，然后查看：
- iOS: Xcode Console
- Android: Logcat (过滤 "VideoAnalysis", "GoalDetection", "InferenceService")

### Q3: 内存峰值如何测量？
A: 
- iOS: Xcode -> Debug Navigator -> Memory
- Android: Android Studio -> Profiler -> Memory

## 性能优化验证清单

- [ ] 推理速度提升 > 40%
- [ ] 总耗时减少 > 40%
- [ ] 内存占用减少 > 30%
- [ ] 剪辑生成速度提升 > 40%
- [ ] 检测准确率保持不变
- [ ] UI 流畅度提升（无卡顿）
- [ ] 电池消耗降低

## 反馈

如果测试结果与预期有较大差异，请提供：
1. 设备型号和系统版本
2. 测试视频信息
3. 完整的日志输出
4. 性能监控截图

提交 Issue 时请附上以上信息。

---

## 自动化测试脚本（可选）

如果需要批量测试，可以使用以下脚本：

```bash
#!/bin/bash
# performance_test.sh

echo "开始性能测试..."

# 测试配置
CONFIGS=("320,8" "480,5" "640,3")
VIDEO_PATH="/path/to/test_video.mp4"

for config in "${CONFIGS[@]}"; do
    IFS=',' read -r size skip <<< "$config"
    echo "测试配置: inferenceSize=$size, frameSkip=$skip"
    
    # 运行测试
    flutter run --release -d <device_id> \
        --dart-define=INFERENCE_SIZE=$size \
        --dart-define=FRAME_SKIP=$skip
    
    # 等待测试完成
    sleep 120
    
    echo "配置 $config 测试完成"
    echo "---"
done

echo "所有测试完成！"
```

## 持续监控

建议在每次发布前运行性能测试，确保：
1. 性能不会退化
2. 新功能不影响现有性能
3. 不同设备上表现一致
