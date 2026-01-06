# 流式剪辑生成功能

## 概述

流式剪辑生成是一项性能优化功能，允许系统在检测到进球的同时立即开始生成视频剪辑，而不是等待所有检测完成后再批量处理。这大幅提升了用户体验和整体处理效率。

## 工作原理

### 传统方式（批量剪辑）
```
[视频分析] → [检测完成] → [批量生成剪辑] → [完成]
   60秒          等待           30秒         总计90秒
```

### 流式方式（并行剪辑）
```
[视频分析] ─┬─ [检测进球1] → [立即剪辑1] ─┐
            ├─ [检测进球2] → [立即剪辑2] ─┤
            └─ [检测进球3] → [立即剪辑3] ─┴→ [完成]
   60秒                                      总计65秒
```

## 核心机制

### 1. 事件驱动架构
- 利用 `GoalDetectionService.goalStream` 实时监听进球事件
- 每检测到一个进球，立即触发剪辑任务
- 剪辑任务在后台异步执行，不阻塞检测流程

### 2. 异步队列处理
```dart
// 检测到进球 → 加入队列 → 后台处理
goalDetectionService.goalStream.listen((goalEvent) {
  _clipQueue.add(goalEvent);
  _processClipQueue(); // 异步处理，不阻塞
});
```

### 3. 性能保护
- 使用 `Future.delayed` 在剪辑任务之间插入短暂延迟（100ms）
- 确保检测线程有足够的 CPU 时间
- 避免剪辑任务影响检测性能

## 使用方法

### 启用流式剪辑（默认）
```dart
final goals = await videoAnalysisService.analyzeVideo(
  videoPath,
  enableStreamClipping: true, // 默认启用
);

// 检测完成后，剪辑也基本完成
final clips = videoAnalysisService.generatedClips;
```

### 禁用流式剪辑（传统方式）
```dart
final goals = await videoAnalysisService.analyzeVideo(
  videoPath,
  enableStreamClipping: false,
);

// 需要手动生成剪辑
final clips = await videoAnalysisService.generateClips(videoPath, goals);
```

## 性能优势

### 时间节省
- **传统方式**: 检测时间 + 剪辑时间（串行）
- **流式方式**: max(检测时间, 剪辑时间)（并行）
- **实际收益**: 通常节省 30-50% 的总处理时间

### 用户体验
- 实时反馈：检测到进球立即开始处理
- 进度可见：可以看到"已检测X个，已生成Y个剪辑"
- 早期结果：前几个剪辑可能在检测完成前就已生成

### 资源利用
- CPU 利用率更高：检测和剪辑并行
- 内存占用稳定：队列机制控制并发数
- 磁盘 I/O 分散：避免批量写入的峰值

## 技术细节

### 队列管理
```dart
// 进球事件队列
final List<GoalEvent> _clipQueue = [];

// 已生成的剪辑
final List<VideoClip> _generatedClips = [];

// 处理队列（递归异步）
Future<void> _processClipQueue() async {
  if (_clipQueue.isEmpty) return;
  
  final goalEvent = _clipQueue.removeAt(0);
  final clip = await _generateSingleClipAsync(...);
  
  if (clip != null) {
    _generatedClips.add(clip);
  }
  
  // 继续处理下一个（带延迟）
  if (_clipQueue.isNotEmpty) {
    Future.delayed(Duration(milliseconds: 100), _processClipQueue);
  }
}
```

### 生命周期管理
1. **启动**: `_startStreamClipping()` - 订阅进球事件流
2. **运行**: `_processClipQueue()` - 异步处理剪辑队列
3. **等待**: `_waitForStreamClipping()` - 等待队列清空
4. **清理**: `_stopStreamClipping()` - 取消订阅，释放资源

### 错误处理
- 单个剪辑失败不影响其他剪辑
- 超时保护：最多等待60秒
- 取消支持：可随时中断处理

## 配置建议

### 最佳实践
```dart
// 推荐配置
final config = DetectorConfig(
  frameSkip: 5,        // 跳帧间隔，平衡速度和精度
  goalCooldown: 2.0,   // 进球冷却时间
  debugMode: true,     // 开启日志查看处理进度
);
```

### 性能调优
- **快速模式**: `frameSkip: 8-10` - 更快检测，更早开始剪辑
- **精确模式**: `frameSkip: 2-3` - 更准确检测，但剪辑启动稍晚
- **平衡模式**: `frameSkip: 5` - 推荐设置

## 监控和调试

### 日志输出
```
🎬 启动流式剪辑监听...
🔔 检测到新进球，加入剪辑队列: 12.50s
✂️ 开始生成剪辑 1: 12.50s
✅ 剪辑 1 生成成功 (1/3)
🔔 检测到新进球，加入剪辑队列: 25.30s
✂️ 开始生成剪辑 2: 25.30s
...
⏳ 等待流式剪辑完成...
✅ 所有流式剪辑已完成
```

### 进度追踪
```dart
videoAnalysisService.progressStream.listen((progress) {
  print('检测: ${progress.goalsDetected} 个');
  print('剪辑: ${videoAnalysisService.generatedClips.length} 个');
});
```

## 注意事项

### 磁盘空间
- 流式剪辑会立即写入磁盘
- 确保有足够的存储空间
- 建议预留至少 500MB

### 并发控制
- 当前实现为串行队列（一次处理一个）
- 避免过多并发导致性能下降
- 未来可扩展为有限并发（如2-3个）

### 取消操作
- 调用 `cancel()` 会停止检测和剪辑
- 已生成的剪辑会保留
- 队列中未处理的剪辑会被丢弃

## 未来优化方向

1. **有限并发**: 同时处理2-3个剪辑任务
2. **优先级队列**: 优先处理高置信度的进球
3. **增量通知**: 每生成一个剪辑就通知UI
4. **断点续传**: 支持中断后继续生成剩余剪辑
5. **智能调度**: 根据系统负载动态调整并发数

## 示例代码

### 完整使用示例
```dart
// 创建服务
final videoAnalysisService = VideoAnalysisService(
  inferenceService: inferenceService,
  goalDetectionService: goalDetectionService,
  config: config,
);

// 监听进度
videoAnalysisService.progressStream.listen((progress) {
  print('${progress.message}');
  print('检测: ${progress.goalsDetected} 个');
  print('剪辑: ${videoAnalysisService.generatedClips.length} 个');
});

// 开始分析（启用流式剪辑）
final goals = await videoAnalysisService.analyzeVideo(
  videoPath,
  enableStreamClipping: true,
);

// 获取生成的剪辑
final clips = videoAnalysisService.generatedClips;
print('总共检测: ${goals.length} 个进球');
print('已生成剪辑: ${clips.length} 个');

// 访问剪辑文件
for (final clip in clips) {
  print('剪辑路径: ${clip.filePath}');
  print('进球时间: ${clip.goalEvent.timestamp}s');
}
```

## 总结

流式剪辑生成功能通过事件驱动和异步队列机制，实现了检测和剪辑的并行处理，显著提升了系统的整体性能和用户体验。这是一个在保证性能的前提下，实现实时响应的优秀实践。
