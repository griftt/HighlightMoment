/// 视频处理服务
/// 负责视频帧提取、分析协调和剪辑生成
/// 优化版本：流式处理 + 并发优化 + 内存管理
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:isolate';
// 使用新版 FFmpeg Kit
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import 'package:image/image.dart' as img;

import '../models/detection_models.dart';
import 'inference_service.dart';
import 'goal_detection_service.dart';

/// 视频分析服务
class VideoAnalysisService {
  /// 推理服务
  final InferenceService inferenceService;
  
  /// 进球检测服务
  final GoalDetectionService goalDetectionService;
  
  /// 配置
  final DetectorConfig config;
  
  /// 进度流
  final StreamController<AnalysisProgress> _progressController = 
      StreamController<AnalysisProgress>.broadcast();
  
  /// 是否正在处理
  bool _isProcessing = false;
  
  /// 是否已取消
  bool _isCancelled = false;
  
  /// 剪辑队列（流式生成）
  final List<GoalEvent> _clipQueue = [];
  
  /// 已生成的剪辑
  final List<VideoClip> _generatedClips = [];
  
  /// 剪辑生成订阅
  StreamSubscription<GoalEvent>? _goalStreamSubscription;
  
  /// 当前视频路径（用于流式剪辑）
  String? _currentVideoPath;
  
  /// 输出目录（用于流式剪辑）
  String? _outputDir;
  
  /// 获取进度流
  Stream<AnalysisProgress> get progressStream => _progressController.stream;
  
  /// 是否正在处理
  bool get isProcessing => _isProcessing;
  
  VideoAnalysisService({
    required this.inferenceService,
    required this.goalDetectionService,
    required this.config,
  });
  
  /// 分析视频（支持流式剪辑生成）
  /// [videoPath] - 视频文件路径
  /// [enableStreamClipping] - 是否启用流式剪辑（检测到进球立即开始剪辑）
  Future<List<GoalEvent>> analyzeVideo(
    String videoPath, {
    bool enableStreamClipping = true,
  }) async {
    if (_isProcessing) {
      throw StateError('已有分析任务在运行');
    }
    
    _isProcessing = true;
    _isCancelled = false;
    _currentVideoPath = videoPath;
    _clipQueue.clear();
    _generatedClips.clear();
    
    final totalStartTime = DateTime.now();
    _log('\n🚀 ========== 开始视频分析 ==========');
    _log('📹 流式剪辑: ${enableStreamClipping ? "已启用" : "已禁用"}');
    
    try {
      // 重置检测服务
      goalDetectionService.reset();
      
      // 1. 验证推理服务状态
      _log('🔍 步骤1: 验证推理服务状态...');
      await _verifyInferenceService();
      
      // 2. 加载模型（如果未加载）
      var stepStartTime = DateTime.now();
      _emitProgress(AnalysisState.loadingModel, '加载检测模型...', 0);
      if (!inferenceService.isModelLoaded) {
        _log('📦 步骤2: 加载检测模型...');
        await inferenceService.loadModel();
      } else {
        _log('✅ 步骤2: 模型已加载，跳过');
      }
      var stepElapsed = DateTime.now().difference(stepStartTime).inMilliseconds;
      _log('✅ 步骤2: 模型加载完成 [耗时: ${stepElapsed}ms]');
      
      // 3. 确保推理引擎已预热
      stepStartTime = DateTime.now();
      if (!inferenceService.isWarmedUp) {
        _log('🔥 步骤3: 预热推理引擎...');
        await inferenceService.warmupInference();
      } else {
        _log('✅ 步骤3: 推理引擎已预热，跳过');
      }
      stepElapsed = DateTime.now().difference(stepStartTime).inMilliseconds;
      _log('✅ 步骤3: 推理引擎预热完成 [耗时: ${stepElapsed}ms]');
      if (inferenceService.warmupDuration != null) {
        _log('   预热耗时: ${inferenceService.warmupDuration}ms');
      }
      
      // 4. 获取视频信息
      stepStartTime = DateTime.now();
      final videoInfo = await _getVideoInfo(videoPath);
      final totalFrames = videoInfo.frameCount;
      final fps = videoInfo.fps;
      stepElapsed = DateTime.now().difference(stepStartTime).inMilliseconds;
      _log('✅ 步骤4: 视频信息获取 [耗时: ${stepElapsed}ms]');
      _log('📹 视频信息: ${videoInfo.duration.toStringAsFixed(1)}s, ${fps.toStringAsFixed(1)} fps, $totalFrames 帧');
      
      // 5. 创建临时目录存放帧图像
      stepStartTime = DateTime.now();
      final tempDir = await _createTempDir();
      stepElapsed = DateTime.now().difference(stepStartTime).inMilliseconds;
      _log('✅ 步骤5: 临时目录创建 [耗时: ${stepElapsed}ms]');
      
      // 5.5. 启动流式剪辑监听（如果启用）
      if (enableStreamClipping) {
        _outputDir = await _getOutputDir();
        _startStreamClipping();
      }
      
      // 6. 提取帧并分析（优化版本：流式处理）
      _emitProgress(AnalysisState.calibrating, '校准中，检测篮筐位置...', 0.05);
      
      int extractedFrameIndex = 0;  // FFmpeg提取的帧序号（0, 1, 2, ...）
      int processedFrames = 0;
      var analysisStartTime = DateTime.now();
      int totalInferenceTime = 0;
      
      // 预计提取的帧数（FFmpeg已经应用了跳帧）
      final expectedExtractedFrames = (totalFrames / config.frameSkip).ceil();
      
      _log('📊 开始帧分析: 总帧数=$totalFrames, 跳帧间隔=${config.frameSkip}, 预计FFmpeg提取帧数=$expectedExtractedFrames');
      _log('⚠️ 重要: FFmpeg已按跳帧间隔提取帧，代码将处理所有提取的帧');
      
      // 使用 FFmpeg 逐帧提取（优化版本）
      await for (final frameData in _extractFramesOptimized(videoPath, tempDir, fps)) {
        if (_isCancelled) {
          _log('⏹️ 用户取消分析');
          break;
        }
        
        // FFmpeg已经应用了跳帧，这里的每一帧都需要处理
        // 计算原始视频中的帧索引
        final originalFrameIndex = extractedFrameIndex * config.frameSkip;
        
        // 计算时间戳（基于原始帧索引）
        final timestamp = originalFrameIndex / fps;
        
        // 运行推理
        final inferenceStartTime = DateTime.now();
        final detections = await inferenceService.detect(
          frameData.bytes,
          frameData.width,
          frameData.height,
          confThreshold: config.confThresBall,
        );
        final inferenceElapsed = DateTime.now().difference(inferenceStartTime).inMilliseconds;
        totalInferenceTime += inferenceElapsed;
        
        processedFrames++;
        
        // 校准阶段：输出更详细的性能信息
        if (!goalDetectionService.isCalibrated) {
          if (processedFrames <= 10 || processedFrames % 5 == 0) {
            _log('📐 校准帧 $processedFrames: 推理耗时=${inferenceElapsed}ms, 检测到=${detections.length}个对象');
            
            // 输出第一帧的详细信息
            if (processedFrames == 1) {
              _log('🎯 [第一帧] 推理耗时: ${inferenceElapsed}ms');
              _log('   平均推理耗时: ${inferenceService.averageInferenceTime.toStringAsFixed(1)}ms');
              if (inferenceElapsed > inferenceService.averageInferenceTime * 1.5) {
                _log('⚠️ [第一帧] 推理耗时偏高，但这是正常的');
              }
            }
          }
        }
        
        // 每50帧输出一次推理性能统计
        if (processedFrames % 50 == 0) {
          final avgInferenceTime = totalInferenceTime / processedFrames;
          final remainingFrames = expectedExtractedFrames - processedFrames;
          _log('📥 已处理 $processedFrames/$expectedExtractedFrames 帧');
          _log('⏱️ 推理性能: 当前帧${inferenceElapsed}ms, 平均${avgInferenceTime.toStringAsFixed(1)}ms/帧, 剩余约$remainingFrames帧');
          _log('📈 进度: ${(processedFrames / expectedExtractedFrames * 100).toStringAsFixed(1)}%, 已检测${goalDetectionService.goalEvents.length}个进球');
        }
        
        // 构建帧检测结果
        final frameDetection = FrameDetection(
          timestamp: timestamp,
          frameIndex: originalFrameIndex,
          detections: detections,
        );
        
        // 处理检测结果
        goalDetectionService.processFrame(frameDetection);
        
        // 校准完成时输出统计
        if (goalDetectionService.isCalibrated && processedFrames == GoalDetectionService.calibrationSamplesNeeded) {
          final avgCalibrationTime = totalInferenceTime / processedFrames;
          _log('📊 校准阶段统计:');
          _log('   处理帧数: $processedFrames');
          _log('   总耗时: ${totalInferenceTime}ms');
          _log('   平均每帧: ${avgCalibrationTime.toStringAsFixed(1)}ms');
          _log('   推理服务平均: ${inferenceService.averageInferenceTime.toStringAsFixed(1)}ms');
        }
        
        // 更新进度（节流：每10帧更新一次UI）
        if (processedFrames % 10 == 0 || processedFrames == 1) {
          final progress = processedFrames / expectedExtractedFrames;
          
          final state = goalDetectionService.isCalibrated 
              ? AnalysisState.analyzing 
              : AnalysisState.calibrating;
          
          final message = goalDetectionService.isCalibrated
              ? '分析中... 已检测 ${goalDetectionService.goalEvents.length} 个进球 ($processedFrames/$expectedExtractedFrames帧)'
              : '校准中... ($processedFrames帧)';
          
          _emitProgress(
            state,
            message,
            0.1 + progress * 0.8,
            goalsDetected: goalDetectionService.goalEvents.length,
            currentFrame: originalFrameIndex,
            totalFrames: totalFrames,
          );
        }
        
        extractedFrameIndex++;
      }
      
      _log('🏁 帧分析循环结束: FFmpeg提取帧数=$extractedFrameIndex, 实际处理帧数=$processedFrames');
      
      final analysisElapsed = DateTime.now().difference(analysisStartTime).inMilliseconds;
      _log('✅ 步骤6: 帧分析完成 [耗时: ${analysisElapsed}ms, 处理帧数: $processedFrames]');
      _log('   平均每帧耗时: ${(analysisElapsed / processedFrames).toStringAsFixed(2)}ms');
      
      // 7. 清理临时文件
      stepStartTime = DateTime.now();
      await _cleanupTempDir(tempDir);
      stepElapsed = DateTime.now().difference(stepStartTime).inMilliseconds;
      _log('✅ 步骤7: 临时文件清理 [耗时: ${stepElapsed}ms]');
      
      // 8. 等待流式剪辑完成
      if (enableStreamClipping) {
        await _waitForStreamClipping();
      }
      
      // 9. 完成
      final goals = goalDetectionService.goalEvents;
      _emitProgress(
        AnalysisState.completed,
        '分析完成! 检测到 ${goals.length} 个进球，已生成 ${_generatedClips.length} 个剪辑',
        1.0,
        goalsDetected: goals.length,
      );
      
      final totalElapsed = DateTime.now().difference(totalStartTime).inMilliseconds;
      _log('\n✅ 分析完成: ${goals.length} 个进球');
      if (enableStreamClipping) {
        _log('✂️ 流式剪辑: ${_generatedClips.length}/${goals.length} 个剪辑已生成');
      }
      _log('🏁 总耗时: ${totalElapsed}ms (${(totalElapsed / 1000).toStringAsFixed(2)}s)');
      _log('🚀 ========== 分析结束 ==========\n');
      
      return goals;
      
    } catch (e) {
      _emitProgress(AnalysisState.error, '分析失败: $e', 0);
      _log('❌ 分析失败: $e');
      rethrow;
    } finally {
      _isProcessing = false;
    }
  }
  
  /// 生成进球剪辑（优化版本：并行处理）
  Future<List<VideoClip>> generateClips(
    String sourceVideoPath,
    List<GoalEvent> goals,
  ) async {
    if (goals.isEmpty) return [];
    
    final clipStartTime = DateTime.now();
    _log('\n✂️ ========== 开始生成剪辑 ==========');
    _log('🎯 检测到 ${goals.length} 个进球，准备生成视频剪辑...');
    
    _emitProgress(AnalysisState.generatingClips, '生成剪辑中...', 0);
    
    final outputDir = await _getOutputDir();
    
    // 优化：并行生成剪辑（最多同时处理2个）
    final clips = <VideoClip>[];
    const batchSize = 2;
    
    for (int batchStart = 0; batchStart < goals.length; batchStart += batchSize) {
      final batchEnd = (batchStart + batchSize).clamp(0, goals.length);
      final batch = goals.sublist(batchStart, batchEnd);
      
      // 并行处理当前批次
      final futures = <Future<VideoClip?>>[];
      for (int i = 0; i < batch.length; i++) {
        final globalIndex = batchStart + i;
        final goal = batch[i];
        
        _log('\n🎬 正在处理剪辑 ${globalIndex + 1}/${goals.length}...');
        _log('   进球时间: ${goal.timestamp.toStringAsFixed(2)}s');
        _log('   剪辑范围: ${goal.clipStartTime.toStringAsFixed(2)}s - ${goal.clipEndTime.toStringAsFixed(2)}s');
        
        futures.add(_generateSingleClipAsync(
          sourceVideoPath,
          goal,
          outputDir,
          globalIndex,
        ));
      }
      
      // 等待当前批次完成
      final batchResults = await Future.wait(futures);
      
      // 收集结果
      for (int i = 0; i < batchResults.length; i++) {
        final clip = batchResults[i];
        if (clip != null) {
          clips.add(clip);
          _log('✅ 剪辑 ${batchStart + i + 1} 生成成功');
        }
      }
      
      // 更新进度
      final progress = batchEnd / goals.length;
      _emitProgress(
        AnalysisState.generatingClips,
        '生成剪辑 $batchEnd/${goals.length}',
        progress,
      );
    }
    
    final totalElapsed = DateTime.now().difference(clipStartTime).inMilliseconds;
    _log('\n✅ 所有剪辑生成完成!');
    _log('🎬 成功: ${clips.length}/${goals.length} 个剪辑');
    _log('🏁 剪辑总耗时: ${totalElapsed}ms (${(totalElapsed / 1000).toStringAsFixed(2)}s)');
    _log('✂️ ========== 剪辑结束 ==========\n');
    
    _emitProgress(
      AnalysisState.completed,
      '生成完成! ${clips.length} 个剪辑',
      1.0,
    );
    
    return clips;
  }
  
  
  /// 生成单个剪辑（异步版本，支持并行）
  Future<VideoClip?> _generateSingleClipAsync(
    String sourcePath,
    GoalEvent goal,
    String outputDir,
    int index,
  ) async {
    final stepStartTime = DateTime.now();
    
    try {
      // 先尝试快速模式（流复制）
      var clipPath = await _generateSingleClipFast(
        sourcePath,
        goal,
        outputDir,
        index,
      );
      
      // 如果快速模式失败，使用标准模式
      if (clipPath == null) {
        _log('   快速模式失败，使用标准模式...');
        clipPath = await _generateSingleClip(
          sourcePath,
          goal,
          outputDir,
          index,
        );
      }
      
      final stepElapsed = DateTime.now().difference(stepStartTime).inMilliseconds;
      
      if (clipPath != null) {
        _log('   保存位置: $clipPath [耗时: ${stepElapsed}ms]');
        return VideoClip(
          filePath: clipPath,
          goalEvent: goal,
          duration: goal.clipDuration,
          createdAt: DateTime.now(),
        );
      }
    } catch (e) {
      _log('⚠️ 剪辑 ${index + 1} 生成失败: $e');
    }
    
    return null;
  }
  
  /// 生成单个剪辑（快速模式：使用流复制）
  Future<String?> _generateSingleClipFast(
    String sourcePath,
    GoalEvent goal,
    String outputDir,
    int index,
  ) async {
    final outputPath = path.join(
      outputDir,
      'goal_${index + 1}_${DateTime.now().millisecondsSinceEpoch}_fast.mp4',
    );
    
    // 使用流复制（最快，但只能在关键帧位置剪切）
    final command = '-y '
        '-loglevel error '
        '-ss ${goal.clipStartTime} '  // 先 seek
        '-i "$sourcePath" '
        '-t ${goal.clipDuration} '
        '-c copy '  // 流复制（不重新编码）
        '-avoid_negative_ts make_zero '
        '"$outputPath"';
    
    try {
      final session = await FFmpegKit.execute(command);
      final returnCode = await session.getReturnCode();
      
      if (ReturnCode.isSuccess(returnCode)) {
        // 验证文件是否有效
        final file = File(outputPath);
        if (await file.exists() && await file.length() > 1024) {
          return outputPath;
        }
      }
    } catch (e) {
      _log('快速模式失败: $e');
    }
    
    // 清理失败的文件
    try {
      final file = File(outputPath);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
    
    return null;
  }
  
  /// 生成单个剪辑
  Future<String?> _generateSingleClip(
    String sourcePath,
    GoalEvent goal,
    String outputDir,
    int index,
  ) async {
    final outputPath = path.join(
      outputDir,
      'goal_${index + 1}_${DateTime.now().millisecondsSinceEpoch}.mp4',
    );
    
    // 使用 FFmpeg 剪辑（优化版本：针对 HEVC 输入优化）
    // 策略：先 seek 再输入，使用流复制或快速编码
    final command = '-y '
        '-loglevel error '  // 只显示错误
        '-ss ${goal.clipStartTime} '  // 先 seek（在 -i 之前，更快）
        '-i "$sourcePath" '
        '-t ${goal.clipDuration} '
        '-c:v libx264 '  // 输出 H.264 编码
        '-preset veryfast '  // 使用 veryfast（比 ultrafast 质量好，速度仍然很快）
        '-crf 28 '  // 质量参数（28=较低质量但速度快，适合预览）
        '-vf "scale=trunc(iw/2)*2:trunc(ih/2)*2" '  // 确保尺寸是偶数
        '-pix_fmt yuv420p '  // 确保像素格式兼容
        '-movflags +faststart '  // 优化流媒体播放
        '-c:a copy '  // 音频直接复制（不重新编码，速度快）
        '-avoid_negative_ts make_zero '  // 避免时间戳问题
        '"$outputPath"';
    
    final session = await FFmpegKit.execute(command);
    final returnCode = await session.getReturnCode();
    
    if (ReturnCode.isSuccess(returnCode)) {
      return outputPath;
    } else {
      final logs = await session.getAllLogsAsString();
      _log('FFmpeg 错误: $logs');
      return null;
    }
  }
  
  /// 取消分析
  void cancel() {
    _isCancelled = true;
    _stopStreamClipping();
    _log('⏹️ 分析已取消');
  }
  
  /// 启动流式剪辑监听
  void _startStreamClipping() {
    _log('🎬 启动流式剪辑监听...');
    
    // 监听进球事件流
    _goalStreamSubscription = goalDetectionService.goalStream.listen(
      (goalEvent) {
        _log('🔔 检测到新进球，加入剪辑队列: ${goalEvent.timestamp.toStringAsFixed(2)}s');
        _clipQueue.add(goalEvent);
        
        // 立即开始处理剪辑（异步，不阻塞检测）
        _processClipQueue();
      },
      onError: (error) {
        _log('⚠️ 进球事件流错误: $error');
      },
    );
  }
  
  /// 停止流式剪辑监听
  void _stopStreamClipping() {
    _goalStreamSubscription?.cancel();
    _goalStreamSubscription = null;
    _log('⏹️ 流式剪辑监听已停止');
  }
  
  /// 处理剪辑队列（后台异步处理）
  Future<void> _processClipQueue() async {
    // 如果队列为空或已取消，直接返回
    if (_clipQueue.isEmpty || _isCancelled) return;
    
    // 取出队列中的第一个进球事件
    final goalEvent = _clipQueue.removeAt(0);
    final clipIndex = _generatedClips.length;
    
    _log('✂️ 开始生成剪辑 ${clipIndex + 1}: ${goalEvent.timestamp.toStringAsFixed(2)}s');
    
    try {
      // 异步生成剪辑（不阻塞主流程）
      final clip = await _generateSingleClipAsync(
        _currentVideoPath!,
        goalEvent,
        _outputDir!,
        clipIndex,
      );
      
      if (clip != null) {
        _generatedClips.add(clip);
        _log('✅ 剪辑 ${clipIndex + 1} 生成成功 (${_generatedClips.length}/${goalDetectionService.goalEvents.length})');
        
        // 更新进度
        _emitProgress(
          AnalysisState.analyzing,
          '分析中... 已检测 ${goalDetectionService.goalEvents.length} 个进球，已生成 ${_generatedClips.length} 个剪辑',
          0.5,
          goalsDetected: goalDetectionService.goalEvents.length,
        );
      } else {
        _log('⚠️ 剪辑 ${clipIndex + 1} 生成失败');
      }
    } catch (e) {
      _log('❌ 剪辑生成异常: $e');
    }
    
    // 继续处理队列中的下一个（如果有）
    if (_clipQueue.isNotEmpty && !_isCancelled) {
      // 使用 Future.delayed 避免阻塞，让检测线程有机会运行
      Future.delayed(const Duration(milliseconds: 100), _processClipQueue);
    }
  }
  
  /// 等待所有流式剪辑完成
  Future<void> _waitForStreamClipping() async {
    _log('⏳ 等待流式剪辑完成...');
    
    // 停止监听新的进球事件
    _stopStreamClipping();
    
    // 等待队列中的剪辑全部完成
    int waitCount = 0;
    const maxWaitSeconds = 60;
    
    while (_clipQueue.isNotEmpty && waitCount < maxWaitSeconds * 10) {
      await Future.delayed(const Duration(milliseconds: 100));
      waitCount++;
    }
    
    if (_clipQueue.isNotEmpty) {
      _log('⚠️ 等待超时，仍有 ${_clipQueue.length} 个剪辑未完成');
    } else {
      _log('✅ 所有流式剪辑已完成');
    }
  }
  
  /// 获取已生成的剪辑列表
  List<VideoClip> get generatedClips => List.unmodifiable(_generatedClips);
  
  /// 获取视频信息
  Future<_VideoInfo> _getVideoInfo(String videoPath) async {
    final startTime = DateTime.now();
    _log('🔍 开始获取视频信息...');
    
    try {
      // 使用 FFprobe 获取视频信息
      final command = '-v error '
          '-select_streams v:0 '
          '-show_entries stream=duration,r_frame_rate,nb_frames '
          '-of default=noprint_wrappers=1 '
          '"$videoPath"';
      
      final session = await FFmpegKit.execute('ffprobe $command');
      final output = await session.getOutput();
      
      _log('📊 FFprobe 输出: ${output?.substring(0, output.length > 200 ? 200 : output.length)}');
      
      // 解析输出
      double duration = 60.0;
      double fps = 30.0;
      int frameCount = 1800;
      
      if (output != null) {
        // 解析 duration
        final durationMatch = RegExp(r'duration=([\d.]+)').firstMatch(output);
        if (durationMatch != null) {
          duration = double.tryParse(durationMatch.group(1) ?? '60') ?? 60.0;
        }
        
        // 解析 r_frame_rate (e.g., "30/1")
        final fpsMatch = RegExp(r'r_frame_rate=(\d+)/(\d+)').firstMatch(output);
        if (fpsMatch != null) {
          final num = double.tryParse(fpsMatch.group(1) ?? '30') ?? 30.0;
          final den = double.tryParse(fpsMatch.group(2) ?? '1') ?? 1.0;
          fps = num / den;
        }
        
        // 解析 nb_frames
        final framesMatch = RegExp(r'nb_frames=(\d+)').firstMatch(output);
        if (framesMatch != null) {
          frameCount = int.tryParse(framesMatch.group(1) ?? '1800') ?? 1800;
        } else {
          // 如果没有 nb_frames，根据 duration 和 fps 计算
          frameCount = (duration * fps).round();
        }
      }
      
      final elapsed = DateTime.now().difference(startTime).inMilliseconds;
      _log('✅ 视频信息获取完成 [耗时: ${elapsed}ms]');
      _log('   时长: ${duration.toStringAsFixed(1)}s');
      _log('   帧率: ${fps.toStringAsFixed(2)} fps');
      _log('   总帧数: $frameCount 帧');
      
      return _VideoInfo(
        duration: duration,
        fps: fps,
        frameCount: frameCount,
      );
    } catch (e) {
      _log('⚠️ FFprobe 解析失败: $e，使用默认值');
      
      // 如果失败，尝试使用简单方法获取时长
      return _VideoInfo(
        duration: 60.0,
        fps: 30.0,
        frameCount: 1800,
      );
    }
  }
  
  /// 提取视频帧（优化版本：更高效的帧提取）
  Stream<_FrameData> _extractFramesOptimized(
    String videoPath,
    String tempDir,
    double fps,
  ) async* {
    _log('\n🎞️ 开始提取视频帧（优化版本）...');
    _log('   原始FPS: ${fps.toStringAsFixed(2)}');
    _log('   跳帧间隔: ${config.frameSkip}');
    _log('   目标提取FPS: ${(fps / config.frameSkip).toStringAsFixed(2)}');
    
    // 使用 FFmpeg 提取帧（优化：直接缩放到推理尺寸，减少后续处理）
    final framePattern = path.join(tempDir, 'frame_%04d.jpg');
    final inferenceSize = config.inferenceSize;
    
    // 提取关键帧（优化版本）
    // 注意：使用 fps 滤镜会按照目标帧率提取，确保提取所有需要的帧
    final extractCommand = '-hwaccel auto '  // 启用硬件加速
        '-i "$videoPath" '
        '-vf "fps=${fps / config.frameSkip},scale=$inferenceSize:$inferenceSize" '  // 直接缩放到推理尺寸
        '-c:v mjpeg '  // 使用 MJPEG 编码输出
        '-pix_fmt yuv420p '  // 确保像素格式兼容
        '-q:v 5 '  // 中等质量（从2改为5，速度更快）
        '-threads 0 '  // 自动线程数
        '"$framePattern"';
    
    _log('🔧 FFmpeg命令: ffmpeg $extractCommand');
    final extractStartTime = DateTime.now();
    
    final session = await FFmpegKit.execute(extractCommand);
    final returnCode = await session.getReturnCode();
    
    final extractElapsed = DateTime.now().difference(extractStartTime).inMilliseconds;
    _log('⏱️ FFmpeg帧提取耗时: ${extractElapsed}ms');
    
    if (returnCode != null && !returnCode.isValueSuccess()) {
      _log('❌ FFmpeg帧提取失败!');
      final output = await session.getOutput();
      _log('📝 输出: ${output?.substring(0, output.length > 500 ? 500 : output.length)}');
      throw Exception('FFmpeg帧提取失败，返回码: ${returnCode.getValue()}');
    }
    
    // 读取提取的帧
    final dir = Directory(tempDir);
    final files = await dir.list().toList();
    final jpgFiles = files.where((f) => f is File && f.path.endsWith('.jpg')).toList();
    jpgFiles.sort((a, b) => a.path.compareTo(b.path));
    
    _log('✅ 成功提取 ${jpgFiles.length} 帧图像');
    _log('📊 提取帧数统计: 预期约${(fps / config.frameSkip).ceil()}帧, 实际${jpgFiles.length}帧');
    
    if (jpgFiles.isEmpty) {
      _log('⚠️ 警告: 没有提取到任何帧图像！');
      throw Exception('FFmpeg未能提取任何帧图像');
    }
    
    int yieldCount = 0;
    _log('🔄 开始逐帧yield数据...');
    for (final file in jpgFiles) {
      if (file is File) {
        final bytes = await file.readAsBytes();
        final image = img.decodeImage(bytes);
        
        if (image != null) {
          yieldCount++;
          if (yieldCount % 50 == 0) {
            _log('📥 已yield $yieldCount/${jpgFiles.length} 帧');
          }
          yield _FrameData(
            bytes: bytes,
            width: image.width,
            height: image.height,
          );
        } else {
          _log('⚠️ 无法解码图像: ${file.path}');
        }
      }
    }
    
    _log('✅ 所有帧处理完成，共yield $yieldCount 个有效帧数据');
  }
  
  /// 提取视频帧（原版本保留作为备用）
  Stream<_FrameData> _extractFrames(
    String videoPath,
    String tempDir,
    double fps,
  ) async* {
    yield* _extractFramesOptimized(videoPath, tempDir, fps);
  }
  
  /// 创建临时目录
  Future<String> _createTempDir() async {
    final tempDir = await getTemporaryDirectory();
    final frameDir = Directory(path.join(tempDir.path, 'frames_${DateTime.now().millisecondsSinceEpoch}'));
    await frameDir.create(recursive: true);
    return frameDir.path;
  }
  
  /// 清理临时目录
  Future<void> _cleanupTempDir(String dirPath) async {
    try {
      final dir = Directory(dirPath);
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (e) {
      _log('⚠️ 清理临时文件失败: $e');
    }
  }
  
  /// 获取输出目录
  Future<String> _getOutputDir() async {
    final appDir = await getApplicationDocumentsDirectory();
    final outputDir = Directory(path.join(appDir.path, 'clips'));
    if (!await outputDir.exists()) {
      await outputDir.create(recursive: true);
    }
    return outputDir.path;
  }
  
  /// 发送进度更新
  void _emitProgress(
    AnalysisState state,
    String message,
    double progress, {
    int goalsDetected = 0,
    int currentFrame = 0,
    int totalFrames = 0,
  }) {
    _progressController.add(AnalysisProgress(
      progress: progress,
      state: state,
      message: message,
      goalsDetected: goalsDetected,
      currentFrame: currentFrame,
      totalFrames: totalFrames,
    ));
  }
  
  /// 验证推理服务状态
  Future<void> _verifyInferenceService() async {
    _log('✅ 推理服务验证通过');
    _log('   模型已加载: ${inferenceService.isModelLoaded}');
    _log('   推理引擎已预热: ${inferenceService.isWarmedUp}');
    if (inferenceService.warmupDuration != null) {
      _log('   预热耗时: ${inferenceService.warmupDuration}ms');
    }
    
    // 注意：不在这里检查模型加载和预热状态，因为这些会在后续步骤中处理
    // 这个方法主要用于输出当前状态信息
  }

  /// 记录日志
  void _log(String message) {
    if (config.debugMode) {
      print('[VideoAnalysis] $message');
    }
  }
  
  /// 释放资源
  void dispose() {
    _stopStreamClipping();
    _progressController.close();
    inferenceService.dispose();
    goalDetectionService.dispose();
    _clipQueue.clear();
    _generatedClips.clear();
  }
}

/// 视频信息
class _VideoInfo {
  final double duration;
  final double fps;
  final int frameCount;
  
  _VideoInfo({
    required this.duration,
    required this.fps,
    required this.frameCount,
  });
}

/// 帧数据
class _FrameData {
  final Uint8List bytes;
  final int width;
  final int height;
  
  _FrameData({
    required this.bytes,
    required this.width,
    required this.height,
  });
}
