# 需求文档：视频内存优化

## 简介

本功能旨在优化现有的 VideoAnalysisService 和 VideoClipService，解决在 18GB 内存的 Mac Pro 上处理视频时内存占用高达 80GB（大量使用 swap）的问题。通过改进帧处理循环、优化像素格式、改善内存清理机制、限制并发剪辑数量，将内存占用降低到合理范围。

## 术语表

- **System**: 视频处理系统
- **VideoAnalysisService**: 视频分析服务，负责逐帧读取和分析视频
- **VideoClipService**: 视频剪辑服务，负责导出视频片段
- **PixelBuffer**: 像素缓冲区，CVPixelBuffer 的引用
- **AVAssetReader**: 视频资源读取器
- **AVAssetExportSession**: 视频导出会话
- **autoreleasepool**: 自动释放池，用于及时释放临时对象

## 需求

### 需求 1：优化 VideoAnalysisService 帧处理

**用户故事：** 作为开发者，我希望优化视频帧处理流程，以便减少内存累积和泄漏。

#### 验收标准

1. WHEN 创建 AVAssetReaderTrackOutput 时，THE System SHALL 使用 YUV 格式（kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange）替代 BGRA 格式
2. WHEN 处理每一帧时，THE System SHALL 在 autoreleasepool 中完成所有操作
3. WHEN 处理完一帧后，THE System SHALL 确保 PixelBuffer 引用被及时释放
4. WHEN 处理超过 100 帧时，THE System SHALL 主动触发内存清理
5. WHEN 创建 AVAssetReaderTrackOutput 时，THE System SHALL 限制输出分辨率不超过 1920x1080

### 需求 2：优化 VideoClipService 并发控制

**用户故事：** 作为用户，我希望视频剪辑过程占用更少的内存，以便在内存有限的设备上稳定运行。

#### 验收标准

1. THE VideoClipService SHALL 限制最多 1 个并发剪辑任务
2. WHEN 剪辑任务完成或失败时，THE VideoClipService SHALL 立即释放 AVAssetExportSession 资源
3. WHEN 剪辑任务完成时，THE VideoClipService SHALL 清理所有临时引用
4. THE VideoClipService SHALL 在每个剪辑任务中使用 autoreleasepool

### 需求 3：修复循环引用和内存泄漏

**用户故事：** 作为开发者，我希望所有闭包和回调都正确处理引用，以便避免内存泄漏。

#### 验收标准

1. WHEN 使用闭包捕获 self 时，THE System SHALL 使用 weak self 避免循环引用
2. WHEN 使用 Timer 时，THE System SHALL 确保 Timer 被正确 invalidate
3. WHEN 使用 DispatchQueue 异步任务时，THE System SHALL 使用 weak self 避免循环引用
4. WHEN VideoAnalysisService 停止时，THE System SHALL 释放所有 AVAssetReader 和相关资源

### 需求 4：内存使用目标

**用户故事：** 作为用户，我希望在 18GB 内存的 Mac 上处理视频时总内存占用不超过 8GB，以便系统保持流畅运行。

#### 验收标准

1. WHEN 处理 1080p 视频时，THE System SHALL 将峰值内存占用控制在 4GB 以内
2. WHEN 处理 4K 视频时，THE System SHALL 将峰值内存占用控制在 8GB 以内
3. WHEN 同时进行视频分析和剪辑时，THE System SHALL 将总内存占用控制在 8GB 以内
