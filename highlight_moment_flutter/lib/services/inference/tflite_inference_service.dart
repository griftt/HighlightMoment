/// TensorFlow Lite 推理服务实现
/// 使用 Android 原生 TFLite 进行模型推理（支持 GPU/NNAPI 加速）
library;

import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../../models/detection_models.dart';
import 'inference_service_interface.dart';

/// TFLite 推理服务
class TFLiteInferenceService implements IInferenceService {
  static const MethodChannel _channel = MethodChannel('com.highlightmoment/tflite');
  
  bool _isModelLoaded = false;
  bool _isWarmedUp = false;
  int? _warmupDuration;
  String _accelerator = 'CPU';
  
  final List<int> _inferenceTimes = [];
  static const int _maxInferenceHistory = 100;
  
  @override
  bool get isModelLoaded => _isModelLoaded;
  
  @override
  bool get isWarmedUp => _isWarmedUp;
  
  @override
  int? get warmupDuration => _warmupDuration;
  
  @override
  double get averageInferenceTime {
    if (_inferenceTimes.isEmpty) return 0;
    return _inferenceTimes.reduce((a, b) => a + b) / _inferenceTimes.length;
  }
  
  @override
  String get accelerationDescription => 'TFLite ($_accelerator)';
  
  @override
  final int inputSize;
  
  static const List<String> classLabels = ['basketball', 'rim'];
  
  TFLiteInferenceService({this.inputSize = 640});
  
  @override
  Future<void> loadModel({String? modelPath}) async {
    try {
      debugPrint('📦 加载 TFLite 模型...');
      debugPrint('   输入尺寸: $inputSize');
      
      final result = await _channel.invokeMethod<Map>('loadModel', {
        'modelName': 'best',  // 模型名称（不含扩展名）
        'inputSize': inputSize,
      });
      
      if (result?['success'] == true) {
        _isModelLoaded = true;
        _accelerator = result?['accelerator'] as String? ?? 'CPU';
        debugPrint('✅ TFLite 模型加载成功');
        debugPrint('   加速器: $_accelerator');
      } else {
        throw Exception(result?['error'] ?? '未知错误');
      }
    } catch (e) {
      debugPrint('❌ TFLite 模型加载失败: $e');
      rethrow;
    }
  }
  
  @override
  Future<void> warmupInference() async {
    if (_isWarmedUp) return;
    
    try {
      debugPrint('🔥 TFLite 预热推理引擎...');
      final startTime = DateTime.now();
      
      // 创建测试图像
      final testImageBytes = Uint8List(inputSize * inputSize * 3);
      for (int i = 0; i < testImageBytes.length; i += 3) {
        testImageBytes[i] = 128;
        testImageBytes[i + 1] = 128;
        testImageBytes[i + 2] = 128;
      }
      
      // 预热 3 次
      for (int i = 0; i < 3; i++) {
        await detect(testImageBytes, inputSize, inputSize, confThreshold: 0.9);
      }
      
      _warmupDuration = DateTime.now().difference(startTime).inMilliseconds;
      _isWarmedUp = true;
      
      debugPrint('✅ TFLite 预热完成 [耗时: ${_warmupDuration}ms]');
    } catch (e) {
      debugPrint('⚠️ TFLite 预热失败: $e');
      _isWarmedUp = false;
      rethrow;
    }
  }
  
  @override
  Future<List<Detection>> detect(
    Uint8List imageBytes,
    int width,
    int height, {
    double confThreshold = 0.25,
    double iouThreshold = 0.45,
  }) async {
    if (!_isModelLoaded) {
      throw StateError('模型未加载');
    }
    
    final startTime = DateTime.now();
    
    try {
      // 调用原生 TFLite 推理
      final result = await _channel.invokeMethod<Map>('detect', {
        'imageBytes': imageBytes,
        'width': width,
        'height': height,
        'confThreshold': confThreshold,
        'iouThreshold': iouThreshold,
      });
      
      final elapsed = DateTime.now().difference(startTime).inMilliseconds;
      _recordInferenceTime(elapsed);
      
      if (result?['success'] != true) {
        throw Exception(result?['error'] ?? '推理失败');
      }
      
      // 解析检测结果
      final detectionsData = result?['detections'] as List? ?? [];
      final detections = <Detection>[];
      
      for (final det in detectionsData) {
        if (det is Map) {
          final classId = det['classId'] as int? ?? 0;
          detections.add(Detection(
            classId: classId,
            label: classId < classLabels.length ? classLabels[classId] : 'unknown',
            confidence: (det['confidence'] as num?)?.toDouble() ?? 0,
            boundingBox: ui.Rect.fromLTWH(
              (det['x'] as num?)?.toDouble() ?? 0,
              (det['y'] as num?)?.toDouble() ?? 0,
              (det['width'] as num?)?.toDouble() ?? 0,
              (det['height'] as num?)?.toDouble() ?? 0,
            ),
          ));
        }
      }
      
      return detections;
    } catch (e) {
      debugPrint('❌ TFLite 推理失败: $e');
      rethrow;
    }
  }
  
  void _recordInferenceTime(int milliseconds) {
    _inferenceTimes.add(milliseconds);
    if (_inferenceTimes.length > _maxInferenceHistory) {
      _inferenceTimes.removeAt(0);
    }
  }
  
  @override
  void dispose() {
    _channel.invokeMethod('dispose');
    _isModelLoaded = false;
    _isWarmedUp = false;
    debugPrint('🧹 TFLite 推理服务资源已释放');
  }
}
