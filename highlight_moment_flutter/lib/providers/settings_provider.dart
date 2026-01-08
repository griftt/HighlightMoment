/// 设置管理Provider
/// 管理检测配置参数，支持持久化存储
library;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/detection_models.dart';
import '../services/hardware_acceleration.dart';

class SettingsProvider with ChangeNotifier {
  DetectorConfig _config = const DetectorConfig();
  
  DetectorConfig get config => _config;
  
  SettingsProvider() {
    _loadSettings();
  }
  
  /// 从本地存储加载配置
  Future<void> _loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      
      // 加载硬件加速配置
      final hwAccelEnabled = prefs.getBool('hardwareAcceleration') ?? false;
      final hwAccelConfig = hwAccelEnabled 
          ? HardwareAccelerationConfig.autoConfig()
          : const HardwareAccelerationConfig();
      
      _config = DetectorConfig(
        confThresRim: prefs.getDouble('confThresRim') ?? 0.3,  // 优化: 降低默认篮筐置信度
        confThresBall: prefs.getDouble('confThresBall') ?? 0.4,
        frameSkip: prefs.getInt('frameSkip') ?? 3,
        shotWindow: prefs.getDouble('shotWindow') ?? 2.5,
        goalCooldown: prefs.getDouble('goalCooldown') ?? 3.0,
        inferenceSize: prefs.getInt('inferenceSize') ?? 640,
        debugMode: prefs.getBool('debugMode') ?? false,
        hardwareAcceleration: hwAccelConfig,
      );
      
      notifyListeners();
    } catch (e) {
      debugPrint('加载设置失败: $e');
    }
  }
  
  /// 保存配置到本地存储
  Future<void> _saveSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      
      await prefs.setDouble('confThresRim', _config.confThresRim);
      await prefs.setDouble('confThresBall', _config.confThresBall);
      await prefs.setInt('frameSkip', _config.frameSkip);
      await prefs.setDouble('shotWindow', _config.shotWindow);
      await prefs.setDouble('goalCooldown', _config.goalCooldown);
      await prefs.setInt('inferenceSize', _config.inferenceSize);
      await prefs.setBool('debugMode', _config.debugMode);
      await prefs.setBool('hardwareAcceleration', _config.hardwareAcceleration.enabled);
    } catch (e) {
      debugPrint('保存设置失败: $e');
    }
  }
  
  /// 更新篮筐置信度阈值
  Future<void> updateRimConfidence(double value) async {
    _config = _config.copyWith(confThresRim: value);
    notifyListeners();
    await _saveSettings();
  }
  
  /// 更新篮球置信度阈值
  Future<void> updateBallConfidence(double value) async {
    _config = _config.copyWith(confThresBall: value);
    notifyListeners();
    await _saveSettings();
  }
  
  /// 更新跳帧间隔
  Future<void> updateFrameSkip(int value) async {
    _config = _config.copyWith(frameSkip: value);
    notifyListeners();
    await _saveSettings();
  }
  
  /// 更新进球时间窗口
  Future<void> updateShotWindow(double value) async {
    _config = _config.copyWith(shotWindow: value);
    notifyListeners();
    await _saveSettings();
  }
  
  /// 更新进球冷却时间
  Future<void> updateGoalCooldown(double value) async {
    _config = _config.copyWith(goalCooldown: value);
    notifyListeners();
    await _saveSettings();
  }
  
  /// 更新推理尺寸
  Future<void> updateInferenceSize(int value) async {
    _config = _config.copyWith(inferenceSize: value);
    notifyListeners();
    await _saveSettings();
  }
  
  /// 切换调试模式
  Future<void> toggleDebugMode() async {
    _config = _config.copyWith(debugMode: !_config.debugMode);
    notifyListeners();
    await _saveSettings();
  }
  
  /// 切换硬件加速
  Future<void> toggleHardwareAcceleration() async {
    final currentEnabled = _config.hardwareAcceleration.enabled;
    final newConfig = currentEnabled
        ? const HardwareAccelerationConfig()  // 关闭
        : HardwareAccelerationConfig.autoConfig();  // 开启（自动选择）
    
    _config = _config.copyWith(hardwareAcceleration: newConfig);
    notifyListeners();
    await _saveSettings();
    
    debugPrint('硬件加速已${newConfig.enabled ? "启用" : "禁用"}');
  }
  
  /// 重置为默认配置
  Future<void> resetToDefaults() async {
    _config = const DetectorConfig();
    notifyListeners();
    await _saveSettings();
  }
}
