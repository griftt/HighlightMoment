/// 原生视频帧提取服务
/// 使用平台原生API替代FFmpeg，提升性能
library;

import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

/// 原生视频帧提取器
class NativeVideoExtractor {
  static const MethodChannel _channel = MethodChannel('native_video_extractor');
  
  /// 提取视频帧（原生实现）
  /// [videoPath] 视频文件路径
  /// [frameIndices] 需要提取的帧索引列表
  /// [targetWidth] 目标宽度
  /// [targetHeight] 目标高度
  /// [quality] 图像质量 (0-100)
  static Future<List<FrameData>> extractFrames({
    required String videoPath,
    required List<int> frameIndices,
    int targetWidth = 320,
    int targetHeight = 320,
    int quality = 80,
  }) async {
    try {
      final result = await _channel.invokeMethod('extractFrames', {
        'videoPath': videoPath,
        'frameIndices': frameIndices,
        'targetWidth': targetWidth,
        'targetHeight': targetHeight,
        'quality': quality,
      });
      
      final List<dynamic> framesData = result['frames'];
      return framesData.map((frameMap) => FrameData.fromMap(frameMap)).toList();
    } catch (e) {
      debugPrint('原生帧提取失败: $e');
      rethrow;
    }
  }
  
  /// 获取视频信息（原生实现）
  static Future<VideoInfo> getVideoInfo(String videoPath) async {
    try {
      final result = await _channel.invokeMethod('getVideoInfo', {
        'videoPath': videoPath,
      });
      
      return VideoInfo.fromMap(result);
    } catch (e) {
      debugPrint('获取视频信息失败: $e');
      rethrow;
    }
  }
  
  /// 批量提取帧（流式，内存友好）
  static Stream<FrameData> extractFramesStream({
    required String videoPath,
    required double fps,
    int frameSkip = 6,
    int targetWidth = 320,
    int targetHeight = 320,
    int maxFrames = 50,
  }) async* {
    try {
      // 计算需要提取的帧索引
      final frameIndices = <int>[];
      for (int i = 0; i < maxFrames; i++) {
        frameIndices.add(i * frameSkip);
      }
      
      // 优化批次大小：校准阶段用更大的批次减少调用开销
      final batchSize = maxFrames <= 30 ? maxFrames : 25;  // 30帧以下一次性提取
      
      debugPrint('[NativeVideoExtractor] 提取$maxFrames帧，批次大小: $batchSize');
      
      for (int i = 0; i < frameIndices.length; i += batchSize) {
        final batchStart = DateTime.now();
        final batchEnd = (i + batchSize).clamp(0, frameIndices.length);
        final batchIndices = frameIndices.sublist(i, batchEnd);
        
        debugPrint('[NativeVideoExtractor] 批次${(i / batchSize + 1).ceil()}: 提取帧 ${batchIndices.first}-${batchIndices.last}');
        
        final frames = await extractFrames(
          videoPath: videoPath,
          frameIndices: batchIndices,
          targetWidth: targetWidth,
          targetHeight: targetHeight,
          quality: 85,
        );
        
        final batchElapsed = DateTime.now().difference(batchStart).inMilliseconds;
        debugPrint('[NativeVideoExtractor] 批次完成: ${frames.length}帧, 耗时: ${batchElapsed}ms');
        
        for (final frame in frames) {
          yield frame;
        }
      }
    } catch (e) {
      debugPrint('[NativeVideoExtractor] 流式提取失败: $e');
      rethrow;
    }
  }
}

/// 帧数据
class FrameData {
  final Uint8List bytes;
  final int width;
  final int height;
  final int frameIndex;
  final double timestamp;
  
  const FrameData({
    required this.bytes,
    required this.width,
    required this.height,
    required this.frameIndex,
    required this.timestamp,
  });
  
  factory FrameData.fromMap(Map<String, dynamic> map) {
    return FrameData(
      bytes: map['bytes'] as Uint8List,
      width: map['width'] as int,
      height: map['height'] as int,
      frameIndex: map['frameIndex'] as int,
      timestamp: map['timestamp'] as double,
    );
  }
}

/// 视频信息
class VideoInfo {
  final double duration;
  final double fps;
  final int frameCount;
  final int width;
  final int height;
  
  const VideoInfo({
    required this.duration,
    required this.fps,
    required this.frameCount,
    required this.width,
    required this.height,
  });
  
  factory VideoInfo.fromMap(Map<String, dynamic> map) {
    return VideoInfo(
      duration: map['duration'] as double,
      fps: map['fps'] as double,
      frameCount: map['frameCount'] as int,
      width: map['width'] as int,
      height: map['height'] as int,
    );
  }
}