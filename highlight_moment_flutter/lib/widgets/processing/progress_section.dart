/// 视频分析进度区域组件
library;

import 'package:flutter/material.dart';
import '../../models/detection_models.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../common/step_progress.dart';

/// 进度区域
class ProgressSection extends StatelessWidget {
  final AnalysisProgress progress;
  
  const ProgressSection({
    super.key,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // 主要状态卡片
        _buildMainStatusCard(context),
        
        const SizedBox(height: AppSizes.spacingL),
        
        // 统计信息卡片
        _buildStatsCard(context),
        
        const SizedBox(height: AppSizes.spacingL),
        
        // 如果是分析过程中的状态，显示详细步骤进度
        if (_shouldShowStepProgress())
          _buildStepProgressCard(context),
      ],
    );
  }
  
  /// 构建主要状态卡片
  Widget _buildMainStatusCard(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSizes.spacingXL),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            _getStateColor().withOpacity(0.1),
            _getStateColor().withOpacity(0.05),
          ],
        ),
        borderRadius: BorderRadius.circular(AppSizes.radiusL),
        border: Border.all(
          color: _getStateColor().withOpacity(0.2),
          width: 1,
        ),
      ),
      child: Column(
        children: [
          // 状态图标
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              color: _getStateColor(),
              borderRadius: BorderRadius.circular(40),
              boxShadow: [
                BoxShadow(
                  color: _getStateColor().withOpacity(0.3),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Icon(
              _getStateIcon(),
              size: 40,
              color: Colors.white,
            ),
          ),
          
          const SizedBox(height: AppSizes.spacingL),
          
          // 状态标题
          Text(
            _getStateTitle(),
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              color: _getStateColor(),
              fontWeight: FontWeight.bold,
            ),
          ),
          
          const SizedBox(height: AppSizes.spacingS),
          
          // 状态消息
          Text(
            progress.message,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          
          const SizedBox(height: AppSizes.spacingL),
          
          // 进度条
          Container(
            height: 8,
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.3),
              borderRadius: BorderRadius.circular(4),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress.progress,
                minHeight: 8,
                backgroundColor: Colors.transparent,
                valueColor: AlwaysStoppedAnimation<Color>(_getStateColor()),
              ),
            ),
          ),
          
          const SizedBox(height: AppSizes.spacingS),
          
          // 进度百分比
          Text(
            '${(progress.progress * 100).toStringAsFixed(1)}%',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: _getStateColor(),
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
  
  /// 构建统计信息卡片
  Widget _buildStatsCard(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(AppSizes.spacingL),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(AppSizes.radiusL),
              boxShadow: AppColors.cardShadow,
            ),
            child: Column(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: AppColors.successGreen.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: const Icon(
                    Icons.sports_basketball,
                    color: AppColors.successGreen,
                    size: 24,
                  ),
                ),
                const SizedBox(height: AppSizes.spacingM),
                Text(
                  '${progress.goalsDetected}',
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    color: AppColors.successGreen,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: AppSizes.spacingXS),
                Text(
                  '进球',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
        
        const SizedBox(width: AppSizes.spacingL),
        
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(AppSizes.spacingL),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(AppSizes.radiusL),
              boxShadow: AppColors.cardShadow,
            ),
            child: Column(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: AppColors.infoBlue.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: const Icon(
                    Icons.movie,
                    color: AppColors.infoBlue,
                    size: 24,
                  ),
                ),
                const SizedBox(height: AppSizes.spacingM),
                Text(
                  progress.totalFrames > 0 
                      ? '${progress.currentFrame}/${progress.totalFrames}'
                      : progress.state == AnalysisState.idle 
                          ? '等待开始'
                          : '准备中...',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: AppColors.infoBlue,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: AppSizes.spacingXS),
                Text(
                  '帧数',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
  
  /// 构建步骤进度卡片
  Widget _buildStepProgressCard(BuildContext context) {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 400),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppSizes.radiusL),
        boxShadow: AppColors.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 标题
          Padding(
            padding: const EdgeInsets.all(AppSizes.spacingL),
            child: Row(
              children: [
                Icon(
                  Icons.list_alt,
                  color: AppColors.primaryOrange,
                  size: 24,
                ),
                const SizedBox(width: AppSizes.spacingM),
                Text(
                  '详细进度',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          
          // 分割线
          Divider(
            height: 1,
            color: AppColors.dividerColor,
          ),
          
          // 步骤列表
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSizes.spacingL),
              child: StepProgress(
                currentState: progress.state,
                progress: progress.progress,
                message: progress.message,
              ),
            ),
          ),
        ],
      ),
    );
  }
  
  /// 是否应该显示详细步骤进度
  bool _shouldShowStepProgress() {
    return progress.state != AnalysisState.idle &&
           progress.state != AnalysisState.completed &&
           progress.state != AnalysisState.error;
  }
  
  IconData _getStateIcon() {
    switch (progress.state) {
      case AnalysisState.verifyingService:
        return Icons.verified_user;
      case AnalysisState.loadingModel:
        return Icons.download;
      case AnalysisState.warmingUpEngine:
        return Icons.rocket_launch;
      case AnalysisState.extractingVideoInfo:
        return Icons.info;
      case AnalysisState.preparingTempDir:
        return Icons.folder;
      case AnalysisState.extractingFrames:
        return Icons.movie_filter;
      case AnalysisState.calibrating:
        return Icons.tune;
      case AnalysisState.analyzing:
        return Icons.analytics;
      case AnalysisState.generatingClips:
        return Icons.content_cut;
      case AnalysisState.cleaningUp:
        return Icons.cleaning_services;
      case AnalysisState.completed:
        return Icons.check_circle;
      case AnalysisState.error:
        return Icons.error;
      default:
        return Icons.hourglass_empty;
    }
  }
  
  String _getStateTitle() {
    switch (progress.state) {
      case AnalysisState.verifyingService:
        return '验证服务';
      case AnalysisState.loadingModel:
        return '加载模型';
      case AnalysisState.warmingUpEngine:
        return '预热引擎';
      case AnalysisState.extractingVideoInfo:
        return '解析视频';
      case AnalysisState.preparingTempDir:
        return '准备环境';
      case AnalysisState.extractingFrames:
        return '提取帧';
      case AnalysisState.calibrating:
        return '校准中';
      case AnalysisState.analyzing:
        return '分析中';
      case AnalysisState.generatingClips:
        return '生成剪辑';
      case AnalysisState.cleaningUp:
        return '清理中';
      case AnalysisState.completed:
        return '分析完成';
      case AnalysisState.error:
        return '分析失败';
      default:
        return '准备中';
    }
  }
  
  Color _getStateColor() {
    switch (progress.state) {
      case AnalysisState.verifyingService:
        return AppColors.infoBlue;
      case AnalysisState.loadingModel:
        return AppColors.infoBlue;
      case AnalysisState.warmingUpEngine:
        return AppColors.primaryOrange;
      case AnalysisState.extractingVideoInfo:
        return AppColors.infoBlue;
      case AnalysisState.preparingTempDir:
        return AppColors.textSecondary;
      case AnalysisState.extractingFrames:
        return AppColors.warningAmber;
      case AnalysisState.calibrating:
        return AppColors.warningAmber;
      case AnalysisState.analyzing:
        return AppColors.primaryOrange;
      case AnalysisState.generatingClips:
        return AppColors.clipPurple;
      case AnalysisState.cleaningUp:
        return AppColors.textSecondary;
      case AnalysisState.completed:
        return AppColors.successGreen;
      case AnalysisState.error:
        return AppColors.errorRed;
      default:
        return AppColors.textSecondary;
    }
  }
}