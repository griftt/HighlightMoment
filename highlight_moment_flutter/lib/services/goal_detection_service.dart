/// 篮球进球检测逻辑服务（重构版）
/// 两阶段检测：1. 校准阶段（30帧） 2. 进球检测阶段（从头开始）
/// 
/// 核心算法：
/// 1. 校准阶段: 锁定篮筐位置(30帧样本)，不进行进球检测
/// 2. 检测阶段: 从头开始重新分析，进行完整的进球检测
/// 3. 进球判定: 高位→进框轨迹+2.5秒时间窗
/// 4. 自动剪辑: 进球前4秒+后2秒片段
library;

import 'dart:async';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import '../models/detection_models.dart';

/// 进球检测服务
class GoalDetectionService {
  /// 配置参数
  final DetectorConfig config;
  
  /// 校准状态
  CalibrationState _calibrationState = CalibrationState.notStarted;
  
  /// 校准样本
  final List<_RimSample> _rimSamples = [];
  
  /// 锁定的篮筐位置
  Rect? _lockedRimBox;
  
  /// 高线（篮筐上边界，用于判断篮球是否在上方）
  double? _highLine;
  
  /// 进球区域（篮筐下方的判定区域）
  Rect? _goalZone;
  
  /// 上次篮球与篮筐交互时间
  double _lastInteractionTime = -10.0;
  
  /// 上次进球时间（用于冷却）
  double _lastGoalTime = -10.0;
  
  /// 篮球轨迹历史
  final List<_BallTrackPoint> _ballTrack = [];
  
  /// 检测到的进球事件
  final List<GoalEvent> _goalEvents = [];
  
  /// 进球事件流
  final StreamController<GoalEvent> _goalStreamController = 
      StreamController<GoalEvent>.broadcast();
  
  /// 日志流
  final StreamController<String> _logStreamController = 
      StreamController<String>.broadcast();
  
  /// 校准完成回调
  void Function(Rect rimBox)? onCalibrationComplete;
  
  /// 获取进球事件流
  Stream<GoalEvent> get goalStream => _goalStreamController.stream;
  
  /// 获取日志流
  Stream<String> get logStream => _logStreamController.stream;
  
  /// 获取所有检测到的进球
  List<GoalEvent> get goalEvents => List.unmodifiable(_goalEvents);
  
  /// 校准状态
  CalibrationState get calibrationState => _calibrationState;
  
  /// 是否已校准
  bool get isCalibrated => _calibrationState == CalibrationState.completed;
  
  /// 锁定的篮筐位置
  Rect? get lockedRimBox => _lockedRimBox;
  
  /// 校准所需样本数（优化：增加到30帧，提高校准精度）
  static const int calibrationSamplesNeeded = 30;
  
  /// 轨迹历史最大长度
  static const int maxTrackLength = 30;
  
  GoalDetectionService({required this.config});
  
  /// 处理单帧检测结果
  void processFrame(FrameDetection frameDetection) {
    final rim = frameDetection.rim;
    final ball = frameDetection.ball;
    
    // 动态机位模式：跳过校准，直接进行进球检测
    if (!config.fixedCamera) {
      if (_calibrationState != CalibrationState.completed) {
        _calibrationState = CalibrationState.completed;
        _log('🎥 动态机位模式：跳过校准阶段，直接开始进球检测');
      }
      _processGoalDetection(ball, rim, frameDetection.timestamp, frameDetection.frameIndex);
      return;
    }
    
    // 固定机位模式：需要校准阶段
    if (!isCalibrated) {
      _processCalibration(rim, frameDetection.timestamp);
      return;
    }
    
    // 正式进球检测阶段
    _processGoalDetection(ball, rim, frameDetection.timestamp, frameDetection.frameIndex);
  }
  
  /// 处理校准（收集30个样本后计算平均位置）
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
  
  /// 检查校准是否失败（在处理完30帧后调用）
  void checkCalibrationFailure(int processedFrames) {
    if (!isCalibrated && processedFrames >= calibrationSamplesNeeded) {
      // 检查是否收集到足够的样本
      if (_rimSamples.isEmpty) {
        throw Exception('校准失败：在前$calibrationSamplesNeeded帧中未检测到任何满足置信度(${config.confThresRim.toStringAsFixed(2)})的篮筐，请确保视频中包含清晰的篮筐画面');
      } else if (_rimSamples.length < calibrationSamplesNeeded * 0.2) {
        // 样本太少，但有一些检测结果，可以尝试强制完成校准
        _log('⚠️ 样本不足但尝试完成校准：收集到 ${_rimSamples.length} 个样本');
        _finalizeCalibration();
      } else {
        // 有足够样本，正常完成校准
        _finalizeCalibration();
      }
    }
  }
  
  /// 完成校准（计算平均位置并锁定篮筐）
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
    
    _lockedRimBox = Rect.fromLTRB(
      sumLeft / count,
      sumTop / count,
      sumRight / count,
      sumBottom / count,
    );
    
    // 计算高线（篮筐底部边界）
    _highLine = _lockedRimBox!.bottom;
    
    // 计算进球区域（篮筐下方15%高度的区域）
    const double goalOffset = 0.15;
    _goalZone = Rect.fromLTRB(
      _lockedRimBox!.left - 0.05,
      _lockedRimBox!.top,
      _lockedRimBox!.right + 0.05,
      _lockedRimBox!.bottom + goalOffset,
    );
    
    // 重置检测状态，准备开始进球检测
    _lastInteractionTime = -10.0;
    _lastGoalTime = -10.0;
    _ballTrack.clear();
    _goalEvents.clear(); // 清空之前可能的检测结果
    
    _calibrationState = CalibrationState.completed;
    
    _log('✅ 校准完成! 准备开始进球检测');
    _log('   样本数: $count');
    _log('   平均置信度: ${averageConfidence.toStringAsFixed(3)}');
    _log('   篮筐位置: [${_lockedRimBox!.left.toStringAsFixed(3)}, ${_lockedRimBox!.top.toStringAsFixed(3)}, ${_lockedRimBox!.right.toStringAsFixed(3)}, ${_lockedRimBox!.bottom.toStringAsFixed(3)}]');
    _log('   高线 Y: ${_highLine!.toStringAsFixed(3)}');
    _log('   进球区域: [${_goalZone!.top.toStringAsFixed(3)}, ${_goalZone!.bottom.toStringAsFixed(3)}]');
    
    // 验证校准结果
    _verifyCalibration();
    
    onCalibrationComplete?.call(_lockedRimBox!);
  }
  
  
  /// 处理进球检测
  void _processGoalDetection(
    Detection? ball,
    Detection? rim,
    double timestamp,
    int frameIndex,
  ) {
    final isFirstGoal = _goalEvents.isEmpty;
    
    // 动态机位模式：使用当前帧检测到的篮筐位置
    Rect? currentRimBox = _lockedRimBox;
    double? currentHighLine = _highLine;
    Rect? currentGoalZone = _goalZone;
    
    if (!config.fixedCamera && rim != null && rim.confidence > config.confThresRim) {
      // 动态模式：使用当前帧的篮筐位置
      currentRimBox = rim.boundingBox;
      currentHighLine = rim.boundingBox.bottom;
      
      // 动态计算进球区域
      const double goalOffset = 0.15;
      currentGoalZone = Rect.fromLTRB(
        rim.boundingBox.left - 0.05,
        rim.boundingBox.top,
        rim.boundingBox.right + 0.05,
        rim.boundingBox.bottom + goalOffset,
      );
      
      if (config.debugMode) {
        _log('🔄 动态机位: 使用当前帧篮筐位置 [${currentRimBox.left.toStringAsFixed(3)}, ${currentRimBox.top.toStringAsFixed(3)}]');
      }
    }
    
    // 更新篮球轨迹
    if (ball != null) {
      _updateBallTrack(ball, timestamp);
      
      // 判断1: 篮球是否在篮筐上方或接触篮筐
      final ballCenter = ball.center;
      if (currentHighLine != null && currentRimBox != null) {
        // 篮球在高线上方（Y < highLine）或篮筐包含篮球中心
        if (ballCenter.dy < currentHighLine || currentRimBox.contains(ballCenter)) {
          final previousInteractionTime = _lastInteractionTime;
          _lastInteractionTime = timestamp;
          
          if (config.debugMode) {
            _log('🟠 篮球与篮筐交互: Y=${ballCenter.dy.toStringAsFixed(3)}, highLine=${currentHighLine.toStringAsFixed(3)}, 上次交互=${previousInteractionTime.toStringAsFixed(2)}s');
          }
          
          // 第一个进球特别日志
          if (isFirstGoal && previousInteractionTime < 0) {
            _log('🎯 [第一个进球] 首次检测到篮球与篮筐交互');
          }
        }
      }
    }
    
    // 判断2: 检测是否进球
    if (ball != null && _checkGoalByZoneDynamic(ball, timestamp, currentRimBox, currentHighLine, currentGoalZone)) {
      final goalEvent = GoalEvent(
        timestamp: timestamp,
        frameIndex: frameIndex,
        confidence: ball.confidence,
      );
      
      _goalEvents.add(goalEvent);
      _goalStreamController.add(goalEvent);
      _lastGoalTime = timestamp;
      
      // 第一个进球特别日志
      if (isFirstGoal) {
        _log('🎉🎉🎉 [第一个进球] 检测成功! 🎉🎉🎉');
        _log('   时间: ${timestamp.toStringAsFixed(2)}s');
        _log('   帧索引: $frameIndex');
        _log('   置信度: ${ball.confidence.toStringAsFixed(3)}');
        _log('   篮球位置: ${ball.center.dx.toStringAsFixed(3)}, ${ball.center.dy.toStringAsFixed(3)}');
      } else {
        _log('🏀 进球! 时间: ${timestamp.toStringAsFixed(2)}s (第${_goalEvents.length}个)');
      }
      
      // 清空轨迹
      _ballTrack.clear();
      _lastInteractionTime = -10.0;
    }
  }
  
  /// 检测是否进球（支持动态篮筐位置）
  bool _checkGoalByZoneDynamic(
    Detection ball,
    double timestamp,
    Rect? rimBox,
    double? highLine,
    Rect? goalZone,
  ) {
    if (rimBox == null || highLine == null || goalZone == null) {
      return false;
    }
    
    final ballCenter = ball.center;
    
    // 判断1: 篮球必须在进球区域内
    final ballInGoalZone = goalZone.contains(ballCenter);
    
    if (config.debugMode && ballInGoalZone) {
      _log('🟢 篮球进入goalZone: Y=${ballCenter.dy.toStringAsFixed(2)}, goalZone=[${goalZone.top.toStringAsFixed(2)}, ${goalZone.bottom.toStringAsFixed(2)}]');
    }
    
    if (!ballInGoalZone) {
      return false;
    }
    
    // 判断2: 检查冷却时间（只在进球区域内才应用冷却）
    final timeSinceLastGoal = timestamp - _lastGoalTime;
    if (timeSinceLastGoal < config.goalCooldown) {
      if (config.debugMode) {
        _log('⏸️ 冷却中: 距离上次进球 ${timeSinceLastGoal.toStringAsFixed(2)}s < ${config.goalCooldown}s');
      }
      return false;
    }
    
    // 判断3: 必须在时间窗口内曾与篮筐交互
    final timeDiff = timestamp - _lastInteractionTime;
    final inTimeWindow = timeDiff > 0.05 && timeDiff < config.shotWindow;
    
    if (config.debugMode) {
      _log('⏱️ 时间窗口检查: timeDiff=${timeDiff.toStringAsFixed(2)}s, 范围=[0.05, ${config.shotWindow}], 结果=$inTimeWindow');
    }
    
    if (inTimeWindow) {
      _log('✅ 进球条件满足: 篮球在进球区 + 时间窗口=${timeDiff.toStringAsFixed(2)}s');
      return true;
    }
    
    return false;
  }
  
  /// 验证校准结果
  void _verifyCalibration() {
    final issues = <String>[];
    
    if (_lockedRimBox == null) {
      issues.add('篮筐位置未设置');
    } else {
      // 检查篮筐位置是否合理
      if (_lockedRimBox!.width < 0.01 || _lockedRimBox!.width > 0.5) {
        issues.add('篮筐宽度异常: ${_lockedRimBox!.width.toStringAsFixed(3)}');
      }
      if (_lockedRimBox!.height < 0.01 || _lockedRimBox!.height > 0.5) {
        issues.add('篮筐高度异常: ${_lockedRimBox!.height.toStringAsFixed(3)}');
      }
    }
    
    if (_highLine == null) {
      issues.add('高线未设置');
    }
    
    if (_goalZone == null) {
      issues.add('进球区域未设置');
    }
    
    if (issues.isNotEmpty) {
      _log('⚠️ 校准验证发现问题:');
      for (final issue in issues) {
        _log('   - $issue');
      }
    } else {
      _log('✅ 校准验证通过');
    }
  }
  
  /// 更新篮球轨迹
  void _updateBallTrack(Detection ball, double timestamp) {
    _ballTrack.add(_BallTrackPoint(
      position: ball.center,
      timestamp: timestamp,
      bottomY: ball.bottomY,
    ));
    
    // 限制轨迹长度
    while (_ballTrack.length > maxTrackLength) {
      _ballTrack.removeAt(0);
    }
  }
  
  

  
  /// 重置状态
  void reset() {
    _calibrationState = CalibrationState.notStarted;
    _rimSamples.clear();
    _lockedRimBox = null;
    _highLine = null;
    _goalZone = null;
    _ballTrack.clear();
    _lastInteractionTime = -10.0;
    _lastGoalTime = -10.0;
    _goalEvents.clear();
    
    _log('🔄 检测服务已重置');
  }
  
  /// 记录日志
  void _log(String message) {
    if (config.debugMode) {
      debugPrint('[GoalDetection] $message');
    }
    _logStreamController.add(message);
  }
  
  /// 释放资源
  void dispose() {
    _goalStreamController.close();
    _logStreamController.close();
  }
}

/// 校准状态
enum CalibrationState {
  notStarted,
  inProgress,
  completed,
}

/// 篮筐样本（用于校准）
class _RimSample {
  final Rect boundingBox;
  final double confidence;
  
  _RimSample({
    required this.boundingBox,
    required this.confidence,
  });
}

/// 篮球轨迹点
class _BallTrackPoint {
  final Offset position;
  final double timestamp;
  final double bottomY;
  
  _BallTrackPoint({
    required this.position,
    required this.timestamp,
    required this.bottomY,
  });
}
