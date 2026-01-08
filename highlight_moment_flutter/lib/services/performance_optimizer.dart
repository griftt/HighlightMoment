/// 性能优化服务
/// 负责预加载模型、预热推理引擎，提升用户体验
library;

import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/detection_models.dart';
import 'inference/inference_service_interface.dart';
import 'inference/inference_service_factory.dart';

/// 性能优化服务
class PerformanceOptimizer {
  static PerformanceOptimizer? _instance;
  static PerformanceOptimizer get instance => _instance ??= PerformanceOptimizer._();
  
  PerformanceOptimizer._();
  
  IInferenceService? _preloadedService;
  bool _isPreloading = false;
  bool _isPreloaded = false;
  
  /// 预加载状态流
  final StreamController<PreloadProgress> _progressController = 
      StreamController<PreloadProgress>.broadcast();
  
  Stream<PreloadProgress> get progressStream => _progressController.stream;
  
  /// 是否已预加载
  bool get isPreloaded => _isPreloaded;
  
  /// 获取预加载的推理服务
  IInferenceService? get preloadedService => _preloadedService;
  
  /// 检查预加载服务是否有效
  bool get isPreloadedServiceValid {
    return _preloadedService != null && 
           _preloadedService!.isModelLoaded && 
           _preloadedService!.isWarmedUp;
  }
  
  /// 重置预加载状态（当服务被意外释放时调用）
  void resetPreloadState() {
    _isPreloaded = false;
    _preloadedService = null;
    debugPrint('⚠️ 预加载状态已重置');
  }
  
  /// 在应用启动时预加载模型（在 Splash 页面调用）
  Future<void> preloadModel({
    DetectorConfig? config,
  }) async {
    if (_isPreloading || _isPreloaded) return;
    
    _isPreloading = true;
    final totalStartTime = DateTime.now();
    
    try {
      debugPrint('\n🚀 ========== 开始预加载模型 ==========');
      
      // 1. 创建推理服务
      _emitProgress(PreloadState.creatingService, '初始化推理服务...', 0.1);
      final inferenceSize = config?.inferenceSize ?? 640;  // TFLite 模型固定为 640
      _preloadedService = InferenceServiceFactory.create(
        preferNative: true,
        inputSize: inferenceSize,
      );
      
      debugPrint('✅ 推理服务创建完成: ${_preloadedService!.accelerationDescription}');
      
      // 2. 加载模型
      _emitProgress(PreloadState.loadingModel, '加载检测模型...', 0.3);
      final modelStartTime = DateTime.now();
      
      await _preloadedService!.loadModel();
      
      final modelElapsed = DateTime.now().difference(modelStartTime).inMilliseconds;
      debugPrint('✅ 模型加载完成 [耗时: ${modelElapsed}ms]');
      
      // 3. 预热推理引擎
      _emitProgress(PreloadState.warmingUp, '预热推理引擎...', 0.7);
      final warmupStartTime = DateTime.now();
      
      await _preloadedService!.warmupInference();
      
      final warmupElapsed = DateTime.now().difference(warmupStartTime).inMilliseconds;
      debugPrint('✅ 推理引擎预热完成 [耗时: ${warmupElapsed}ms]');
      
      // 4. 完成
      final totalElapsed = DateTime.now().difference(totalStartTime).inMilliseconds;
      _emitProgress(PreloadState.completed, '预加载完成', 1.0);
      
      _isPreloaded = true;
      
      debugPrint('🏁 预加载总耗时: ${totalElapsed}ms (${(totalElapsed / 1000).toStringAsFixed(2)}s)');
      debugPrint('   模型加载: ${modelElapsed}ms');
      debugPrint('   引擎预热: ${warmupElapsed}ms');
      debugPrint('🚀 ========== 预加载完成 ==========\n');
      
    } catch (e) {
      debugPrint('❌ 预加载失败: $e');
      _emitProgress(PreloadState.error, '预加载失败: $e', 0);
      _preloadedService?.dispose();
      _preloadedService = null;
      rethrow;
    } finally {
      _isPreloading = false;
    }
  }
  
  /// 获取优化后的检测配置
  DetectorConfig getOptimizedConfig({
    DetectorConfig? baseConfig,
  }) {
    final base = baseConfig ?? const DetectorConfig();
    
    // 根据设备性能调整配置
    return base.copyWith(
      frameSkip: _getOptimalFrameSkip(),
      inferenceSize: _getOptimalInferenceSize(),
    );
  }
  
  /// 获取最优跳帧间隔
  int _getOptimalFrameSkip() {
    // 可以根据设备性能动态调整
    // 这里使用保守的默认值
    return 8;
  }
  
  /// 获取最优推理尺寸
  int _getOptimalInferenceSize() {
    // 可以根据设备性能动态调整
    // 这里使用平衡速度和精度的值
    return 480;
  }
  
  /// 清理预加载的资源
  void dispose() {
    _preloadedService?.dispose();
    _preloadedService = null;
    _isPreloaded = false;
    _isPreloading = false;
    _progressController.close();
  }
  
  /// 发送预加载进度
  void _emitProgress(PreloadState state, String message, double progress) {
    _progressController.add(PreloadProgress(
      state: state,
      message: message,
      progress: progress,
    ));
  }
}

/// 预加载进度
class PreloadProgress {
  final PreloadState state;
  final String message;
  final double progress;
  
  const PreloadProgress({
    required this.state,
    required this.message,
    required this.progress,
  });
}

/// 预加载状态
enum PreloadState {
  /// 创建服务
  creatingService,
  
  /// 加载模型
  loadingModel,
  
  /// 预热中
  warmingUp,
  
  /// 完成
  completed,
  
  /// 错误
  error,
}