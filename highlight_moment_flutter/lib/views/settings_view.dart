/// 设置页面
/// 展示和配置所有检测参数
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/settings_provider.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/common/app_card.dart';
import '../widgets/common/app_button.dart';

class SettingsView extends StatelessWidget {
  const SettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('检测参数设置'),
        actions: [
          AppIconButton(
            icon: Icons.refresh,
            onPressed: () => _showResetDialog(context),
            tooltip: '重置为默认值',
          ),
          const SizedBox(width: AppSizes.spacingM),
        ],
      ),
      body: Consumer<SettingsProvider>(
        builder: (context, settings, child) {
          return ListView(
            padding: const EdgeInsets.all(AppSizes.spacingL),
            children: [
              // 校准参数
              _buildSectionHeader(context, '校准参数', Icons.tune, AppColors.warningAmber),
              _buildRimConfidenceSlider(context, settings),
              
              const SizedBox(height: AppSizes.spacingXL),
              
              // 检测参数
              _buildSectionHeader(context, '检测参数', Icons.sports_basketball, AppColors.primaryOrange),
              _buildBallConfidenceSlider(context, settings),
              const SizedBox(height: AppSizes.spacingM),
              _buildFrameSkipSlider(context, settings),
              
              const SizedBox(height: AppSizes.spacingXL),
              
              // 进球判定参数
              _buildSectionHeader(context, '进球判定', Icons.sports_score, AppColors.successGreen),
              _buildShotWindowSlider(context, settings),
              const SizedBox(height: AppSizes.spacingM),
              _buildGoalCooldownSlider(context, settings),
              
              const SizedBox(height: AppSizes.spacingXL),
              
              // 高级选项
              _buildSectionHeader(context, '高级选项', Icons.settings_applications, AppColors.clipPurple),
              _buildFixedCameraSwitch(context, settings),
              
              const SizedBox(height: AppSizes.spacingXL),
              
              // 检测时间范围
              _buildSectionHeader(context, '检测时间范围', Icons.access_time, AppColors.infoBlue),
              _buildTimeRangeSection(context, settings),
              
              const SizedBox(height: AppSizes.spacingXL),
              
              // 参数说明
              _buildParameterInfo(context),
            ],
          );
        },
      ),
    );
  }
  
  /// 构建分段标题
  Widget _buildSectionHeader(BuildContext context, String title, IconData icon, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSizes.spacingL),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(AppSizes.spacingM),
            decoration: BoxDecoration(
              color: color.withOpacity(0.1),
              borderRadius: BorderRadius.circular(AppSizes.radiusM),
            ),
            child: Icon(icon, color: color, size: 24),
          ),
          const SizedBox(width: AppSizes.spacingL),
          Text(
            title,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: color,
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
  
  /// 固定机位开关
  Widget _buildFixedCameraSwitch(BuildContext context, SettingsProvider settings) {
    final isFixed = settings.config.fixedCamera;
    
    return AppCard(
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(AppSizes.spacingM),
            decoration: BoxDecoration(
              color: AppColors.infoBlue.withOpacity(0.1),
              borderRadius: BorderRadius.circular(AppSizes.radiusM),
            ),
            child: Icon(
              isFixed ? Icons.videocam : Icons.videocam_off,
              color: AppColors.infoBlue,
              size: 24,
            ),
          ),
          const SizedBox(width: AppSizes.spacingL),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      '固定机位',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (isFixed) ...[
                      const SizedBox(width: AppSizes.spacingS),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.infoBlue,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text(
                          '稳定',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: AppSizes.spacingXS),
                Text(
                  isFixed 
                      ? '校准锁定篮筐位置，适合三脚架/固定拍摄'
                      : '跳过校准，每帧实时检测篮筐（手持/移动）',
                  style: TextStyle(
                    fontSize: 13,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            value: isFixed,
            onChanged: (value) => settings.toggleFixedCamera(),
            activeColor: AppColors.infoBlue,
          ),
        ],
      ),
    );
  }
  
  /// 检测时间范围设置区域
  Widget _buildTimeRangeSection(BuildContext context, SettingsProvider settings) {
    final isEnabled = settings.config.enableTimeRange;
    final startTime = settings.config.detectionStartTime;
    final endTime = settings.config.detectionEndTime;
    
    // 计算总时长(秒)
    final duration = (endTime != null && startTime != null) 
        ? (endTime - startTime)
        : 0.0;
    final isValidDuration = duration >= 10.0;
    
    return Column(
      children: [
        // 启用开关
        AppCard(
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      AppColors.infoBlue.withOpacity(0.15),
                      AppColors.infoBlue.withOpacity(0.05),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(AppSizes.radiusM),
                ),
                child: Icon(
                  isEnabled ? Icons.timer : Icons.timer_off,
                  color: AppColors.infoBlue,
                  size: 24,
                ),
              ),
              const SizedBox(width: AppSizes.spacingL),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text(
                          '限制检测范围',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (isEnabled) ...[
                          const SizedBox(width: AppSizes.spacingS),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.infoBlue,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              '已启用',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isEnabled 
                          ? '只检测指定时间范围内的进球'
                          : '检测整个视频',
                      style: TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: isEnabled,
                onChanged: (value) => settings.toggleTimeRange(),
                activeColor: AppColors.infoBlue,
              ),
            ],
          ),
        ),
        
        // 时间输入区域（仅在启用时显示）
        if (isEnabled) ...[
          const SizedBox(height: AppSizes.spacingM),
          _buildTimeInputCard(
            context: context,
            title: '开始时间',
            subtitle: '从视频的哪个时间点开始检测 (格式: mm:ss)',
            icon: Icons.play_circle_outline,
            value: startTime,
            onChanged: (value) => settings.updateDetectionStartTime(value),
          ),
          const SizedBox(height: AppSizes.spacingM),
          _buildTimeInputCard(
            context: context,
            title: '结束时间',
            subtitle: '检测到视频的哪个时间点 (格式: mm:ss)',
            icon: Icons.stop_circle_outlined,
            value: endTime,
            onChanged: (value) => settings.updateDetectionEndTime(value),
          ),
          
          // 时长验证提示
          const SizedBox(height: AppSizes.spacingM),
          if (startTime != null && endTime != null)
            AppCard(
              backgroundColor: isValidDuration 
                  ? AppColors.successGreen.withOpacity(0.05)
                  : AppColors.errorRed.withOpacity(0.05),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: AppSizes.spacingM,
                  horizontal: AppSizes.spacingL,
                ),
                child: Row(
                  children: [
                    Icon(
                      isValidDuration ? Icons.check_circle : Icons.error,
                      color: isValidDuration ? AppColors.successGreen : AppColors.errorRed,
                      size: 20,
                    ),
                    const SizedBox(width: AppSizes.spacingM),
                    Expanded(
                      child: Text(
                        isValidDuration
                            ? '总时长: ${duration.toStringAsFixed(0)}秒 ✓ 符合要求'
                            : '总时长: ${duration.toStringAsFixed(0)}秒 ✗ 必须≥ 10秒',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: isValidDuration ? AppColors.successGreen : AppColors.errorRed,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
  
  /// 时间输入卡片 (mm:ss 格式)
  Widget _buildTimeInputCard({
    required BuildContext context,
    required String title,
    required String subtitle,
    required IconData icon,
    required double? value,
    required ValueChanged<double?> onChanged,
  }) {
    // 将秒转换为 mm:ss 格式
    String formatTime(double? seconds) {
      if (seconds == null) return '00:00';
      final min = (seconds / 60).floor();
      final sec = (seconds % 60).floor();
      return '${min.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
    }
    
    final TextEditingController controller = TextEditingController(
      text: formatTime(value),
    );
    
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // 图标
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      AppColors.infoBlue.withOpacity(0.15),
                      AppColors.infoBlue.withOpacity(0.05),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(AppSizes.radiusM),
                  border: Border.all(
                    color: AppColors.infoBlue.withOpacity(0.2),
                    width: 1.5,
                  ),
                ),
                child: Icon(icon, color: AppColors.infoBlue, size: 24),
              ),
              const SizedBox(width: AppSizes.spacingM),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSizes.spacingL),
          // 时间输入框
          Container(
            height: 64,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  AppColors.backgroundLight,
                  Colors.white,
                ],
              ),
              borderRadius: BorderRadius.circular(AppSizes.radiusM),
              border: Border.all(
                color: AppColors.infoBlue.withOpacity(0.3),
                width: 2,
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.infoBlue.withOpacity(0.1),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: TextField(
              controller: controller,
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              style: const TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
                letterSpacing: 2,
              ),
              decoration: InputDecoration(
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(
                  vertical: AppSizes.spacingM,
                ),
                hintText: '00:00',
                hintStyle: TextStyle(
                  color: AppColors.textSecondary.withOpacity(0.3),
                  fontWeight: FontWeight.bold,
                ),
              ),
              onChanged: (text) {
                // 解析 mm:ss 格式
                final parts = text.split(':');
                if (parts.length == 2) {
                  final minutes = int.tryParse(parts[0]);
                  final seconds = int.tryParse(parts[1]);
                  if (minutes != null && seconds != null && seconds < 60) {
                    final totalSeconds = minutes * 60 + seconds;
                    onChanged(totalSeconds.toDouble());
                  }
                }
              },
              onSubmitted: (text) {
                // 验证并格式化输入
                final parts = text.split(':');
                if (parts.length == 2) {
                  var minutes = int.tryParse(parts[0]) ?? 0;
                  var seconds = int.tryParse(parts[1]) ?? 0;
                  
                  // 验证范围
                  if (seconds >= 60) {
                    minutes += seconds ~/ 60;
                    seconds = seconds % 60;
                  }
                  
                  final totalSeconds = minutes * 60 + seconds;
                  onChanged(totalSeconds.toDouble());
                  controller.text = formatTime(totalSeconds.toDouble());
                } else {
                  // 格式错误，恢复原值
                  controller.text = formatTime(value);
                }
              },
            ),
          ),
          const SizedBox(height: AppSizes.spacingS),
          Center(
            child: Text(
              '格式: 分钟:秒钟 (例如: 01:30)',
              style: TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        ],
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
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSizes.spacingM,
                  vertical: AppSizes.spacingS,
                ),
                decoration: BoxDecoration(
                  color: AppColors.primaryOrange.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(AppSizes.radiusM),
                ),
                child: Text(
                  isInteger 
                      ? '${value.toInt()}$unit'
                      : '${value.toStringAsFixed(1)}$unit',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryOrange,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSizes.spacingS),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 13,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: AppSizes.spacingM),
          Slider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
            thumbColor: AppColors.primaryOrange,
            activeColor: AppColors.primaryOrange,
            inactiveColor: AppColors.primaryOrange.withAlpha(51),
          ),
        ],
      ),
    );
  }
  
  /// 参数说明
  Widget _buildParameterInfo(BuildContext context) {
    return AppCard(
      backgroundColor: AppColors.infoBlue.withOpacity(0.05),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(AppSizes.spacingS),
                decoration: BoxDecoration(
                  color: AppColors.infoBlue.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(AppSizes.radiusS),
                ),
                child: Icon(
                  Icons.info_outline,
                  color: AppColors.infoBlue,
                  size: 20,
                ),
              ),
              const SizedBox(width: AppSizes.spacingM),
              Text(
                '参数调整建议',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: AppColors.infoBlue,
                ),
              ),
            ],
          ),
          
          const SizedBox(height: AppSizes.spacingL),
          
          // 性能优化提示
          Container(
            padding: const EdgeInsets.all(AppSizes.spacingL),
            decoration: BoxDecoration(
              color: AppColors.primaryOrange.withOpacity(0.1),
              borderRadius: BorderRadius.circular(AppSizes.radiusM),
              border: Border.all(
                color: AppColors.primaryOrange.withOpacity(0.3),
                width: 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.speed,
                      color: AppColors.primaryOrange,
                      size: 18,
                    ),
                    const SizedBox(width: AppSizes.spacingS),
                    Text(
                      '跳帧配置建议',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: AppColors.primaryOrange,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSizes.spacingM),
                _buildInfoItem('高端设备: 跳帧 3', AppColors.primaryOrange),
                _buildInfoItem('中端设备: 跳帧 5', AppColors.primaryOrange),
                _buildInfoItem('低端设备: 跳帧 8', AppColors.primaryOrange),
              ],
            ),
          ),
          
          const SizedBox(height: AppSizes.spacingL),
          
          // 通用建议
          _buildInfoItem('• 光线较暗时，可适当降低置信度阈值', AppColors.textPrimary),
          _buildInfoItem('• 帧率高的视频可适当增大跳帧间隔以加快处理', AppColors.textPrimary),
          _buildInfoItem('• 进球时间窗口建议保持在 2-3 秒之间', AppColors.textPrimary),
          
          const SizedBox(height: AppSizes.spacingM),
          
          Container(
            padding: const EdgeInsets.all(AppSizes.spacingM),
            decoration: BoxDecoration(
              color: AppColors.successGreen.withOpacity(0.1),
              borderRadius: BorderRadius.circular(AppSizes.radiusM),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.rocket_launch,
                  color: AppColors.successGreen,
                  size: 16,
                ),
                const SizedBox(width: AppSizes.spacingS),
                Text(
                  'v1.0.0 性能优化：处理速度提升 50-70%',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: AppColors.successGreen,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
  
  Widget _buildInfoItem(String text, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSizes.spacingS),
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
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSizes.radiusL),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(AppSizes.spacingS),
              decoration: BoxDecoration(
                color: AppColors.warningAmber.withOpacity(0.1),
                borderRadius: BorderRadius.circular(AppSizes.radiusS),
              ),
              child: const Icon(
                Icons.refresh,
                color: AppColors.warningAmber,
                size: 20,
              ),
            ),
            const SizedBox(width: AppSizes.spacingM),
            const Text('重置参数'),
          ],
        ),
        content: const Text('确定要将所有参数重置为默认值吗？'),
        actions: [
          AppOutlinedButton(
            text: '取消',
            onPressed: () => Navigator.pop(context),
            size: ButtonSize.small,
          ),
          const SizedBox(width: AppSizes.spacingM),
          AppButton(
            text: '确定',
            onPressed: () {
              context.read<SettingsProvider>().resetToDefaults();
              Navigator.pop(context);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: const Row(
                    children: [
                      Icon(Icons.check_circle, color: Colors.white),
                      SizedBox(width: AppSizes.spacingM),
                      Text('参数已重置为默认值'),
                    ],
                  ),
                  backgroundColor: AppColors.successGreen,
                  behavior: SnackBarBehavior.floating,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppSizes.radiusM),
                  ),
                  duration: const Duration(seconds: 2),
                ),
              );
            },
            size: ButtonSize.small,
          ),
        ],
      ),
    );
  }
}
