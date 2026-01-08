/// ONNX 推理服务实现
/// 使用 onnxruntime 进行跨平台模型推理
library;

import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:onnxruntime/onnxruntime.dart';
import 'package:image/image.dart' as img;
import '../../models/detection_models.dart';
import 'inference_service_interface.dart';

/// ONNX 推理服务
class OnnxInferenceService implements IInferenceService {
  OrtSession? _session;
  OrtSessionOptions? _sessionOptions;
  
  @override
  bool get isModelLoaded => _session != null;
  
  bool _isWarmedUp = false;
  int? _warmupDuration;
  
  final List<int> _inferenceTimes = [];
  static const int _maxInferenceHistory = 100;
  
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
  String get accelerationDescription => 'ONNX Runtime (CPU)';
  
  @override
  final int inputSize;
  
  static const List<String> classLabels = ['basketball', 'rim'];
  
  final List<Float32List> _tensorPool = [];
  static const int _maxPoolSize = 3;
  
  OnnxInferenceService({this.inputSize = 640});
  
  @override
  Future<void> loadModel({String? modelPath}) async {
    final path = modelPath ?? 'assets/models/best.onnx';
    
    try {
      OrtEnv.instance.init();
      
      _sessionOptions = OrtSessionOptions()
        ..setInterOpNumThreads(2)
        ..setIntraOpNumThreads(2)
        ..setSessionGraphOptimizationLevel(GraphOptimizationLevel.ortEnableAll);
      
      final modelBytes = await rootBundle.load(path);
      final modelData = modelBytes.buffer.asUint8List();
      
      _session = OrtSession.fromBuffer(modelData, _sessionOptions!);
      
      debugPrint('✅ ONNX 模型加载成功 (输入尺寸: ${inputSize}x$inputSize)');
    } catch (e) {
      debugPrint('❌ ONNX 模型加载失败: $e');
      rethrow;
    }
  }
  
  @override
  Future<void> warmupInference() async {
    if (_isWarmedUp) return;
    
    try {
      debugPrint('🔥 ONNX 预热推理引擎...');
      final startTime = DateTime.now();
      
      final testImageBytes = _createTestImage();
      
      for (int i = 0; i < 3; i++) {
        await detect(testImageBytes, inputSize, inputSize, confThreshold: 0.9);
      }
      
      _warmupDuration = DateTime.now().difference(startTime).inMilliseconds;
      _isWarmedUp = true;
      
      debugPrint('✅ ONNX 预热完成 [耗时: ${_warmupDuration}ms]');
    } catch (e) {
      debugPrint('⚠️ ONNX 预热失败: $e');
      _isWarmedUp = false;
      rethrow;
    }
  }
  
  Uint8List _createTestImage() {
    final imageData = Uint8List(inputSize * inputSize * 3);
    for (int i = 0; i < imageData.length; i += 3) {
      imageData[i] = 128;
      imageData[i + 1] = 128;
      imageData[i + 2] = 128;
    }
    return imageData;
  }
  
  @override
  Future<List<Detection>> detect(
    Uint8List imageBytes,
    int width,
    int height, {
    double confThreshold = 0.25,
    double iouThreshold = 0.45,
  }) async {
    if (_session == null) {
      throw StateError('模型未加载');
    }
    
    final startTime = DateTime.now();
    
    try {
      final inputTensor = _preprocessImage(imageBytes, width, height);
      
      final inputs = {_session!.inputNames.first: inputTensor};
      final runOptions = OrtRunOptions();
      final outputList = await _session!.runAsync(runOptions, inputs);
      
      final outputs = <String, OrtValue?>{};
      if (outputList != null) {
        for (int i = 0; i < outputList.length && i < _session!.outputNames.length; i++) {
          outputs[_session!.outputNames[i]] = outputList[i];
        }
      }
      
      final detections = _postprocessOutput(outputs, width, height, confThreshold, iouThreshold);
      
      inputTensor.release();
      runOptions.release();
      for (final output in outputs.values) {
        output?.release();
      }
      
      final elapsed = DateTime.now().difference(startTime).inMilliseconds;
      _recordInferenceTime(elapsed);
      
      return detections;
    } catch (e) {
      debugPrint('❌ ONNX 推理失败: $e');
      rethrow;
    }
  }
  
  void _recordInferenceTime(int milliseconds) {
    _inferenceTimes.add(milliseconds);
    if (_inferenceTimes.length > _maxInferenceHistory) {
      _inferenceTimes.removeAt(0);
    }
  }
  
  Float32List _getTensorBuffer() {
    if (_tensorPool.isNotEmpty) {
      return _tensorPool.removeLast();
    }
    return Float32List(1 * 3 * inputSize * inputSize);
  }
  
  OrtValueTensor _preprocessImage(Uint8List imageBytes, int width, int height) {
    img.Image? image;
    
    if (width == inputSize && height == inputSize && imageBytes.length == inputSize * inputSize * 3) {
      image = img.Image.fromBytes(
        width: inputSize,
        height: inputSize,
        bytes: imageBytes.buffer,
        format: img.Format.uint8,
        numChannels: 3,
      );
    } else {
      image = img.decodeImage(imageBytes);
      if (image == null) {
        throw ArgumentError('无法解码图像');
      }
      image = img.copyResize(image, width: inputSize, height: inputSize, interpolation: img.Interpolation.nearest);
    }
    
    final tensorData = _getTensorBuffer();
    int idx = 0;
    
    for (int c = 0; c < 3; c++) {
      for (int y = 0; y < inputSize; y++) {
        for (int x = 0; x < inputSize; x++) {
          final pixel = image.getPixel(x, y);
          double value;
          switch (c) {
            case 0: value = pixel.r / 255.0; break;
            case 1: value = pixel.g / 255.0; break;
            case 2: value = pixel.b / 255.0; break;
            default: value = 0;
          }
          tensorData[idx++] = value;
        }
      }
    }
    
    return OrtValueTensor.createTensorWithDataList(tensorData, [1, 3, inputSize, inputSize]);
  }
  
  List<Detection> _postprocessOutput(
    Map<String, OrtValue?> outputs,
    int originalWidth,
    int originalHeight,
    double confThreshold,
    double iouThreshold,
  ) {
    final outputTensor = outputs.values.first;
    if (outputTensor == null) return [];
    
    final outputData = outputTensor.value as List;
    final detections = <Detection>[];
    
    try {
      final rawDetections = _parseYoloOutput(outputData, confThreshold);
      final nmsResults = _nonMaxSuppression(rawDetections, iouThreshold);
      
      for (final det in nmsResults) {
        detections.add(Detection(
          classId: det.classId,
          label: classLabels[det.classId],
          confidence: det.confidence,
          boundingBox: ui.Rect.fromLTWH(
            det.x / inputSize,
            det.y / inputSize,
            det.w / inputSize,
            det.h / inputSize,
          ),
        ));
      }
    } catch (e) {
      debugPrint('⚠️ 解析输出失败: $e');
    }
    
    return detections;
  }
  
  List<_RawDetection> _parseYoloOutput(List outputData, double confThreshold) {
    if (outputData.isEmpty) return [];
    
    final batch = outputData[0];
    if (batch is! List) return [];
    
    final firstRow = batch[0];
    if (firstRow is List && firstRow.length > 1000) {
      return _parseYolov8Format(batch, confThreshold);
    } else {
      return _parseYolov5Format(batch, confThreshold);
    }
  }
  
  List<_RawDetection> _parseYolov8Format(List batch, double confThreshold) {
    final detections = <_RawDetection>[];
    final numFeatures = batch.length;
    if (numFeatures < 6) return detections;
    
    final numBoxes = (batch[0] as List).length;
    final numClasses = numFeatures - 4;
    
    for (int i = 0; i < numBoxes; i++) {
      final cx = (batch[0] as List)[i] as num;
      final cy = (batch[1] as List)[i] as num;
      final w = (batch[2] as List)[i] as num;
      final h = (batch[3] as List)[i] as num;
      
      double maxConf = 0;
      int maxClassId = 0;
      
      for (int c = 0; c < numClasses && c < classLabels.length; c++) {
        final conf = (batch[4 + c] as List)[i] as num;
        if (conf > maxConf) {
          maxConf = conf.toDouble();
          maxClassId = c;
        }
      }
      
      if (maxConf < confThreshold) continue;
      
      detections.add(_RawDetection(
        x: cx.toDouble() - w.toDouble() / 2,
        y: cy.toDouble() - h.toDouble() / 2,
        w: w.toDouble(),
        h: h.toDouble(),
        confidence: maxConf,
        classId: maxClassId,
      ));
    }
    
    return detections;
  }
  
  List<_RawDetection> _parseYolov5Format(List batch, double confThreshold) {
    final detections = <_RawDetection>[];
    
    for (final row in batch) {
      if (row is! List || row.length < 6) continue;
      
      final x = (row[0] as num).toDouble();
      final y = (row[1] as num).toDouble();
      final w = (row[2] as num).toDouble();
      final h = (row[3] as num).toDouble();
      final objConf = (row[4] as num).toDouble();
      
      double maxClassConf = 0;
      int maxClassId = 0;
      
      for (int c = 0; c < classLabels.length && (5 + c) < row.length; c++) {
        final classConf = (row[5 + c] as num).toDouble();
        if (classConf > maxClassConf) {
          maxClassConf = classConf;
          maxClassId = c;
        }
      }
      
      final finalConf = objConf * maxClassConf;
      if (finalConf < confThreshold) continue;
      
      detections.add(_RawDetection(
        x: x - w / 2,
        y: y - h / 2,
        w: w,
        h: h,
        confidence: finalConf,
        classId: maxClassId,
      ));
    }
    
    return detections;
  }
  
  List<_RawDetection> _nonMaxSuppression(List<_RawDetection> detections, double iouThreshold) {
    if (detections.isEmpty) return detections;
    
    detections.sort((a, b) => b.confidence.compareTo(a.confidence));
    
    final results = <_RawDetection>[];
    final suppressed = List.filled(detections.length, false);
    
    for (int i = 0; i < detections.length; i++) {
      if (suppressed[i]) continue;
      results.add(detections[i]);
      
      for (int j = i + 1; j < detections.length; j++) {
        if (suppressed[j]) continue;
        if (detections[i].classId != detections[j].classId) continue;
        
        final iou = _calculateIoU(detections[i], detections[j]);
        if (iou > iouThreshold) {
          suppressed[j] = true;
        }
      }
    }
    
    return results;
  }
  
  double _calculateIoU(_RawDetection a, _RawDetection b) {
    final x1 = a.x.clamp(b.x, b.x + b.w);
    final y1 = a.y.clamp(b.y, b.y + b.h);
    final x2 = (a.x + a.w).clamp(b.x, b.x + b.w);
    final y2 = (a.y + a.h).clamp(b.y, b.y + b.h);
    
    final intersection = (x2 - x1).clamp(0, double.infinity) * (y2 - y1).clamp(0, double.infinity);
    final areaA = a.w * a.h;
    final areaB = b.w * b.h;
    final union = areaA + areaB - intersection;
    
    return union > 0 ? intersection / union : 0;
  }
  
  @override
  void dispose() {
    _session?.release();
    _sessionOptions?.release();
    _session = null;
    _sessionOptions = null;
    _tensorPool.clear();
    debugPrint('🧹 ONNX 推理服务资源已释放');
  }
}

class _RawDetection {
  final double x, y, w, h;
  final double confidence;
  final int classId;
  
  _RawDetection({
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    required this.confidence,
    required this.classId,
  });
}
