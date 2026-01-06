/// 设置页面
/// 展示和配置所有检测参数
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/settings_provider.dart';

class SettingsView extends StatelessWidget {
  const SettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('检测参数设置'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () => _showResetDialog(context),
            tooltip: '重置为默认值',
          ),
        ],
      ),
      body: Consumer<SettingsProvider>(
        builder: (context, settings, child) {
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // 校准参数
              _buildSectionHeader('校准参数', Icons.tune),
              _buildRimConfidenceSlider(context, settings),
              const SizedBox(height: 8),
              _buildInferenceSizeSelector(context, settings),
              
              const Divider(height: 40),
              
              // 检测参数
              _buildSectionHeader('检测参数', Icons.sports_basketball),
              _buildBallConfidenceSlider(context, settings),
              const SizedBox(height: 8),
              _buildFrameSkipSlider(context, settings),
              
              const Divider(height: 40),
              
              // 进球判定参数
              _buildSectionHeader('进球判定', Icons.sports_score),
              _buildShotWindowSlider(context, settings),
              const SizedBox(height: 8),
              _buildGoalCooldownSlider(context, settings),
              
              const Divider(height: 40),
              
              // 高级选项
              _buildSectionHeader('高级选项', Icons.settings_applications),
              _buildDebugModeSwitch(context, settings),
              
              const SizedBox(height: 24),
              
              // 参数说明
              _buildParameterInfo(),
            ],
          );
        },
      ),
    );
  }
  
  /// 构建分段标题
  Widget _buildSectionHeader(String title, IconData icon) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12, top: 8),
      child: Row(
        children: [
          Icon(icon, color: Colors.orange, size: 24),
          const SizedBox(width: 8),
          Text(
            title,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: Colors.black87,
            ),
          ),
        ],
      ),
    );
  }
  
  /// 篮筐置信度阈值滑块
  Widget _buildRimConfidenceSlider(BuildContext context, SettingsProvider settings) {
    return _buildSliderCard(
      title: '篮筐置信度阈值',
      value: settings.config.confThresRim,
      min: 0.1,
      max: 0.9,
      divisions: 16,
      onChanged: (value) => settings.updateRimConfidence(value),
      subtitle: '校准阶段识别篮筐的最低置信度',
      unit: '',
    );
  }
  
  /// 篮球置信度阈值滑块
  Widget _buildBallConfidenceSlider(BuildContext context, SettingsProvider settings) {
    return _buildSliderCard(
      title: '篮球置信度阈值',
      value: settings.config.confThresBall,
      min: 0.1,
      max: 0.9,
      divisions: 16,
      onChanged: (value) => settings.updateBallConfidence(value),
      subtitle: '检测阶段识别篮球的最低置信度',
      unit: '',
    );
  }
  
  /// 跳帧间隔滑块
  Widget _buildFrameSkipSlider(BuildContext context, SettingsProvider settings) {
    return _buildSliderCard(
      title: '跳帧间隔',
      value: settings.config.frameSkip.toDouble(),
      min: 1,
      max: 10,
      divisions: 9,
      onChanged: (value) => settings.updateFrameSkip(value.toInt()),
      subtitle: '每N帧处理一次，值越大处理速度越快',
      unit: '帧',
      isInteger: true,
    );
  }
  
  /// 进球时间窗口滑块
  Widget _buildShotWindowSlider(BuildContext context, SettingsProvider settings) {
    return _buildSliderCard(
      title: '进球时间窗口',
      value: settings.config.shotWindow,
      min: 1.0,
      max: 5.0,
      divisions: 8,
      onChanged: (value) => settings.updateShotWindow(value),
      subtitle: '判定进球的时间窗口（从接触篮筐到进框的最大时间）',
      unit: '秒',
    );
  }
  
  /// 进球冷却时间滑块
  Widget _buildGoalCooldownSlider(BuildContext context, SettingsProvider settings) {
    return _buildSliderCard(
      title: '进球冷却时间',
      value: settings.config.goalCooldown,
      min: 1.0,
      max: 10.0,
      divisions: 18,
      onChanged: (value) => settings.updateGoalCooldown(value),
      subtitle: '两次进球检测的最小时间间隔，防止重复检测',
      unit: '秒',
    );
  }
  
  /// 推理尺寸选择器
  Widget _buildInferenceSizeSelector(BuildContext context, SettingsProvider settings) {
    final sizes = [320, 480, 640, 800];
    
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '推理输入尺寸',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '模型输入图像尺寸，越大越精确但速度越慢',
              style: TextStyle(
                fontSize: 13,
                color: Colors.grey.shade600,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: sizes.map((size) {
                final isSelected = settings.config.inferenceSize == size;
                return ChoiceChip(
                  label: Text('${size}px'),
                  selected: isSelected,
                  onSelected: (selected) {
                    if (selected) {
                      settings.updateInferenceSize(size);
                    }
                  },
                  selectedColor: Colors.orange,
                  labelStyle: TextStyle(
                    color: isSelected ? Colors.white : Colors.black87,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }
  
  /// 调试模式开关
  Widget _buildDebugModeSwitch(BuildContext context, SettingsProvider settings) {
    return Card(
      child: SwitchListTile(
        title: const Text(
          '调试模式',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: const Text('开启后会在控制台输出详细日志'),
        value: settings.config.debugMode,
        onChanged: (value) => settings.toggleDebugMode(),
        activeThumbColor: Colors.orange,
      ),
    );
  }
  
  /// 通用滑块卡片
  Widget _buildSliderCard({
    required String title,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
    required String subtitle,
    required String unit,
    bool isInteger = false,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade50,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    isInteger 
                        ? '${value.toInt()}$unit'
                        : '${value.toStringAsFixed(1)}$unit',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: Colors.orange,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: TextStyle(
                fontSize: 13,
                color: Colors.grey.shade600,
              ),
            ),
            Slider(
              value: value,
              min: min,
              max: max,
              divisions: divisions,
              onChanged: onChanged,
              activeColor: Colors.orange,
            ),
          ],
        ),
      ),
    );
  }
  
  /// 参数说明
  Widget _buildParameterInfo() {
    return Card(
      color: Colors.blue.shade50,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.info_outline, color: Colors.blue.shade700),
                const SizedBox(width: 8),
                Text(
                  '参数调整建议',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Colors.blue.shade900,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            
            // 性能优化提示
            Container(
              padding: const EdgeInsets.all(12),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: Colors.orange.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.orange.shade200),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.speed, color: Colors.orange.shade700, size: 18),
                      const SizedBox(width: 6),
                      Text(
                        '设备性能配置建议',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: Colors.orange.shade900,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _buildInfoItem('高端设备: 推理尺寸 640px, 跳帧 3', Colors.orange.shade900),
                  _buildInfoItem('中端设备: 推理尺寸 480px, 跳帧 5', Colors.orange.shade900),
                  _buildInfoItem('低端设备: 推理尺寸 320px, 跳帧 8', Colors.orange.shade900),
                ],
              ),
            ),
            
            // 通用建议
            _buildInfoItem('• 光线较暗时，可适当降低置信度阈值', Colors.blue.shade900),
            _buildInfoItem('• 视频清晰度高时，可提高推理尺寸以获得更好效果', Colors.blue.shade900),
            _buildInfoItem('• 帧率高的视频可适当增大跳帧间隔以加快处理', Colors.blue.shade900),
            _buildInfoItem('• 进球时间窗口建议保持在 2-3 秒之间', Colors.blue.shade900),
            
            const SizedBox(height: 8),
            Text(
              '💡 v1.1.0 性能优化：处理速度提升 50-70%',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: Colors.green.shade700,
              ),
            ),
          ],
        ),
      ),
    );
  }
  
  Widget _buildInfoItem(String text, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          color: color,
          height: 1.4,
        ),
      ),
    );
  }
  
  /// 显示重置确认对话框
  void _showResetDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重置参数'),
        content: const Text('确定要将所有参数重置为默认值吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              context.read<SettingsProvider>().resetToDefaults();
              Navigator.pop(context);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('参数已重置为默认值'),
                  duration: Duration(seconds: 2),
                ),
              );
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }
}
