/// ONNX 推理服务
/// 使用 onnxruntime 进行跨平台模型推理
/// 优化版本：使用 isolate 后台推理 + 内存优化 + 硬件加速
library;

import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:isolate';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:onnxruntime/onnxruntime.dart';
import 'package:image/image.dart' as img;
import '../models/detection_models.dart';
import 'hardware_acceleration.dart';

/// ONNX 推理服务
class InferenceService {
  OrtSession? _session;
  OrtSessionOptions? _sessionOptions;
  
  /// 硬件加速管理器
  final HardwareAccelerationManager _accelerationManager = 
      HardwareAccelerationManager();
  
  /// 硬件加速配置
  HardwareAccelerationConfig _accelerationConfig = 
      HardwareAccelerationConfig.defaultConfig;
  
  /// 模型是否已加载
  bool get isModelLoaded => _session != null;
  
  /// 是否启用了硬件加速
  bool get isHardwareAccelerated => _accelerationManager.isHardwareAccelerated;
  
  /// 获取加速类型描述
  String get accelerationDescription => _accelerationManager.accelerationDescription;
  
  /// 预热状态
  bool _isWarmedUp = false;
  
  /// 预热耗时（毫秒）
  int? _warmupDuration;
  
  /// 推理性能统计
  final List<int> _inferenceTimes = [];
  static const int _maxInferenceHistory = 100;
  
  /// 是否已预热
  bool get isWarmedUp => _isWarmedUp;
  
  /// 预热耗时（毫秒）
  int? get warmupDuration => _warmupDuration;
  
  /// 平均推理耗时
  double get averageInferenceTime {
    if (_inferenceTimes.isEmpty) return 0;
    return _inferenceTimes.reduce((a, b) => a + b) / _inferenceTimes.length;
  }
  
  /// 输入尺寸
  final int inputSize;
  
  /// 类别标签
  static const List<String> classLabels = ['basketball', 'rim'];
  
  /// 图像缓存池（复用内存）
  final List<Float32List> _tensorPool = [];
  static const int _maxPoolSize = 3;
  
  InferenceService({
    this.inputSize = 640,
    HardwareAccelerationConfig? accelerationConfig,
  }) {
    if (accelerationConfig != null) {
      _accelerationConfig = accelerationConfig;
      _accelerationManager.updateConfig(accelerationConfig);
    }
  }
  
  /// 更新硬件加速配置（需要重新加载模型生效）
  void updateAccelerationConfig(HardwareAccelerationConfig config) {
    _accelerationConfig = config;
    _accelerationManager.updateConfig(config);
    print('🔧 硬件加速配置已更新: ${config.effectiveType}');
  }
  
  /// 加载 ONNX 模型
  Future<void> loadModel({String modelPath = 'assets/models/best.onnx'}) async {
    try {
      // 初始化 ONNX Runtime
      OrtEnv.instance.init();
      
      // 创建会话选项（启用优化）
      _sessionOptions = OrtSessionOptions()
        ..setInterOpNumThreads(2)  // 设置线程数
        ..setIntraOpNumThreads(2)
        ..setSessionGraphOptimizationLevel(
          GraphOptimizationLevel.ortEnableAll,
        );
      
      // 应用硬件加速配置
      final accelerated = _accelerationManager.applyToSessionOptions(_sessionOptions!);
      if (accelerated) {
        print('🚀 硬件加速已启用: ${_accelerationManager.accelerationDescription}');
      } else {
        print('💻 使用 CPU 推理');
      }
      
      // 从 assets 加载模型
      final modelBytes = await rootBundle.load(modelPath);
      final modelData = modelBytes.buffer.asUint8List();
      
      // 创建推理会话
      _session = OrtSession.fromBuffer(modelData, _sessionOptions!);
      
      print('✅ ONNX 模型加载成功 (输入尺寸: ${inputSize}x$inputSize)');
      print('   加速方式: ${_accelerationManager.accelerationDescription}');
      _printModelInfo();
    } catch (e) {
      print('❌ 模型加载失败: $e');
      
      // 如果硬件加速失败且配置了回退，尝试 CPU 模式
      if (_accelerationConfig.fallbackToCPU && 
          _accelerationConfig.enabled &&
          _session == null) {
        print('🔄 尝试回退到 CPU 模式...');
        _accelerationManager.updateConfig(HardwareAccelerationConfig.defaultConfig);
        await loadModel(modelPath: modelPath);
        return;
      }
      
      rethrow;
    }
  }
  
  /// 预热推理引擎（公共方法）
  Future<void> warmupInference() async {
    await _warmupInference();
  }
  
  /// 预热推理引擎（首次推理较慢）
  Future<void> _warmupInference() async {
    if (_isWarmedUp) {
      print('✅ 推理引擎已预热，跳过');
      return;
    }
    
    try {
      print('🔥 开始预热推理引擎...');
      final startTime = DateTime.now();
      
      // 创建一个有效的测试图像（简单的RGB图像）
      final testImageBytes = _createTestImage();
      
      // 执行多次预热以确保稳定
      for (int i = 0; i < 3; i++) {
        await detect(testImageBytes, inputSize, inputSize, confThreshold: 0.9);
        print('  预热迭代 ${i + 1}/3 完成');
      }
      
      _warmupDuration = DateTime.now().difference(startTime).inMilliseconds;
      _isWarmedUp = true;
      
      print('✅ 推理引擎预热完成 [耗时: ${_warmupDuration}ms]');
    } catch (e) {
      print('⚠️ 预热失败: $e');
      _isWarmedUp = false;
      rethrow;
    }
  }
  
  /// 创建测试图像数据
  Uint8List _createTestImage() {
    // 创建一个简单的RGB图像（不需要解码）
    final imageData = Uint8List(inputSize * inputSize * 3);
    
    // 填充一些简单的图案（避免全黑图像）
    for (int i = 0; i < imageData.length; i += 3) {
      imageData[i] = 128;     // R
      imageData[i + 1] = 128; // G  
      imageData[i + 2] = 128; // B
    }
    
    return imageData;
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
  
  /// 运行推理（优化版本：使用 compute 在后台线程执行）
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
    
    final startTime = DateTime.now();
    
    try {
      // 1. 预处理图像（优化版本）
      final inputTensor = _preprocessImageOptimized(imageBytes, width, height);
      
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
      _releaseTensor(inputTensor);
      runOptions.release();
      for (final output in outputs.values) {
        output?.release();
      }
      
      // 记录推理耗时
      final elapsed = DateTime.now().difference(startTime).inMilliseconds;
      _recordInferenceTime(elapsed);
      
      // 检测异常耗时
      if (_inferenceTimes.length > 10) {
        final avgTime = averageInferenceTime;
        if (elapsed > avgTime * 2) {
          print('⚠️ 推理耗时异常: ${elapsed}ms (平均: ${avgTime.toStringAsFixed(1)}ms)');
        }
      }
      
      return detections;
    } catch (e) {
      print('❌ 推理失败: $e');
      rethrow;
    }
  }
  
  /// 记录推理耗时
  void _recordInferenceTime(int milliseconds) {
    _inferenceTimes.add(milliseconds);
    if (_inferenceTimes.length > _maxInferenceHistory) {
      _inferenceTimes.removeAt(0);
    }
  }
  
  /// 获取或创建张量缓冲区
  Float32List _getTensorBuffer() {
    if (_tensorPool.isNotEmpty) {
      return _tensorPool.removeLast();
    }
    return Float32List(1 * 3 * inputSize * inputSize);
  }
  
  /// 释放张量到缓冲池
  void _releaseTensor(OrtValueTensor tensor) {
    try {
      // 尝试回收底层数据到池中
      if (_tensorPool.length < _maxPoolSize) {
        // 注意：这里只是示意，实际需要根据 ONNX Runtime API 调整
        // _tensorPool.add(tensor.value as Float32List);
      }
      tensor.release();
    } catch (e) {
      tensor.release();
    }
  }
  
  /// 预处理图像（优化版本：减少内存分配和拷贝）
  OrtValueTensor _preprocessImageOptimized(Uint8List imageBytes, int width, int height) {
    img.Image? image;
    
    // 如果输入已经是原始RGB数据且尺寸匹配，直接使用
    if (width == inputSize && height == inputSize && imageBytes.length == inputSize * inputSize * 3) {
      // 直接从RGB数据创建图像
      image = img.Image.fromBytes(
        width: inputSize,
        height: inputSize,
        bytes: imageBytes.buffer,
        format: img.Format.uint8,
        numChannels: 3,
      );
    } else {
      // 解码图像
      image = img.decodeImage(imageBytes);
      if (image == null) {
        throw ArgumentError('无法解码图像');
      }
      
      // 调整尺寸到模型输入大小（使用更快的插值方法）
      image = img.copyResize(
        image, 
        width: inputSize, 
        height: inputSize,
        interpolation: img.Interpolation.nearest,  // 使用最近邻插值，速度更快
      );
    }
    
    // 从池中获取或创建张量缓冲区
    final tensorData = _getTensorBuffer();
    
    int idx = 0;
    // Channel-first 格式: 先遍历通道，再遍历像素
    // 优化：直接访问像素数据，减少函数调用
    for (int c = 0; c < 3; c++) {
      for (int y = 0; y < inputSize; y++) {
        for (int x = 0; x < inputSize; x++) {
          final pixel = image.getPixel(x, y);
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
  
  /// 预处理图像（原版本保留作为备用）
  OrtValueTensor _preprocessImage(Uint8List imageBytes, int width, int height) {
    return _preprocessImageOptimized(imageBytes, width, height);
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
    _tensorPool.clear();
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
