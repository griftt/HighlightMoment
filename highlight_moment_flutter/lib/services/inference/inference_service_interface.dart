/// 推理服务抽象接口
/// 定义跨平台推理服务的统一接口
library;

import 'dart:typed_data';
import '../../models/detection_models.dart';

/// 推理服务接口
abstract class IInferenceService {
  /// 模型是否已加载
  bool get isModelLoaded;
  
  /// 是否已预热
  bool get isWarmedUp;
  
  /// 预热耗时（毫秒）
  int? get warmupDuration;
  
  /// 平均推理耗时（毫秒）
  double get averageInferenceTime;
  
  /// 加速方式描述
  String get accelerationDescription;
  
  /// 输入尺寸
  int get inputSize;
  
  /// 加载模型
  Future<void> loadModel({String? modelPath});
  
  /// 预热推理引擎
  Future<void> warmupInference();
  
  /// 运行推理检测
  /// [imageBytes] - 图像数据
  /// [width] - 图像宽度
  /// [height] - 图像高度
  /// [confThreshold] - 置信度阈值
  /// [iouThreshold] - IoU 阈值
  Future<List<Detection>> detect(
    Uint8List imageBytes,
    int width,
    int height, {
    double confThreshold = 0.25,
    double iouThreshold = 0.45,
  });
  
  /// 释放资源
  void dispose();
}

/// 推理服务类型
enum InferenceBackend {
  /// ONNX Runtime (跨平台)
  onnx,
  
  /// CoreML (iOS/macOS)
  coreML,
  
  /// TensorFlow Lite (Android)
  tflite,
}
