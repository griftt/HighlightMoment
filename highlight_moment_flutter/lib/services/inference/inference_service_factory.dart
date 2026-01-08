/// 推理服务工厂
/// 根据平台创建对应的推理服务实现
library;

import 'dart:io';
import 'inference_service_interface.dart';
import 'onnx_inference_service.dart';
import 'coreml_inference_service.dart';
import 'tflite_inference_service.dart';

/// 推理服务工厂
class InferenceServiceFactory {
  /// 创建推理服务
  /// [preferNative] - 是否优先使用原生加速（CoreML/TFLite）
  /// [inputSize] - 模型输入尺寸
  static IInferenceService create({
    bool preferNative = true,
    int inputSize = 640,
  }) {
    if (preferNative) {
      if (Platform.isIOS || Platform.isMacOS) {
        return CoreMLInferenceService(inputSize: inputSize);
      }
      if (Platform.isAndroid) {
        return TFLiteInferenceService(inputSize: inputSize);
      }
    }
    
    // 默认使用 ONNX
    return OnnxInferenceService(inputSize: inputSize);
  }
  
  /// 获取当前平台推荐的后端
  static InferenceBackend get recommendedBackend {
    if (Platform.isIOS || Platform.isMacOS) {
      return InferenceBackend.coreML;
    }
    if (Platform.isAndroid) {
      return InferenceBackend.tflite;
    }
    return InferenceBackend.onnx;
  }
  
  /// 获取当前平台支持的后端列表
  static List<InferenceBackend> get supportedBackends {
    final backends = <InferenceBackend>[InferenceBackend.onnx];
    
    if (Platform.isIOS || Platform.isMacOS) {
      backends.add(InferenceBackend.coreML);
    }
    if (Platform.isAndroid) {
      backends.add(InferenceBackend.tflite);
    }
    
    return backends;
  }
}
