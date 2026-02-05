# 设计文档：视频内存优化

## 概述

本设计实现了一个全面的视频内存优化系统，通过实时内存监控、动态降级策略和资源生命周期管理，将视频处理的内存占用从 80GB 降低到 8GB 以内。系统采用分层架构，包括内存监控层、策略控制层和资源管理层，确保在内存受限环境下的稳定运行。

核心设计原则：
1. **主动监控**：实时监控内存压力，提前采取措施
2. **渐进降级**：根据内存压力级别逐步降低资源消耗
3. **快速恢复**：内存压力缓解后自动恢复正常功能
4. **零泄漏**：严格的资源生命周期管理，确保及时释放
5. **可配置**：支持根据硬件环境调整优化参数

## 架构

系统采用三层架构设计：

```mermaid
graph TB
    subgraph "应用层"
        VA[VideoAnalysisService]
        VC[VideoClipService]
    end
    
    subgraph "策略控制层"
        MM[MemoryMonitor]
        DS[DegradationStrategy]
        RC[ResourceCoordinator]
    end
    
    subgraph "资源管理层"
        FP[FrameProcessor]
        AR[AssetReader]
        ES[ExportSession]
        MB[MemoryBuffer]
    end
    
    VA --> MM
    VC --> MM
    MM --> DS
    DS --> RC
    RC --> FP
    RC --> AR
    RC --> ES
    FP --> MB
    AR --> MB
    ES --> MB
```

### 层次职责

**应用层**：
- VideoAnalysisService：视频分析主服务，协调帧处理流程
- VideoClipService：视频剪辑服务，管理导出任务队列

**策略控制层**：
- MemoryMonitor：监控系统内存状态，触发压力事件
- DegradationStrategy：根据内存压力级别决定降级措施
- ResourceCoordinator：协调各资源管理器的行为

**资源管理层**：
- FrameProcessor：处理单个视频帧，管理像素缓冲区
- AssetReader：读取视频流，控制缓冲区大小
- ExportSession：管理导出会话，控制并发数量
- MemoryBuffer：统一的内存缓冲区管理

## 组件和接口

### 1. MemoryMonitor（内存监控器）

负责实时监控系统内存状态并触发压力事件。

```swift
enum MemoryPressureLevel {
    case normal      // 内存使用 < 60%
    case warning     // 内存使用 60% - 80%
    case critical    // 内存使用 > 80%
}

protocol MemoryMonitorDelegate: AnyObject {
    func memoryMonitor(_ monitor: MemoryMonitor, 
                      didChangeLevel level: MemoryPressureLevel)
}

class MemoryMonitor {
    // 配置
    var warningThreshold: Double = 0.6    // 60%
    var criticalThreshold: Double = 0.8   // 80%
    var checkInterval: TimeInterval = 1.0  // 1秒
    
    // 状态
    private(set) var currentLevel: MemoryPressureLevel = .normal
    private(set) var currentMemoryUsage: UInt64 = 0
    private(set) var totalMemory: UInt64 = 0
    
    // 代理
    weak var delegate: MemoryMonitorDelegate?
    
    // 方法
    func startMonitoring()
    func stopMonitoring()
    func getCurrentMemoryInfo() -> (used: UInt64, total: UInt64, percentage: Double)
    func forceCheck()
}
```

**实现细节**：
- 使用 `mach_task_basic_info` 获取当前进程内存使用
- 使用 `NSProcessInfo.physicalMemory` 获取系统总内存
- 使用 Timer 定期检查内存状态
- 监听系统内存警告通知 `UIApplication.didReceiveMemoryWarningNotification`
- 使用防抖机制避免频繁触发级别变化（连续 5 秒保持同一级别才触发）

### 2. DegradationStrategy（降级策略）

根据内存压力级别决定系统行为调整。

```swift
struct DegradationConfig {
    // 帧跳过率倍数
    var warningFrameSkipMultiplier: Int = 2   // Warning 时跳帧率 x2
    var criticalFrameSkipMultiplier: Int = 4  // Critical 时跳帧率 x4
    
    // 分辨率缩放比例
    var warningResolutionScale: Double = 0.75  // Warning 时分辨率 75%
    var criticalResolutionScale: Double = 0.5  // Critical 时分辨率 50%
    
    // 并发任务限制
    var normalMaxConcurrentClips: Int = 2
    var warningMaxConcurrentClips: Int = 1
    var criticalMaxConcurrentClips: Int = 0
}

class DegradationStrategy {
    let config: DegradationConfig
    private(set) var currentLevel: MemoryPressureLevel = .normal
    
    // 获取当前帧跳过倍数
    func getFrameSkipMultiplier() -> Int
    
    // 获取当前分辨率缩放比例
    func getResolutionScale() -> Double
    
    // 获取当前最大并发剪辑数
    func getMaxConcurrentClips() -> Int
    
    // 更新压力级别
    func updatePressureLevel(_ level: MemoryPressureLevel)
    
    // 判断是否应该暂停新任务
    func shouldPauseNewTasks() -> Bool
}
```

### 3. ResourceCoordinator（资源协调器）

协调各资源管理器，统一应用降级策略。

```swift
protocol ResourceCoordinatorDelegate: AnyObject {
    func resourceCoordinator(_ coordinator: ResourceCoordinator,
                           didApplyStrategy strategy: String)
}

class ResourceCoordinator {
    let strategy: DegradationStrategy
    weak var delegate: ResourceCoordinatorDelegate?
    
    // 注册的资源管理器
    private var frameProcessors: [WeakRef<FrameProcessor>] = []
    private var assetReaders: [WeakRef<AssetReader>] = []
    private var exportSessions: [WeakRef<ExportSession>] = []
    
    // 注册资源
    func register(_ processor: FrameProcessor)
    func register(_ reader: AssetReader)
    func register(_ session: ExportSession)
    
    // 应用策略到所有资源
    func applyCurrentStrategy()
    
    // 清理已释放的资源引用
    func cleanupReleasedResources()
}
```

### 4. FrameProcessor（帧处理器）

优化的视频帧处理器，支持动态跳帧和内存清理。

```swift
class FrameProcessor {
    // 配置
    var baseFrameSkip: Int = 1
    private(set) var currentFrameSkip: Int = 1
    
    // 统计
    private var processedFrameCount: Int = 0
    private var skippedFrameCount: Int = 0
    
    // 处理单帧（在 autoreleasepool 中调用）
    func processFrame(_ pixelBuffer: CVPixelBuffer,
                     timestamp: Double,
                     orientation: CGImagePropertyOrientation,
                     inferenceService: InferenceService) -> [VNRecognizedObjectObservation]
    
    // 判断是否应该跳过当前帧
    func shouldSkipFrame(index: Int, isCalibrated: Bool) -> Bool
    
    // 更新跳帧倍数
    func updateFrameSkipMultiplier(_ multiplier: Int)
    
    // 主动触发内存清理（每 1000 帧调用）
    func triggerMemoryCleanup()
    
    // 获取统计信息
    func getStatistics() -> (processed: Int, skipped: Int)
}
```

**实现细节**：
- 所有帧处理都在 `autoreleasepool` 中完成
- 处理完成后立即释放 `CVPixelBuffer` 引用
- 每 1000 帧主动调用 `malloc_zone_pressure_relief` 触发内存清理
- 支持动态调整跳帧率

### 5. AssetReader（资源读取器）

优化的视频读取器，支持动态分辨率调整。

```swift
class AssetReader {
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    
    // 配置
    private(set) var resolutionScale: Double = 1.0
    private var useOptimalPixelFormat: Bool = true
    
    // 创建读取器
    func createReader(for asset: AVAsset,
                     track: AVAssetTrack,
                     resolutionScale: Double) throws -> AVAssetReader
    
    // 获取优化的输出设置
    func getOptimizedOutputSettings(for track: AVAssetTrack,
                                   scale: Double) -> [String: Any]
    
    // 读取下一帧
    func copyNextSampleBuffer() -> CMSampleBuffer?
    
    // 更新分辨率缩放
    func updateResolutionScale(_ scale: Double)
    
    // 释放资源
    func cleanup()
}
```

**实现细节**：
- 使用 `kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange` 格式（内存占用最小）
- 根据 `resolutionScale` 动态调整输出分辨率
- 避免预加载，只读取当前需要的帧
- 读取完成后立即调用 `cleanup()` 释放资源

### 6. ExportSession（导出会话管理器）

优化的导出会话管理，支持并发控制和资源清理。

```swift
class ExportSession {
    private var session: AVAssetExportSession?
    private var progressTimer: Timer?
    
    // 状态
    private(set) var isExporting: Bool = false
    private(set) var progress: Float = 0.0
    
    // 创建导出会话
    func createSession(for asset: AVAsset,
                      timeRange: CMTimeRange,
                      outputURL: URL) throws -> AVAssetExportSession
    
    // 开始导出
    func startExport(completion: @escaping (Result<URL, Error>) -> Void)
    
    // 取消导出
    func cancelExport()
    
    // 清理资源
    func cleanup()
}

class ExportSessionPool {
    private var activeSessions: [ExportSession] = []
    private var pendingTasks: [(asset: AVAsset, timeRange: CMTimeRange, 
                                outputURL: URL, completion: (Result<URL, Error>) -> Void)] = []
    
    // 配置
    private(set) var maxConcurrentSessions: Int = 2
    
    // 提交导出任务
    func submitExportTask(asset: AVAsset,
                         timeRange: CMTimeRange,
                         outputURL: URL,
                         completion: @escaping (Result<URL, Error>) -> Void)
    
    // 更新最大并发数
    func updateMaxConcurrentSessions(_ max: Int)
    
    // 处理待处理任务
    private func processNextPendingTask()
    
    // 清理完成的会话
    private func cleanupCompletedSession(_ session: ExportSession)
}
```

### 7. MemoryOptimizedVideoAnalysisService

优化后的视频分析服务，集成内存监控和降级策略。

```swift
class MemoryOptimizedVideoAnalysisService: VideoAnalysisService {
    // 内存优化组件
    private let memoryMonitor: MemoryMonitor
    private let degradationStrategy: DegradationStrategy
    private let resourceCoordinator: ResourceCoordinator
    private let frameProcessor: FrameProcessor
    private let assetReader: AssetReader
    
    // 配置
    var enableMemoryOptimization: Bool = true
    
    // 重写分析循环
    override func runAnalysisLoop(videoURL: URL)
    
    // 内存监控回调
    private func handleMemoryPressureChange(_ level: MemoryPressureLevel)
}
```

### 8. MemoryOptimizedVideoClipService

优化后的视频剪辑服务，使用导出会话池。

```swift
class MemoryOptimizedVideoClipService: VideoClipService {
    private let exportSessionPool: ExportSessionPool
    private let memoryMonitor: MemoryMonitor
    
    // 配置
    var enableMemoryOptimization: Bool = true
    
    // 重写导出方法
    override func exportClip(from sourceURL: URL,
                           at timestamp: Double,
                           index: Int,
                           progress: @escaping (Double) -> Void,
                           completion: @escaping (URL?, String?) -> Void)
    
    // 内存监控回调
    private func handleMemoryPressureChange(_ level: MemoryPressureLevel)
}
```

## 数据模型

### MemoryInfo

```swift
struct MemoryInfo {
    let usedMemory: UInt64        // 已使用内存（字节）
    let totalMemory: UInt64       // 总内存（字节）
    let percentage: Double        // 使用百分比 (0.0 - 1.0)
    let timestamp: Date           // 采样时间
    
    var usedMemoryMB: Double {
        return Double(usedMemory) / 1024.0 / 1024.0
    }
    
    var totalMemoryMB: Double {
        return Double(totalMemory) / 1024.0 / 1024.0
    }
}
```

### MemoryPressureEvent

```swift
struct MemoryPressureEvent {
    let previousLevel: MemoryPressureLevel
    let currentLevel: MemoryPressureLevel
    let memoryInfo: MemoryInfo
    let timestamp: Date
    let reason: String  // "threshold_exceeded", "system_warning", "manual_trigger"
}
```

### PerformanceMetrics

```swift
struct PerformanceMetrics {
    // 内存统计
    var peakMemoryUsage: UInt64 = 0
    var averageMemoryUsage: UInt64 = 0
    var memoryPressureEvents: [MemoryPressureEvent] = []
    
    // 帧处理统计
    var totalFramesProcessed: Int = 0
    var totalFramesSkipped: Int = 0
    var averageFrameProcessingTime: TimeInterval = 0
    
    // 降级统计
    var degradationCount: Int = 0
    var totalDegradationDuration: TimeInterval = 0
    
    // 剪辑统计
    var totalClipsExported: Int = 0
    var failedClipsCount: Int = 0
    var averageExportTime: TimeInterval = 0
    
    // 生成报告
    func generateReport() -> String
}
```

## 正确性属性

*正确性属性是关于系统应该如何行为的形式化陈述，这些属性可以通过基于属性的测试来验证，确保系统在各种输入下都能正确运行。*


### 属性 1：内存压力阈值触发

*对于任何* 配置的内存阈值和内存使用率，当内存使用率超过对应阈值时，系统应该触发相应级别的内存压力事件。

**验证：需求 1.2, 1.3**

### 属性 2：监听器通知完整性

*对于任何* 注册的监听器集合，当内存压力级别变化时，所有监听器都应该收到通知。

**验证：需求 1.4**

### 属性 3：帧跳过率动态调整

*对于任何* 基础帧跳过率和内存压力级别，当前帧跳过率应该等于基础跳过率乘以该压力级别对应的倍数。

**验证：需求 2.3, 2.4**

### 属性 4：分辨率动态缩放

*对于任何* 原始分辨率和内存压力级别，输出分辨率应该等于原始分辨率乘以该压力级别对应的缩放比例。

**验证：需求 3.3, 3.4**

### 属性 5：并发任务限制

*对于任何* 内存压力级别，活跃的并发剪辑任务数量不应该超过该压力级别对应的最大并发数。

**验证：需求 4.1, 4.2, 4.3**

### 属性 6：降级策略一致性

*对于任何* 内存压力级别变化，降级策略应该记录日志，并且所有相关组件的配置应该与该压力级别的策略一致。

**验证：需求 5.1, 5.2, 5.5**

### 属性 7：状态恢复正确性

*对于任何* 从高压力级别到低压力级别的转换，系统应该恢复相应的功能，并且恢复后的配置应该与目标压力级别的策略一致。

**验证：需求 5.3, 5.4**

### 属性 8：内存占用上限保证

*对于任何* 接近内存目标上限的情况，系统应该主动触发内存清理，确保内存占用不超过目标上限。

**验证：需求 6.5**

### 属性 9：事件日志完整性

*对于任何* 系统事件（内存压力变化、任务完成、降级触发），系统应该记录包含时间戳和详细信息的日志条目。

**验证：需求 8.1, 8.2, 8.3, 8.6**

### 属性 10：配置参数有效性

*对于任何* 有效的配置参数，系统应该正确应用该配置，并且系统行为应该反映该配置的值。

**验证：需求 9.1, 9.2, 9.3, 9.4, 9.5**

### 属性 11：无效配置降级

*对于任何* 无效的配置参数，系统应该使用默认值，记录警告日志，并且系统应该能够正常运行。

**验证：需求 9.6**

### 属性 12：接口向后兼容

*对于任何* 现有的公共接口调用，优化后的系统应该提供相同的接口签名和行为（在内存充足时）。

**验证：需求 10.1, 10.2, 10.3**

## 错误处理

### 内存监控错误

1. **无法获取内存信息**：
   - 记录错误日志
   - 使用上一次有效的内存信息
   - 如果连续失败超过 10 次，触发 Critical 级别事件

2. **监听器回调异常**：
   - 捕获异常并记录日志
   - 继续通知其他监听器
   - 不影响内存监控主流程

### 资源创建错误

1. **AssetReader 创建失败**：
   - 记录详细错误信息
   - 尝试降低分辨率重试（最多 3 次）
   - 如果仍然失败，通知用户并终止任务

2. **ExportSession 创建失败**：
   - 记录详细错误信息
   - 将任务放回待处理队列
   - 等待内存压力降低后重试

### 降级策略错误

1. **策略应用失败**：
   - 记录错误日志
   - 尝试应用更激进的降级策略
   - 如果仍然失败，暂停所有任务并通知用户

2. **状态恢复失败**：
   - 记录错误日志
   - 保持当前降级状态
   - 等待下一次压力变化时重试

### 资源清理错误

1. **资源释放失败**：
   - 记录警告日志
   - 标记资源为"待清理"
   - 在下一次内存清理周期重试

2. **临时文件删除失败**：
   - 记录警告日志
   - 将文件路径加入清理队列
   - 在应用退出时尝试清理

## 测试策略

### 单元测试

单元测试专注于验证特定示例、边界条件和错误处理：

1. **MemoryMonitor 测试**：
   - 测试初始化和启动监控（需求 1.1）
   - 测试定时检查机制（需求 1.5）
   - 测试系统内存警告响应（需求 1.6）

2. **FrameProcessor 测试**：
   - 测试 1000 帧后触发内存清理（需求 2.6）

3. **AssetReader 测试**：
   - 测试使用正确的像素格式（需求 3.1）

4. **VideoClipService 测试**：
   - 测试使用 Passthrough 预设（需求 4.5）
   - 测试任务恢复机制（需求 4.6）
   - 测试取消任务时清理临时文件（需求 7.2）

5. **DegradationStrategy 测试**：
   - 测试各压力级别的策略应用（需求 5.1, 5.2）
   - 测试状态转换（需求 5.3, 5.4）
   - 测试防抖机制（需求 5.6）

6. **性能测试**：
   - 测试 1080p 视频内存占用（需求 6.1）
   - 测试 4K 视频内存占用（需求 6.2）
   - 测试同时分析和剪辑的内存占用（需求 6.3）
   - 测试 swap 使用情况（需求 6.6）

7. **日志测试**：
   - 测试内存超标时记录堆栈（需求 8.4）
   - 测试定时输出摘要（需求 8.5）

8. **兼容性测试**：
   - 测试接口签名一致性（需求 10.1, 10.2）
   - 测试内存充足时的性能（需求 10.3）
   - 测试禁用优化功能（需求 10.4, 10.5）
   - 测试启用优化时的通知（需求 10.6）

### 基于属性的测试

基于属性的测试验证通用属性在各种输入下都成立，每个测试至少运行 100 次迭代：

1. **属性测试 1：内存压力阈值触发**
   - 生成随机的内存使用率和阈值配置
   - 验证触发的压力级别是否正确
   - **特性：video-memory-optimization，属性 1：内存压力阈值触发**

2. **属性测试 2：监听器通知完整性**
   - 生成随机数量的监听器
   - 触发压力级别变化
   - 验证所有监听器都收到通知
   - **特性：video-memory-optimization，属性 2：监听器通知完整性**

3. **属性测试 3：帧跳过率动态调整**
   - 生成随机的基础跳帧率和压力级别
   - 验证当前跳帧率是否正确计算
   - **特性：video-memory-optimization，属性 3：帧跳过率动态调整**

4. **属性测试 4：分辨率动态缩放**
   - 生成随机的原始分辨率和压力级别
   - 验证输出分辨率是否正确缩放
   - **特性：video-memory-optimization，属性 4：分辨率动态缩放**

5. **属性测试 5：并发任务限制**
   - 生成随机数量的任务和压力级别
   - 验证活跃任务数不超过限制
   - **特性：video-memory-optimization，属性 5：并发任务限制**

6. **属性测试 6：降级策略一致性**
   - 生成随机的压力级别变化
   - 验证日志记录和组件配置一致性
   - **特性：video-memory-optimization，属性 6：降级策略一致性**

7. **属性测试 7：状态恢复正确性**
   - 生成随机的压力级别降低序列
   - 验证功能恢复和配置一致性
   - **特性：video-memory-optimization，属性 7：状态恢复正确性**

8. **属性测试 8：内存占用上限保证**
   - 生成随机的内存占用情况
   - 验证接近上限时触发清理
   - **特性：video-memory-optimization，属性 8：内存占用上限保证**

9. **属性测试 9：事件日志完整性**
   - 生成随机的系统事件
   - 验证所有事件都有对应的日志条目
   - **特性：video-memory-optimization，属性 9：事件日志完整性**

10. **属性测试 10：配置参数有效性**
    - 生成随机的有效配置参数
    - 验证系统行为反映配置值
    - **特性：video-memory-optimization，属性 10：配置参数有效性**

11. **属性测试 11：无效配置降级**
    - 生成随机的无效配置参数
    - 验证使用默认值、记录警告、正常运行
    - **特性：video-memory-optimization，属性 11：无效配置降级**

12. **属性测试 12：接口向后兼容**
    - 生成随机的接口调用参数
    - 验证优化前后行为一致（在内存充足时）
    - **特性：video-memory-optimization，属性 12：接口向后兼容**

### 测试工具和框架

- **单元测试框架**：XCTest（Swift 标准测试框架）
- **基于属性的测试库**：SwiftCheck（Swift 的 QuickCheck 实现）
- **内存监控工具**：Instruments（Xcode 自带的性能分析工具）
- **模拟框架**：自定义 Mock 对象（用于模拟内存状态和系统通知）

### 测试配置

- 每个属性测试运行 100 次迭代（最小值）
- 性能测试使用真实视频文件（1080p 和 4K）
- 内存监控测试使用模拟的内存信息
- 所有测试都应该在 CI/CD 流程中自动运行

## 实现注意事项

### 内存监控实现

1. **使用 mach API 获取内存信息**：
   ```swift
   var info = mach_task_basic_info()
   var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size)/4
   let result = withUnsafeMutablePointer(to: &info) {
       $0.withMemoryRebound(to: integer_t.self, capacity: 1) {
           task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
       }
   }
   ```

2. **监听系统内存警告**：
   ```swift
   NotificationCenter.default.addObserver(
       self,
       selector: #selector(handleMemoryWarning),
       name: UIApplication.didReceiveMemoryWarningNotification,
       object: nil
   )
   ```

### 资源清理实现

1. **使用 autoreleasepool 包装帧处理**：
   ```swift
   autoreleasepool {
       guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
       // 处理帧
       let observations = inferenceService.performInference(pixelBuffer: pixelBuffer, ...)
       // 处理完成后，pixelBuffer 会自动释放
   }
   ```

2. **主动触发内存清理**：
   ```swift
   if processedFrameCount % 1000 == 0 {
       malloc_zone_pressure_relief(nil, 0)
   }
   ```

### 分辨率缩放实现

1. **动态调整输出设置**：
   ```swift
   let scale = resourceCoordinator.strategy.getResolutionScale()
   let scaledWidth = Int(Double(track.naturalSize.width) * scale)
   let scaledHeight = Int(Double(track.naturalSize.height) * scale)
   
   let outputSettings: [String: Any] = [
       kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
       kCVPixelBufferWidthKey as String: scaledWidth,
       kCVPixelBufferHeightKey as String: scaledHeight
   ]
   ```

### 并发控制实现

1. **使用信号量控制并发数**：
   ```swift
   class ExportSessionPool {
       private let semaphore: DispatchSemaphore
       
       func updateMaxConcurrentSessions(_ max: Int) {
           // 调整信号量
           let diff = max - currentMax
           if diff > 0 {
               for _ in 0..<diff {
                   semaphore.signal()
               }
           }
           currentMax = max
       }
   }
   ```

## 性能考虑

### 内存优化效果预估

基于设计的优化措施，预期内存占用降低效果：

1. **使用 YUV 格式替代 BGRA**：内存占用减少约 33%
2. **动态分辨率缩放**：
   - Warning 级别（75%）：内存占用减少约 44%
   - Critical 级别（50%）：内存占用减少约 75%
3. **增加跳帧率**：减少同时处理的帧数，内存占用减少 50-75%
4. **限制并发剪辑**：减少同时加载的视频资源，内存占用减少 50%
5. **及时资源清理**：避免内存累积，减少峰值内存占用 20-30%

综合效果：在 Critical 级别下，预期内存占用可降低至原来的 10-15%，即从 80GB 降至 8-12GB。

### CPU 开销

内存监控和策略调整会增加少量 CPU 开销：

- 内存监控：每秒一次检查，CPU 开销 < 0.1%
- 策略应用：仅在压力级别变化时执行，CPU 开销可忽略
- 日志记录：异步执行，CPU 开销 < 0.5%

总体 CPU 开销增加 < 1%，对视频处理性能影响可忽略。

### 质量影响

在降级模式下，视频分析质量可能受到影响：

- **分辨率降低**：可能影响小目标检测准确率（预计下降 5-10%）
- **跳帧增加**：可能遗漏短暂事件（预计遗漏率增加 5-15%）

但在内存充足时（Normal 级别），质量与优化前完全一致。

## 部署和配置

### 默认配置

```swift
let defaultConfig = DegradationConfig(
    warningFrameSkipMultiplier: 2,
    criticalFrameSkipMultiplier: 4,
    warningResolutionScale: 0.75,
    criticalResolutionScale: 0.5,
    normalMaxConcurrentClips: 2,
    warningMaxConcurrentClips: 1,
    criticalMaxConcurrentClips: 0
)

let defaultMonitorConfig = MemoryMonitorConfig(
    warningThreshold: 0.6,
    criticalThreshold: 0.8,
    checkInterval: 1.0,
    debounceTime: 5.0
)
```

### 环境特定配置

**低内存设备（< 16GB）**：
```swift
let lowMemoryConfig = DegradationConfig(
    warningFrameSkipMultiplier: 3,
    criticalFrameSkipMultiplier: 6,
    warningResolutionScale: 0.5,
    criticalResolutionScale: 0.25,
    normalMaxConcurrentClips: 1,
    warningMaxConcurrentClips: 1,
    criticalMaxConcurrentClips: 0
)

let lowMemoryMonitorConfig = MemoryMonitorConfig(
    warningThreshold: 0.5,
    criticalThreshold: 0.7,
    checkInterval: 0.5,
    debounceTime: 3.0
)
```

**高内存设备（> 32GB）**：
```swift
let highMemoryConfig = DegradationConfig(
    warningFrameSkipMultiplier: 1,
    criticalFrameSkipMultiplier: 2,
    warningResolutionScale: 0.9,
    criticalResolutionScale: 0.75,
    normalMaxConcurrentClips: 4,
    warningMaxConcurrentClips: 2,
    criticalMaxConcurrentClips: 1
)

let highMemoryMonitorConfig = MemoryMonitorConfig(
    warningThreshold: 0.7,
    criticalThreshold: 0.85,
    checkInterval: 2.0,
    debounceTime: 10.0
)
```

### 启用/禁用优化

```swift
// 在 VideoAnalysisService 初始化时
let service = MemoryOptimizedVideoAnalysisService(
    config: detectorConfig,
    model: model
)

// 禁用内存优化（恢复原始行为）
service.enableMemoryOptimization = false

// 启用内存优化（默认）
service.enableMemoryOptimization = true
```

## 监控和调试

### 日志级别

系统支持三个日志级别：

1. **Info**：正常操作日志（压力级别变化、策略应用）
2. **Warning**：警告日志（内存接近上限、降级触发）
3. **Error**：错误日志（资源创建失败、清理失败）

### 性能指标

系统记录以下性能指标：

- 峰值内存占用
- 平均内存占用
- 内存压力事件次数和持续时间
- 降级触发次数和持续时间
- 帧处理统计（处理数、跳过数）
- 剪辑任务统计（成功数、失败数、平均时间）

### 调试工具

1. **内存监控面板**：实时显示内存使用情况和压力级别
2. **性能报告**：任务完成后生成详细的性能报告
3. **日志导出**：支持导出日志文件用于离线分析

## 未来优化方向

1. **机器学习优化**：使用历史数据预测内存压力，提前采取措施
2. **自适应策略**：根据设备性能和视频特征动态调整降级策略
3. **GPU 内存管理**：优化 GPU 内存使用，减少 CPU-GPU 数据传输
4. **增量处理**：支持暂停和恢复，避免长时间占用内存
5. **分布式处理**：支持将任务分发到多个设备，分散内存压力
