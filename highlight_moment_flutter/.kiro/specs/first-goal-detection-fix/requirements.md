# Requirements Document

## Introduction

本需求文档旨在解决进球检测系统中"第一次检测时第一个进球总是漏检，第二次执行就正常"的问题。通过分析代码，问题的根本原因是推理引擎的初始化和预热时机不当，导致第一次真正检测时性能不稳定。

## Glossary

- **Inference_Service**: 推理服务，负责运行ONNX模型进行目标检测
- **Goal_Detection_Service**: 进球检测服务，负责分析检测结果并判定进球
- **Warmup**: 预热，指首次运行推理引擎以初始化内部状态和缓存
- **Calibration**: 校准，指收集篮筐位置样本以锁定篮筐区域的过程
- **Frame_Detection**: 帧检测，指对单个视频帧进行目标检测的过程

## Requirements

### Requirement 1: 推理引擎预热时机优化

**User Story:** 作为系统开发者，我希望推理引擎在开始真正检测之前完成预热，以确保第一帧检测就能达到稳定性能。

#### Acceptance Criteria

1. WHEN 加载ONNX模型时，THE Inference_Service SHALL 在模型加载成功后立即执行预热
2. WHEN 预热执行时，THE Inference_Service SHALL 使用与实际检测相同尺寸的虚拟图像数据
3. WHEN 预热完成后，THE Inference_Service SHALL 记录预热状态，确保不会重复预热
4. WHEN 开始视频分析时，THE Inference_Service SHALL 已经处于预热完成状态

### Requirement 2: 校准阶段检测稳定性

**User Story:** 作为用户，我希望校准阶段能够稳定检测篮筐，不会因为推理性能波动而影响校准质量。

#### Acceptance Criteria

1. WHEN 校准阶段开始时，THE Goal_Detection_Service SHALL 确保推理引擎已完成预热
2. WHEN 校准过程中检测不到篮筐时，THE Goal_Detection_Service SHALL 记录日志但继续尝试
3. WHEN 校准样本收集时，THE Goal_Detection_Service SHALL 验证样本质量（置信度阈值）
4. WHEN 校准完成时，THE Goal_Detection_Service SHALL 输出校准统计信息（样本数、平均置信度）

### Requirement 3: 第一个进球检测可靠性

**User Story:** 作为用户，我希望第一个进球能够被可靠检测到，不会因为系统初始化问题而漏检。

#### Acceptance Criteria

1. WHEN 校准完成后，THE Goal_Detection_Service SHALL 重置所有检测状态变量
2. WHEN 第一个进球出现时，THE Goal_Detection_Service SHALL 正确记录篮球与篮筐的交互时间
3. WHEN 篮球进入进球区域时，THE Goal_Detection_Service SHALL 正确判断时间窗口条件
4. WHEN 检测到进球时，THE Goal_Detection_Service SHALL 输出详细的判定日志

### Requirement 4: 状态初始化验证

**User Story:** 作为系统开发者，我希望能够验证所有关键状态变量在检测开始前都已正确初始化。

#### Acceptance Criteria

1. WHEN 视频分析开始时，THE Video_Analysis_Service SHALL 验证推理服务已加载模型
2. WHEN 视频分析开始时，THE Video_Analysis_Service SHALL 验证推理服务已完成预热
3. WHEN 校准完成时，THE Goal_Detection_Service SHALL 验证所有关键变量（_lockedRimBox, _highLine, _goalZone）已正确设置
4. WHEN 状态验证失败时，THE System SHALL 抛出明确的错误信息

### Requirement 5: 诊断日志增强

**User Story:** 作为开发者，我希望能够通过日志快速诊断第一个进球漏检的原因。

#### Acceptance Criteria

1. WHEN 推理引擎预热时，THE Inference_Service SHALL 记录预热开始、完成和耗时
2. WHEN 校准阶段时，THE Goal_Detection_Service SHALL 记录每个样本的置信度和位置
3. WHEN 检测篮球与篮筐交互时，THE Goal_Detection_Service SHALL 记录交互时间和位置信息
4. WHEN 进球判定失败时，THE Goal_Detection_Service SHALL 记录失败原因（冷却中、时间窗口不满足等）
5. WHEN 第一个进球被检测到时，THE Goal_Detection_Service SHALL 输出特殊标记日志

### Requirement 6: 性能监控

**User Story:** 作为开发者，我希望能够监控推理性能，确保第一帧和后续帧的性能一致。

#### Acceptance Criteria

1. WHEN 执行推理时，THE Inference_Service SHALL 记录每次推理的耗时
2. WHEN 校准阶段时，THE Video_Analysis_Service SHALL 统计并输出平均推理耗时
3. WHEN 检测阶段时，THE Video_Analysis_Service SHALL 对比第一帧和平均推理耗时
4. WHEN 推理耗时异常时（超过平均值2倍），THE System SHALL 输出警告日志

### Requirement 7: 回归测试支持

**User Story:** 作为测试人员，我希望能够重复测试第一个进球检测，验证修复效果。

#### Acceptance Criteria

1. WHEN 运行测试时，THE System SHALL 支持重置所有服务状态
2. WHEN 重置状态后，THE System SHALL 能够重新执行完整的检测流程
3. WHEN 测试完成时，THE System SHALL 输出第一个进球的检测结果和时间戳
4. WHEN 多次测试时，THE System SHALL 保证第一个进球检测结果的一致性
