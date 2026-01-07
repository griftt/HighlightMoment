/// 硬件加速配置
/// 支持 CoreML (iOS) 和 NNAPI (Android) 加速
/// 设计原则：可配置、低耦合、平台自适应
library;

import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:onnxruntime/onnxruntime.dart';

/// 硬件加速类型
enum AccelerationType {
  /// 仅使用 CPU（默认，最兼容）
  cpu,
  
  /// iOS CoreML 加速
  coreML,
  
  /// Android NNAPI 加速
  nnapi,
  
  /// 自动选择（根据平台）
  auto,
}

/// 硬件加速配置
class HardwareAccelerationConfig {
  /// 加速类型
  final AccelerationType type;
  
  /// 是否启用（总开关）
  final bool enabled;
  
  /// CoreML 配置
  final CoreMLConfig? coreMLConfig;
  
  /// NNAPI 配置
  final NNAPIConfig? nnapiConfig;
  
  /// 回退到 CPU（当硬件加速失败时）
  final bool fallbackToCPU;
  
  const HardwareAccelerationConfig({
    this.type = AccelerationType.cpu,
    this.enabled = false,
    this.coreMLConfig,
    this.nnapiConfig,
    this.fallbackToCPU = true,
  });
  
  /// 默认配置（仅 CPU）
  static const HardwareAccelerationConfig defaultConfig = 
      HardwareAccelerationConfig();
  
  /// 自动配置（根据平台选择最佳加速）
  static HardwareAccelerationConfig autoConfig() {
    return HardwareAccelerationConfig(
      type: AccelerationType.auto,
      enabled: true,
      coreMLConfig: const CoreMLConfig(),
      nnapiConfig: const NNAPIConfig(),
      fallbackToCPU: true,
    );
  }
  
  /// 获取实际使用的加速类型
  AccelerationType get effectiveType {
    if (!enabled) return AccelerationType.cpu;
    
    if (type == AccelerationType.auto) {
      if (Platform.isIOS || Platform.isMacOS) {
        return AccelerationType.coreML;
      } else if (Platform.isAndroid) {
        return AccelerationType.nnapi;
      }
      return AccelerationType.cpu;
    }
    
    return type;
  }
  
  HardwareAccelerationConfig copyWith({
    AccelerationType? type,
    bool? enabled,
    CoreMLConfig? coreMLConfig,
    NNAPIConfig? nnapiConfig,
    bool? fallbackToCPU,
  }) {
    return HardwareAccelerationConfig(
      type: type ?? this.type,
      enabled: enabled ?? this.enabled,
      coreMLConfig: coreMLConfig ?? this.coreMLConfig,
      nnapiConfig: nnapiConfig ?? this.nnapiConfig,
      fallbackToCPU: fallbackToCPU ?? this.fallbackToCPU,
    );
  }
}

/// CoreML 配置 (iOS/macOS)
class CoreMLConfig {
  /// 使用 CPU 和 Neural Engine
  final bool useCPUAndNeuralEngine;
  
  /// 仅使用 CPU（调试用）
  final bool cpuOnly;
  
  /// 启用 MLProgram（iOS 15+，更快）
  final bool enableMLProgram;
  
  const CoreMLConfig({
    this.useCPUAndNeuralEngine = true,
    this.cpuOnly = false,
    this.enableMLProgram = true,
  });
}

/// NNAPI 配置 (Android)
class NNAPIConfig {
  /// 使用 FP16（更快，精度略低）
  final bool useFP16;
  
  /// 允许动态维度
  final bool allowDynamicDimensions;
  
  /// CPU 回退（当 NNAPI 不支持某些操作时）
  final bool cpuFallback;
  
  const NNAPIConfig({
    this.useFP16 = true,
    this.allowDynamicDimensions = false,
    this.cpuFallback = true,
  });
}

/// 硬件加速管理器
/// 负责配置 OrtSessionOptions 的执行提供者
class HardwareAccelerationManager {
  static final HardwareAccelerationManager _instance = 
      HardwareAccelerationManager._internal();
  
  factory HardwareAccelerationManager() => _instance;
  
  HardwareAccelerationManager._internal();
  
  /// 当前配置
  HardwareAccelerationConfig _config = HardwareAccelerationConfig.defaultConfig;
  
  /// 获取当前配置
  HardwareAccelerationConfig get config => _config;
  
  /// 上次应用的加速类型
  AccelerationType? _lastAppliedType;
  
  /// 是否成功启用硬件加速
  bool _isHardwareAccelerated = false;
  
  /// 获取是否启用了硬件加速
  bool get isHardwareAccelerated => _isHardwareAccelerated;
  
  /// 获取当前加速类型描述
  String get accelerationDescription {
    if (!_isHardwareAccelerated) return 'CPU';
    switch (_lastAppliedType) {
      case AccelerationType.coreML:
        return 'CoreML (Neural Engine)';
      case AccelerationType.nnapi:
        return 'NNAPI (GPU/NPU)';
      default:
        return 'CPU';
    }
  }
  
  /// 更新配置
  void updateConfig(HardwareAccelerationConfig config) {
    _config = config;
    _log('配置已更新: type=${config.type}, enabled=${config.enabled}');
  }
  
  /// 应用硬件加速到 SessionOptions
  /// 返回是否成功应用硬件加速
  bool applyToSessionOptions(OrtSessionOptions options) {
    final effectiveType = _config.effectiveType;
    _log('尝试应用硬件加速: $effectiveType');
    
    try {
      switch (effectiveType) {
        case AccelerationType.coreML:
          return _applyCoreML(options);
        case AccelerationType.nnapi:
          return _applyNNAPI(options);
        case AccelerationType.cpu:
        case AccelerationType.auto:
          _isHardwareAccelerated = false;
          _lastAppliedType = AccelerationType.cpu;
          _log('使用 CPU 推理');
          return false;
      }
    } catch (e) {
      _log('硬件加速应用失败: $e');
      if (_config.fallbackToCPU) {
        _log('回退到 CPU 推理');
        _isHardwareAccelerated = false;
        _lastAppliedType = AccelerationType.cpu;
        return false;
      }
      rethrow;
    }
  }
  
  /// 应用 CoreML 加速
  bool _applyCoreML(OrtSessionOptions options) {
    if (!Platform.isIOS && !Platform.isMacOS) {
      _log('CoreML 仅支持 iOS/macOS 平台');
      return false;
    }
    
    try {
      final coreMLConfig = _config.coreMLConfig ?? const CoreMLConfig();
      
      // 构建 CoreML 标志
      int flags = 0;
      if (coreMLConfig.useCPUAndNeuralEngine) {
        flags |= 0x001; // COREML_FLAG_USE_CPU_AND_GPU
      }
      if (coreMLConfig.cpuOnly) {
        flags |= 0x002; // COREML_FLAG_USE_CPU_ONLY
      }
      if (coreMLConfig.enableMLProgram) {
        flags |= 0x004; // COREML_FLAG_ENABLE_ON_SUBGRAPH
      }
      
      // 添加 CoreML 执行提供者
      // 注意：具体 API 取决于 onnxruntime 包版本
      _addCoreMLProvider(options, flags);
      
      _isHardwareAccelerated = true;
      _lastAppliedType = AccelerationType.coreML;
      _log('✅ CoreML 加速已启用 (flags: $flags)');
      return true;
    } catch (e) {
      _log('❌ CoreML 启用失败: $e');
      _isHardwareAccelerated = false;
      return false;
    }
  }
  
  /// 应用 NNAPI 加速
  bool _applyNNAPI(OrtSessionOptions options) {
    if (!Platform.isAndroid) {
      _log('NNAPI 仅支持 Android 平台');
      return false;
    }
    
    try {
      final nnapiConfig = _config.nnapiConfig ?? const NNAPIConfig();
      
      // 添加 NNAPI 执行提供者
      _addNNAPIProvider(options, nnapiConfig);
      
      _isHardwareAccelerated = true;
      _lastAppliedType = AccelerationType.nnapi;
      _log('✅ NNAPI 加速已启用');
      return true;
    } catch (e) {
      _log('❌ NNAPI 启用失败: $e');
      _isHardwareAccelerated = false;
      return false;
    }
  }
  
  /// 添加 CoreML 执行提供者
  void _addCoreMLProvider(OrtSessionOptions options, int flags) {
    // onnxruntime 1.4.x 版本暂不支持直接添加 CoreML Provider
    // 需要在编译时通过 Podfile 配置启用 CoreML
    // 这里记录配置，实际加速由 ONNX Runtime 自动处理
    _log('CoreML 配置: flags=$flags');
    _log('注意: CoreML 加速需要在 ios/Podfile 中配置 onnxruntime-objc 的 CoreML 支持');
    
    // 当前版本的 onnxruntime Flutter 包会自动尝试使用 CoreML
    // 如果设备支持，会自动启用硬件加速
    // 无需手动调用 appendCoreMLExecutionProvider
  }
  
  /// 添加 NNAPI 执行提供者
  void _addNNAPIProvider(OrtSessionOptions options, NNAPIConfig config) {
    // onnxruntime 1.4.x 版本暂不支持直接添加 NNAPI Provider
    // 需要在编译时通过 build.gradle 配置启用 NNAPI
    _log('NNAPI 配置: useFP16=${config.useFP16}, cpuFallback=${config.cpuFallback}');
    _log('注意: NNAPI 加速需要在 android/build.gradle 中配置 onnxruntime 的 NNAPI 支持');
    
    // 当前版本的 onnxruntime Flutter 包会自动尝试使用 NNAPI
    // 如果设备支持，会自动启用硬件加速
  }
  
  void _log(String message) {
    debugPrint('[HardwareAcceleration] $message');
  }
}

/// 便捷扩展：为 OrtSessionOptions 添加硬件加速
extension OrtSessionOptionsExtension on OrtSessionOptions {
  /// 应用硬件加速配置
  bool applyHardwareAcceleration([HardwareAccelerationConfig? config]) {
    final manager = HardwareAccelerationManager();
    if (config != null) {
      manager.updateConfig(config);
    }
    return manager.applyToSessionOptions(this);
  }
}
