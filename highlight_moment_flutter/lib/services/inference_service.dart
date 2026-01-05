/// ONNX 推理服务
/// 使用 onnxruntime 进行跨平台模型推理

import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/services.dart';
import 'package:onnxruntime/onnxruntime.dart';
import 'package:image/image.dart' as img;
import '../models/detection_models.dart';

/// ONNX 推理服务
class InferenceService {
  OrtSession? _session;
  OrtSessionOptions? _sessionOptions;
  
  /// 模型是否已加载
  bool get isModelLoaded => _session != null;
  
  /// 输入尺寸
  final int inputSize;
  
  /// 类别标签
  static const List<String> classLabels = ['basketball', 'rim'];
  
  InferenceService({this.inputSize = 640});
  
  /// 加载 ONNX 模型
  Future<void> loadModel({String modelPath = 'assets/models/best.onnx'}) async {
    try {
      // 初始化 ONNX Runtime
      OrtEnv.instance.init();
      
      // 创建会话选项
      _sessionOptions = OrtSessionOptions();
      
      // 从 assets 加载模型
      final modelBytes = await rootBundle.load(modelPath);
      final modelData = modelBytes.buffer.asUint8List();
      
      // 创建推理会话
      _session = OrtSession.fromBuffer(modelData, _sessionOptions!);
      
      print('✅ ONNX 模型加载成功');
      _printModelInfo();
    } catch (e) {
      print('❌ 模型加载失败: $e');
      rethrow;
    }
  }
  
  /// 打印模型信息
  void _printModelInfo() {
    if (_session == null) return;
    
    print('📊 模型输入:');
    for (final input in _session!.inputNames) {
      print('  - $input');
    }
    
    print('📊 模型输出:');
    for (final output in _session!.outputNames) {
      print('  - $output');
    }
  }
  
  /// 运行推理
  /// [imageBytes] - 图像数据 (RGB 格式)
  /// [width] - 图像宽度
  /// [height] - 图像高度
  /// Returns: 检测结果列表
  Future<List<Detection>> detect(
    Uint8List imageBytes,
    int width,
    int height, {
    double confThreshold = 0.25,
    double iouThreshold = 0.45,
  }) async {
    if (_session == null) {
      throw StateError('模型未加载，请先调用 loadModel()');
    }
    
    try {
      // 1. 预处理图像
      final inputTensor = _preprocessImage(imageBytes, width, height);
      
      // 2. 创建输入
      final inputs = {
        _session!.inputNames.first: inputTensor,
      };
      
      // 3. 运行推理
      final runOptions = OrtRunOptions();
      final outputList = await _session!.runAsync(runOptions, inputs);
      
      // 转换为 Map 格式
      final outputs = <String, OrtValue?>{};
      if (outputList != null) {
        for (int i = 0; i < outputList.length && i < _session!.outputNames.length; i++) {
          outputs[_session!.outputNames[i]] = outputList[i];
        }
      }
      
      // 4. 后处理输出
      final detections = _postprocessOutput(
        outputs,
        width,
        height,
        confThreshold,
        iouThreshold,
      );
      
      // 5. 释放资源
      inputTensor.release();
      runOptions.release();
      for (final output in outputs.values) {
        output?.release();
      }
      
      return detections;
    } catch (e) {
      print('❌ 推理失败: $e');
      rethrow;
    }
  }
  
  /// 预处理图像
  OrtValueTensor _preprocessImage(Uint8List imageBytes, int width, int height) {
    // 解码图像
    final image = img.decodeImage(imageBytes);
    if (image == null) {
      throw ArgumentError('无法解码图像');
    }
    
    // 调整尺寸到模型输入大小
    final resized = img.copyResize(image, width: inputSize, height: inputSize);
    
    // 转换为 Float32 张量 [1, 3, H, W] (NCHW 格式)
    final tensorData = Float32List(1 * 3 * inputSize * inputSize);
    
    int idx = 0;
    // Channel-first 格式: 先遍历通道，再遍历像素
    for (int c = 0; c < 3; c++) {
      for (int y = 0; y < inputSize; y++) {
        for (int x = 0; x < inputSize; x++) {
          final pixel = resized.getPixel(x, y);
          double value;
          switch (c) {
            case 0:
              value = pixel.r / 255.0; // R
              break;
            case 1:
              value = pixel.g / 255.0; // G
              break;
            case 2:
              value = pixel.b / 255.0; // B
              break;
            default:
              value = 0;
          }
          tensorData[idx++] = value;
        }
      }
    }
    
    return OrtValueTensor.createTensorWithDataList(
      tensorData,
      [1, 3, inputSize, inputSize],
    );
  }
  
  /// 后处理模型输出
  List<Detection> _postprocessOutput(
    Map<String, OrtValue?> outputs,
    int originalWidth,
    int originalHeight,
    double confThreshold,
    double iouThreshold,
  ) {
    // 获取输出张量
    final outputTensor = outputs.values.first;
    if (outputTensor == null) return [];
    
    final outputData = outputTensor.value as List;
    
    // YOLO 输出格式: [1, num_classes + 4, num_boxes] 或 [1, num_boxes, num_classes + 4]
    // 需要根据实际模型调整
    final detections = <Detection>[];
    
    // 解析检测结果
    // 假设输出格式为 [1, 84, 8400] (YOLOv8 格式)
    // 或 [1, 8400, 84] 需要转置
    
    try {
      final rawDetections = _parseYoloOutput(outputData, confThreshold);
      
      // NMS 非极大值抑制
      final nmsResults = _nonMaxSuppression(rawDetections, iouThreshold);
      
      // 转换为归一化坐标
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
      print('⚠️ 解析输出失败: $e');
    }
    
    return detections;
  }
  
  /// 解析 YOLO 输出
  List<_RawDetection> _parseYoloOutput(List outputData, double confThreshold) {
    final detections = <_RawDetection>[];
    
    // 尝试解析不同的输出格式
    if (outputData.isEmpty) return detections;
    
    final batch = outputData[0];
    if (batch is! List) return detections;
    
    // 判断输出格式
    // YOLOv8: [1, 84, 8400] -> batch[0] 是 84 个长度为 8400 的数组
    // YOLOv5: [1, 25200, 85] -> batch[0] 是 25200 个长度为 85 的数组
    
    final firstRow = batch[0];
    if (firstRow is List && firstRow.length > 1000) {
      // YOLOv8 格式: [84, 8400]
      return _parseYolov8Format(batch, confThreshold);
    } else {
      // YOLOv5 格式: [num_boxes, 85]
      return _parseYolov5Format(batch, confThreshold);
    }
  }
  
  /// 解析 YOLOv8 格式输出
  List<_RawDetection> _parseYolov8Format(List batch, double confThreshold) {
    final detections = <_RawDetection>[];
    
    final numFeatures = batch.length; // 84 = 4 (bbox) + 80 (classes)
    if (numFeatures < 6) return detections; // 至少需要 4 + 2 个类别
    
    final numBoxes = (batch[0] as List).length;
    final numClasses = numFeatures - 4;
    
    for (int i = 0; i < numBoxes; i++) {
      // 获取边界框 (cx, cy, w, h)
      final cx = (batch[0] as List)[i] as num;
      final cy = (batch[1] as List)[i] as num;
      final w = (batch[2] as List)[i] as num;
      final h = (batch[3] as List)[i] as num;
      
      // 获取类别分数
      double maxConf = 0;
      int maxClassId = 0;
      
      for (int c = 0; c < numClasses && c < classLabels.length; c++) {
        final conf = (batch[4 + c] as List)[i] as num;
        if (conf > maxConf) {
          maxConf = conf.toDouble();
          maxClassId = c;
        }
      }
      
      // 过滤低置信度
      if (maxConf < confThreshold) continue;
      
      // 转换为 x, y, w, h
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
  
  /// 解析 YOLOv5 格式输出
  List<_RawDetection> _parseYolov5Format(List batch, double confThreshold) {
    final detections = <_RawDetection>[];
    
    for (final row in batch) {
      if (row is! List || row.length < 6) continue;
      
      // YOLOv5 格式: [x, y, w, h, obj_conf, class1_conf, class2_conf, ...]
      final x = (row[0] as num).toDouble();
      final y = (row[1] as num).toDouble();
      final w = (row[2] as num).toDouble();
      final h = (row[3] as num).toDouble();
      final objConf = (row[4] as num).toDouble();
      
      // 获取类别分数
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
      
      // 转换中心坐标到左上角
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
  
  /// 非极大值抑制 (NMS)
  List<_RawDetection> _nonMaxSuppression(
    List<_RawDetection> detections,
    double iouThreshold,
  ) {
    if (detections.isEmpty) return detections;
    
    // 按置信度排序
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
  
  /// 计算 IoU (Intersection over Union)
  double _calculateIoU(_RawDetection a, _RawDetection b) {
    final x1 = a.x.clamp(b.x, b.x + b.w);
    final y1 = a.y.clamp(b.y, b.y + b.h);
    final x2 = (a.x + a.w).clamp(b.x, b.x + b.w);
    final y2 = (a.y + a.h).clamp(b.y, b.y + b.h);
    
    final intersection = (x2 - x1).clamp(0, double.infinity) *
        (y2 - y1).clamp(0, double.infinity);
    
    final areaA = a.w * a.h;
    final areaB = b.w * b.h;
    final union = areaA + areaB - intersection;
    
    return union > 0 ? intersection / union : 0;
  }
  
  /// 释放资源
  void dispose() {
    _session?.release();
    _sessionOptions?.release();
    _session = null;
    _sessionOptions = null;
    print('🧹 推理服务资源已释放');
  }
}

/// 原始检测结果（内部使用）
class _RawDetection {
  final double x;
  final double y;
  final double w;
  final double h;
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
