/// 检测结果数据模型
/// 对应 iOS 版本的 DetectorConfig 和检测结果
library;

import 'dart:ui';
import '../services/hardware_acceleration.dart';

/// 检测配置参数
class DetectorConfig {
  /// 篮筐置信度阈值 (0.1-0.9)
  final double confThresRim;
  
  /// 篮球置信度阈值 (0.1-0.9)
  final double confThresBall;
  
  /// 跳帧间隔（每N帧处理一次）(1-15)
  /// 值越大处理越快，但可能漏检进球
  /// 推荐值: 5-8 (平衡速度和精度)
  final int frameSkip;
  
  /// 进球检测时间窗口（秒）(1.0-5.0)
  /// 从接触篮筐到进框的最大时间
  final double shotWindow;
  
  /// 进球冷却时间（秒）(1.0-10.0)
  /// 两次进球检测的最小时间间隔，防止重复检测
  final double goalCooldown;
  
  /// 推理输入尺寸 (320/480/640/800)
  /// 越大越精确但速度越慢
  /// 推荐值: 480 (平衡速度和精度)
  final int inferenceSize;
  
  /// 是否固定机位模式
  /// true: 校准后锁定篮筐位置（适合三脚架/固定摄像头）
  /// false: 每帧实时检测篮筐位置（适合手持/移动拍摄）
  final bool fixedCamera;
  
  /// 调试模式
  final bool debugMode;
  
  /// 硬件加速配置
  final HardwareAccelerationConfig hardwareAcceleration;
  
  /// 检测开始时间（秒），null表示从视频开头开始
  final double? detectionStartTime;
  
  /// 检测结束时间（秒），null表示到视频结尾
  final double? detectionEndTime;
  
  /// 是否启用时间范围限制
  final bool enableTimeRange;
  
  const DetectorConfig({
    this.confThresRim = 0.3,  // 优化: 降低篮筐置信度阈值，提高校准成功率
    this.confThresBall = 0.4,
    this.frameSkip = 8,  // 优化: 增加跳帧间隔，减少处理帧数
    this.shotWindow = 2.5,
    this.goalCooldown = 2.0,
    this.inferenceSize = 640,  // TFLite 模型固定为 640
    this.fixedCamera = true,  // 默认固定机位模式
    this.debugMode = true,
    this.hardwareAcceleration = const HardwareAccelerationConfig(),
    this.detectionStartTime,
    this.detectionEndTime,
    this.enableTimeRange = false,
  });
  
  /// 创建启用硬件加速的配置
  factory DetectorConfig.withHardwareAcceleration({
    double confThresRim = 0.3,  // 优化: 降低默认篮筐置信度阈值
    double confThresBall = 0.4,
    int frameSkip = 8,  // 优化默认值
    double shotWindow = 2.5,
    double goalCooldown = 2.0,
    int inferenceSize = 480,  // 优化默认值
    bool debugMode = true,
    double? detectionStartTime,
    double? detectionEndTime,
    bool enableTimeRange = false,
  }) {
    return DetectorConfig(
      confThresRim: confThresRim,
      confThresBall: confThresBall,
      frameSkip: frameSkip,
      shotWindow: shotWindow,
      goalCooldown: goalCooldown,
      inferenceSize: inferenceSize,
      debugMode: debugMode,
      hardwareAcceleration: HardwareAccelerationConfig.autoConfig(),
      detectionStartTime: detectionStartTime,
      detectionEndTime: detectionEndTime,
      enableTimeRange: enableTimeRange,
    );
  }
  
  DetectorConfig copyWith({
    double? confThresRim,
    double? confThresBall,
    int? frameSkip,
    double? shotWindow,
    double? goalCooldown,
    int? inferenceSize,
    bool? fixedCamera,
    bool? debugMode,
    HardwareAccelerationConfig? hardwareAcceleration,
    double? detectionStartTime,
    double? detectionEndTime,
    bool? enableTimeRange,
  }) {
    return DetectorConfig(
      confThresRim: confThresRim ?? this.confThresRim,
      confThresBall: confThresBall ?? this.confThresBall,
      frameSkip: frameSkip ?? this.frameSkip,
      shotWindow: shotWindow ?? this.shotWindow,
      goalCooldown: goalCooldown ?? this.goalCooldown,
      inferenceSize: inferenceSize ?? this.inferenceSize,
      fixedCamera: fixedCamera ?? this.fixedCamera,
      debugMode: debugMode ?? this.debugMode,
      hardwareAcceleration: hardwareAcceleration ?? this.hardwareAcceleration,
      detectionStartTime: detectionStartTime ?? this.detectionStartTime,
      detectionEndTime: detectionEndTime ?? this.detectionEndTime,
      enableTimeRange: enableTimeRange ?? this.enableTimeRange,
    );
  }
  
  /// 清除时间范围设置
  DetectorConfig clearTimeRange() {
    return DetectorConfig(
      confThresRim: confThresRim,
      confThresBall: confThresBall,
      frameSkip: frameSkip,
      shotWindow: shotWindow,
      goalCooldown: goalCooldown,
      inferenceSize: inferenceSize,
      fixedCamera: fixedCamera,
      debugMode: debugMode,
      hardwareAcceleration: hardwareAcceleration,
      detectionStartTime: null,
      detectionEndTime: null,
      enableTimeRange: false,
    );
  }
}

/// 单个检测结果
class Detection {
  /// 类别id：0=篮球, 1=篮筐
  final int classId;
  
  /// 类别名称
  final String label;
  
  /// 置信度 (0-1)
  final double confidence;
  
  /// 边界框 (归一化坐标 0-1)
  final Rect boundingBox;
  
  /// 篮筐标签列表
  static const List<String> rimLabels = ['rim', '1', 'hoop', 'basket', 'class_1'];
  
  /// 篮球标签列表
  static const List<String> ballLabels = ['ball', '0', 'basketball', 'sport ball', 'class_0'];
  
  const Detection({
    required this.classId,
    required this.label,
    required this.confidence,
    required this.boundingBox,
  });
  
  /// 从标签推断classId
  factory Detection.fromLabel({
    required String label,
    required double confidence,
    required Rect boundingBox,
  }) {
    final normalizedLabel = label.toLowerCase();
    int classId;
    
    if (rimLabels.contains(normalizedLabel)) {
      classId = 1;
    } else if (ballLabels.contains(normalizedLabel)) {
      classId = 0;
    } else {
      // 默认尝试解析数字
      classId = int.tryParse(label) ?? 0;
    }
    
    return Detection(
      classId: classId,
      label: label,
      confidence: confidence,
      boundingBox: boundingBox,
    );
  }
  
  /// 是否是篮球
  bool get isBall => classId == 0;
  
  /// 是否是篮筐
  bool get isRim => classId == 1;
  
  /// 边界框中心点
  Offset get center => boundingBox.center;
  
  /// 边界框底部中心（用于判断位置）
  double get bottomY => boundingBox.bottom;
  
  /// 边界框顶部
  double get topY => boundingBox.top;
  
  @override
  String toString() {
    return 'Detection($label, conf: ${confidence.toStringAsFixed(2)}, box: $boundingBox)';
  }
}

/// 单帧检测结果
class FrameDetection {
  /// 帧时间戳（秒）
  final double timestamp;
  
  /// 帧索引
  final int frameIndex;
  
  /// 该帧所有检测结果
  final List<Detection> detections;
  
  const FrameDetection({
    required this.timestamp,
    required this.frameIndex,
    required this.detections,
  });
  
  /// 获取篮球检测（取置信度最高的）
  Detection? get ball {
    final balls = detections.where((d) => d.isBall).toList();
    if (balls.isEmpty) return null;
    balls.sort((a, b) => b.confidence.compareTo(a.confidence));
    return balls.first;
  }
  
  /// 获取篮筐检测（取置信度最高的）
  Detection? get rim {
    final rims = detections.where((d) => d.isRim).toList();
    if (rims.isEmpty) return null;
    rims.sort((a, b) => b.confidence.compareTo(a.confidence));
    return rims.first;
  }
  
  /// 是否检测到篮球
  bool get hasBall => ball != null;
  
  /// 是否检测到篮筐
  bool get hasRim => rim != null;
}

/// 进球事件
class GoalEvent {
  /// 进球时间戳（秒）
  final double timestamp;
  
  /// 对应的帧索引
  final int frameIndex;
  
  /// 置信度
  final double confidence;
  
  /// 是否在校准阶段检测到
  final bool detectedDuringCalibration;
  
  const GoalEvent({
    required this.timestamp,
    required this.frameIndex,
    this.confidence = 1.0,
    this.detectedDuringCalibration = false,
  });
  
  /// 剪辑开始时间（进球前4秒）
  double get clipStartTime => (timestamp - 4.0).clamp(0.0, double.infinity);
  
  /// 剪辑结束时间（进球后2秒）
  double get clipEndTime => timestamp + 2.0;
  
  /// 剪辑时长
  double get clipDuration => clipEndTime - clipStartTime;
  
  @override
  String toString() {
    final calibrationFlag = detectedDuringCalibration ? ' [校准阶段]' : '';
    return 'GoalEvent(time: ${timestamp.toStringAsFixed(2)}s, frame: $frameIndex$calibrationFlag)';
  }
}

/// 视频分析进度
class AnalysisProgress {
  /// 当前进度 (0-1)
  final double progress;
  
  /// 当前状态
  final AnalysisState state;
  
  /// 状态消息
  final String message;
  
  /// 已检测到的进球数
  final int goalsDetected;
  
  /// 当前处理帧
  final int currentFrame;
  
  /// 总帧数
  final int totalFrames;
  
  const AnalysisProgress({
    required this.progress,
    required this.state,
    required this.message,
    this.goalsDetected = 0,
    this.currentFrame = 0,
    this.totalFrames = 0,
  });
  
  factory AnalysisProgress.initial() {
    return const AnalysisProgress(
      progress: 0,
      state: AnalysisState.idle,
      message: '准备开始视频分析',
      goalsDetected: 0,
      currentFrame: 0,
      totalFrames: 0,
    );
  }
}

/// 分析状态枚举
enum AnalysisState {
  /// 空闲
  idle,
  
  /// 步骤1: 验证推理服务
  verifyingService,
  
  /// 步骤2: 加载模型中
  loadingModel,
  
  /// 步骤3: 推理引擎预热
  warmingUpEngine,
  
  /// 步骤4: 获取视频信息
  extractingVideoInfo,
  
  /// 步骤5: 创建临时目录
  preparingTempDir,
  
  /// 步骤6: FFmpeg帧提取（最耗时）
  extractingFrames,
  
  /// 步骤7: 校准中（检测篮筐位置）
  calibrating,
  
  /// 步骤8: 帧分析中
  analyzing,
  
  /// 步骤9: 生成剪辑中
  generatingClips,
  
  /// 步骤10: 清理临时文件
  cleaningUp,
  
  /// 完成
  completed,
  
  /// 错误
  error,
}

/// 生成的视频剪辑
class VideoClip {
  /// 剪辑文件路径
  final String filePath;
  
  /// 对应的进球事件
  final GoalEvent goalEvent;
  
  /// 剪辑时长（秒）
  final double duration;
  
  /// 创建时间
  final DateTime createdAt;
  
  const VideoClip({
    required this.filePath,
    required this.goalEvent,
    required this.duration,
    required this.createdAt,
  });
}
