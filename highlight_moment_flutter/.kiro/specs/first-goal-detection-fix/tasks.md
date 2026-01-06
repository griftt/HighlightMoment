# Implementation Plan: First Goal Detection Fix

## Overview

本实施计划将系统性地修复"第一次检测时第一个进球漏检"的问题。通过分析当前代码，发现预热机制已经存在但不完善，需要增强预热状态管理、校准验证和诊断日志。

## Current Status Analysis

经过代码审查，发现：
- ✅ InferenceService 已有基础预热机制（`_warmupInference()`）
- ❌ 缺少预热状态跟踪（`_isWarmedUp`）和性能统计
- ❌ 预热只执行1次，未确保稳定性
- ❌ GoalDetectionService 校准完成后未重置检测状态
- ❌ 缺少校准结果验证
- ❌ 缺少第一个进球的特殊日志标记
- ❌ VideoAnalysisService 未验证推理引擎预热状态
- ❌ 缺少校准阶段的详细性能监控

## Tasks

- [x] 1. 增强 InferenceService 推理引擎预热和性能监控
  - 添加预热状态管理和性能统计功能
  - _Requirements: 1.1, 1.2, 1.3, 6.1, 6.2_

- [x] 1.1 添加预热状态字段和性能统计
  - 在 `InferenceService` 类中添加 `_isWarmedUp`、`_warmupDuration`、`_inferenceTimes` 字段
  - 添加 `isWarmedUp` getter 和 `averageInferenceTime` getter
  - 添加常量 `_maxInferenceHistory = 100` 限制历史记录大小
  - _Requirements: 1.3, 6.1_

- [x] 1.2 改进预热方法确保稳定性
  - 修改 `_warmupInference()` 方法，添加预热状态检查（如果已预热则跳过）
  - 执行3次预热迭代确保稳定性（当前只执行1次）
  - 记录预热耗时并设置 `_isWarmedUp = true`
  - 增强日志输出：显示每次迭代进度和总耗时
  - _Requirements: 1.1, 1.2, 5.1_

- [x] 1.3 在 detect() 方法中添加性能监控
  - 在 `detect()` 方法开始时记录时间戳
  - 在推理完成后计算耗时并调用 `_recordInferenceTime(elapsed)`
  - 实现 `_recordInferenceTime()` 方法：添加到 `_inferenceTimes` 列表，限制列表大小
  - 检测异常耗时：如果超过平均值2倍且历史记录>10，输出警告日志
  - _Requirements: 6.1, 6.2, 6.4_

- [x] 2. 增强 GoalDetectionService 校准验证和状态管理
  - 添加校准验证和状态重置功能
  - _Requirements: 2.1, 2.3, 2.4, 3.1, 4.3_

- [x] 2.1 修改校准数据结构以存储置信度
  - 创建私有类 `_RimSample` 存储 `Rect boundingBox` 和 `double confidence`
  - 将 `_rimSamples` 类型从 `List<Rect>` 改为 `List<_RimSample>`
  - 修改 `_processCalibration()` 方法，存储 `rim.boundingBox` 和 `rim.confidence`
  - _Requirements: 2.3_

- [x] 2.2 增强 _completeCalibration() 方法
  - 计算平均置信度：`sumConfidence / count`
  - 在设置 `_calibrationState = CalibrationState.completed` 之前重置检测状态：
    - `_lastInteractionTime = -10.0`
    - `_lastGoalTime = -10.0`
    - `_ballTrack.clear()`
  - 增强日志输出：添加样本数、平均置信度、检测状态重置确认
  - 调用 `_verifyCalibration()` 进行验证
  - _Requirements: 2.3, 2.4, 3.1, 5.2_

- [x] 2.3 实现 _verifyCalibration() 方法
  - 创建 `List<String> issues` 收集问题
  - 检查 `_lockedRimBox == null`，添加问题 "篮筐位置未设置"
  - 如果 `_lockedRimBox != null`，验证尺寸：
    - 宽度 < 0.01 或 > 0.5：添加问题 "篮筐宽度异常"
    - 高度 < 0.01 或 > 0.5：添加问题 "篮筐高度异常"
  - 检查 `_highLine == null` 和 `_goalZone == null`
  - 如果有问题，输出警告日志；否则输出 "✅ 校准验证通过"
  - _Requirements: 4.3_

- [x] 2.4 增强 _processGoalDetection() 方法以特别处理第一个进球
  - 在方法开始时检查 `final isFirstGoal = _goalEvents.isEmpty`
  - 在篮球与篮筐交互时，如果是第一个进球且之前未交互，输出特殊日志：
    - `_log('🎯 [第一个进球] 首次检测到篮球与篮筐交互')`
  - 在检测到进球时，如果是第一个进球，输出详细日志：
    - `_log('🎉🎉🎉 [第一个进球] 检测成功! 🎉🎉🎉')`
    - 包含时间、帧索引、置信度、位置信息
  - _Requirements: 3.2, 3.3, 3.4, 5.3, 5.5_

- [x] 3. 增强 VideoAnalysisService 分析前验证和性能监控
  - 添加推理服务状态验证和校准阶段性能监控
  - _Requirements: 4.1, 4.2, 6.3_

- [x] 3.1 实现 _verifyInferenceService() 方法
  - 创建 `List<String> issues` 收集问题
  - 检查 `!inferenceService.isModelLoaded`，添加 "模型未加载"
  - 检查 `!inferenceService.isWarmedUp`，添加 "推理引擎未预热"
  - 如果有问题，输出错误日志并抛出 `StateError`
  - 如果验证通过，输出详细日志：模型状态、预热状态、预热耗时
  - _Requirements: 4.1, 4.2_

- [x] 3.2 修改 analyzeVideo() 方法添加预检查
  - 在 "重置检测服务" 之后，添加步骤1：验证推理服务状态
  - 调用 `await _verifyInferenceService()`
  - 修改后续步骤编号（步骤2: 加载模型，步骤3: 确保预热等）
  - 在步骤3中，如果 `!inferenceService.isWarmedUp`，输出警告并抛出异常
  - _Requirements: 4.1, 4.2_

- [x] 3.3 增强帧分析循环的校准阶段监控
  - 在帧分析循环中，添加校准阶段的详细日志：
    - 如果 `!goalDetectionService.isCalibrated` 且 `(processedFrames <= 10 || processedFrames % 5 == 0)`
    - 输出：`_log('📐 校准帧 $processedFrames: 推理耗时=${inferenceElapsed}ms, 检测到=${detections.length}个对象')`
  - 为第一帧添加特殊日志：
    - 如果 `processedFrames == 1`，输出推理耗时和平均耗时对比
  - 在校准完成时（`isCalibrated && processedFrames == calibrationSamplesNeeded`）输出统计：
    - 处理帧数、总耗时、平均每帧耗时、推理服务平均耗时
  - _Requirements: 6.3, 5.2_

- [ ] 4. Checkpoint - 验证核心功能
  - 运行 `flutter analyze` 确保代码无编译错误
  - 手动测试基本流程：加载模型 → 预热 → 分析视频
  - 检查日志输出是否包含新增的诊断信息：
    - 预热状态和耗时
    - 校准验证结果
    - 第一个进球特殊标记
    - 校准阶段性能统计
  - 询问用户是否有问题或需要调整

- [ ] 5. 集成测试和文档
  - 使用真实视频测试完整流程并更新文档
  - _Requirements: 7.1, 7.2, 7.3, 7.4_

- [ ] 5.1 执行手动回归测试
  - 使用包含进球的真实视频运行分析至少3次
  - 验证第一个进球在每次测试中都被检测到
  - 收集并分析日志输出，确认：
    - 推理引擎预热完成
    - 校准验证通过
    - 第一个进球被正确标记
    - 第一帧推理耗时在合理范围内
  - _Requirements: 7.1, 7.2, 7.3, 7.4_

- [ ] 5.2 创建修复总结文档
  - 在项目根目录创建 `FIRST_GOAL_FIX_SUMMARY.md`
  - 记录问题根因：预热不完整、状态未重置、缺少验证
  - 列出所有代码修改点（3个服务文件的具体修改）
  - 记录测试结果：修复前后对比、第一个进球检测成功率
  - 提供故障排查指南：如何通过日志诊断问题
  - _Requirements: All_

- [ ] 5.3 更新 README 文档
  - 在 README.md 中添加 "已知问题修复" 章节
  - 记录第一个进球漏检问题及修复方案
  - 说明预热机制的重要性
  - 添加调试模式使用说明（如何启用详细日志）
  - _Requirements: All_

## Notes

- 所有任务按顺序执行，后续任务依赖前面的修改
- Checkpoint 任务用于阶段性验证，确保修改正确后再继续
- 所有日志输出应该在 `debugMode` 为 true 时显示
- 测试任务已简化为手动测试，因为这是 Flutter 应用，单元测试需要额外的测试框架配置
- 文档任务合并到最后阶段，确保所有修改完成后再总结
