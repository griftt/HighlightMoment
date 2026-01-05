/// 视频处理服务
/// 负责视频帧提取、分析协调和剪辑生成

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
// 使用新版 FFmpeg Kit
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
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
  
  /// 获取进度流
  Stream<AnalysisProgress> get progressStream => _progressController.stream;
  
  /// 是否正在处理
  bool get isProcessing => _isProcessing;
  
  VideoAnalysisService({
    required this.inferenceService,
    required this.goalDetectionService,
    required this.config,
  });
  
  /// 分析视频
  Future<List<GoalEvent>> analyzeVideo(String videoPath) async {
    if (_isProcessing) {
      throw StateError('已有分析任务在运行');
    }
    
    _isProcessing = true;
    _isCancelled = false;
    
    try {
      // 重置检测服务
      goalDetectionService.reset();
      
      // 1. 加载模型
      _emitProgress(AnalysisState.loadingModel, '加载检测模型...', 0);
      if (!inferenceService.isModelLoaded) {
        await inferenceService.loadModel();
      }
      
      // 2. 获取视频信息
      final videoInfo = await _getVideoInfo(videoPath);
      final totalFrames = videoInfo.frameCount;
      final fps = videoInfo.fps;
      
      _log('📹 视频信息: ${videoInfo.duration.toStringAsFixed(1)}s, ${fps.toStringAsFixed(1)} fps, $totalFrames 帧');
      
      // 3. 创建临时目录存放帧图像
      final tempDir = await _createTempDir();
      
      // 4. 提取帧并分析
      _emitProgress(AnalysisState.calibrating, '校准中，检测篮筐位置...', 0.05);
      
      int frameIndex = 0;
      int processedFrames = 0;
      
      // 使用 FFmpeg 逐帧提取
      await for (final frameData in _extractFrames(videoPath, tempDir, fps)) {
        if (_isCancelled) break;
        
        // 跳帧处理
        if (frameIndex % config.frameSkip != 0) {
          frameIndex++;
          continue;
        }
        
        // 计算时间戳
        final timestamp = frameIndex / fps;
        
        // 运行推理
        final detections = await inferenceService.detect(
          frameData.bytes,
          frameData.width,
          frameData.height,
          confThreshold: config.confThresBall,
        );
        
        // 构建帧检测结果
        final frameDetection = FrameDetection(
          timestamp: timestamp,
          frameIndex: frameIndex,
          detections: detections,
        );
        
        // 处理检测结果
        goalDetectionService.processFrame(frameDetection);
        
        // 更新进度
        processedFrames++;
        final progress = processedFrames / (totalFrames / config.frameSkip);
        
        final state = goalDetectionService.isCalibrated 
            ? AnalysisState.analyzing 
            : AnalysisState.calibrating;
        
        final message = goalDetectionService.isCalibrated
            ? '分析中... 已检测 ${goalDetectionService.goalEvents.length} 个进球'
            : '校准中...';
        
        _emitProgress(
          state,
          message,
          0.1 + progress * 0.8,
          goalsDetected: goalDetectionService.goalEvents.length,
          currentFrame: frameIndex,
          totalFrames: totalFrames,
        );
        
        frameIndex++;
      }
      
      // 5. 清理临时文件
      await _cleanupTempDir(tempDir);
      
      // 6. 完成
      final goals = goalDetectionService.goalEvents;
      _emitProgress(
        AnalysisState.completed,
        '分析完成! 检测到 ${goals.length} 个进球',
        1.0,
        goalsDetected: goals.length,
      );
      
      _log('✅ 分析完成: ${goals.length} 个进球');
      
      return goals;
      
    } catch (e) {
      _emitProgress(AnalysisState.error, '分析失败: $e', 0);
      rethrow;
    } finally {
      _isProcessing = false;
    }
  }
  
  /// 生成进球剪辑
  Future<List<VideoClip>> generateClips(
    String sourceVideoPath,
    List<GoalEvent> goals,
  ) async {
    if (goals.isEmpty) return [];
    
    _emitProgress(AnalysisState.generatingClips, '生成剪辑中...', 0);
    
    final clips = <VideoClip>[];
    final outputDir = await _getOutputDir();
    
    for (int i = 0; i < goals.length; i++) {
      final goal = goals[i];
      final progress = (i + 1) / goals.length;
      
      _emitProgress(
        AnalysisState.generatingClips,
        '生成剪辑 ${i + 1}/${goals.length}',
        progress,
      );
      
      try {
        final clipPath = await _generateSingleClip(
          sourceVideoPath,
          goal,
          outputDir,
          i,
        );
        
        if (clipPath != null) {
          clips.add(VideoClip(
            filePath: clipPath,
            goalEvent: goal,
            duration: goal.clipDuration,
            createdAt: DateTime.now(),
          ));
          
          _log('🎬 剪辑 ${i + 1} 生成成功: $clipPath');
        }
      } catch (e) {
        _log('⚠️ 剪辑 ${i + 1} 生成失败: $e');
      }
    }
    
    _emitProgress(
      AnalysisState.completed,
      '生成完成! ${clips.length} 个剪辑',
      1.0,
    );
    
    return clips;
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
    
    // 使用 FFmpeg 剪辑
    // 保持高清质量（对应 iOS 的 AVAssetExportPresetHighestQuality）
    // 添加兼容性参数解决 HEVC/H.265 编码问题
    final command = '-y '
        '-hwaccel auto '  // 启用硬件加速解码
        '-ss ${goal.clipStartTime} '
        '-i "$sourcePath" '
        '-t ${goal.clipDuration} '
        '-c:v libx264 '  // 输出 H.264 编码
        '-profile:v high '  // 使用 high profile 保证兼容性
        '-level 4.0 '
        '-preset fast '  // 编码速度
        '-crf 18 '  // 质量参数（18=高质量）
        '-pix_fmt yuv420p '  // 确保像素格式兼容
        '-movflags +faststart '  // 优化流媒体播放
        '-c:a aac '  // 音频编码
        '-b:a 192k '  // 音频码率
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
    _log('⏹️ 分析已取消');
  }
  
  /// 获取视频信息
  Future<_VideoInfo> _getVideoInfo(String videoPath) async {
    // 使用 FFprobe 获取视频信息
    final command = '-v error '
        '-select_streams v:0 '
        '-count_frames '
        '-show_entries stream=nb_read_frames,r_frame_rate,duration '
        '-of csv=p=0 '
        '"$videoPath"';
    
    // 简化处理，使用默认值
    // 实际项目中应该解析 FFprobe 输出
    return _VideoInfo(
      duration: 60.0,  // 假设 60 秒
      fps: 30.0,
      frameCount: 1800,
    );
  }
  
  /// 提取视频帧
  Stream<_FrameData> _extractFrames(
    String videoPath,
    String tempDir,
    double fps,
  ) async* {
    // 使用 FFmpeg 提取帧
    final framePattern = path.join(tempDir, 'frame_%04d.jpg');
    
    // 提取关键帧
    // 添加兼容性参数解决 HEVC/H.265 编码问题
    final extractCommand = '-hwaccel auto '  // 启用硬件加速
        '-i "$videoPath" '
        '-vf "fps=${fps / config.frameSkip}" '
        '-c:v mjpeg '  // 使用 MJPEG 编码输出
        '-pix_fmt yuv420p '  // 确保像素格式兼容
        '-q:v 2 '  // 高质量
        '-threads 0 '  // 自动线程数
        '"$framePattern"';
    
    await FFmpegKit.execute(extractCommand);
    
    // 读取提取的帧
    final dir = Directory(tempDir);
    final files = await dir.list().toList();
    files.sort((a, b) => a.path.compareTo(b.path));
    
    for (final file in files) {
      if (file is File && file.path.endsWith('.jpg')) {
        final bytes = await file.readAsBytes();
        final image = img.decodeImage(bytes);
        
        if (image != null) {
          yield _FrameData(
            bytes: bytes,
            width: image.width,
            height: image.height,
          );
        }
      }
    }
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
  
  /// 记录日志
  void _log(String message) {
    if (config.debugMode) {
      print('[VideoAnalysis] $message');
    }
  }
  
  /// 释放资源
  void dispose() {
    _progressController.close();
    inferenceService.dispose();
    goalDetectionService.dispose();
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
