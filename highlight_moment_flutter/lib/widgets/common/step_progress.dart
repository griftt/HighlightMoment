/// 步骤进度指示器
/// 显示视频分析的详细步骤进度
library;

import 'package:flutter/material.dart';
import '../../models/detection_models.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';

class StepProgress extends StatelessWidget {
  final AnalysisState currentState;
  final double progress;
  final String message;
  
  const StepProgress({
    super.key,
    required this.currentState,
    required this.progress,
    required this.message,
  });

  @override
  Widget build(BuildContext context) {
    final steps = _getAnalysisSteps();
    final currentStepIndex = _getCurrentStepIndex();
    
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 步骤列表
        ...steps.asMap().entries.map((entry) {
          final index = entry.key;
          final step = entry.value;
          final isActive = index == currentStepIndex;
          final isCompleted = index < currentStepIndex;
          final isNext = index == currentStepIndex + 1;
          
          return _StepItem(
            step: step,
            isActive: isActive,
            isCompleted: isCompleted,
            isNext: isNext,
            isLast: index == steps.length - 1,
            progress: isActive ? progress : (isCompleted ? 1.0 : 0.0),
            message: isActive ? message : '',
          );
        }).toList(),
      ],
    );
  }
  
  /// 获取分析步骤列表
  List<AnalysisStep> _getAnalysisSteps() {
    return [
      AnalysisStep(
        title: '验证推理服务',
        description: '检查推理服务状态',
        icon: Icons.verified_user,
        state: AnalysisState.verifyingService,
      ),
      AnalysisStep(
        title: '加载检测模型',
        description: '加载AI检测模型到内存',
        icon: Icons.download,
        state: AnalysisState.loadingModel,
      ),
      AnalysisStep(
        title: '预热推理引擎',
        description: '初始化推理引擎，优化性能',
        icon: Icons.rocket_launch,
        state: AnalysisState.warmingUpEngine,
      ),
      AnalysisStep(
        title: '获取视频信息',
        description: '解析视频时长、帧率等信息',
        icon: Icons.info,
        state: AnalysisState.extractingVideoInfo,
      ),
      AnalysisStep(
        title: '准备临时目录',
        description: '创建临时文件存储空间',
        icon: Icons.folder,
        state: AnalysisState.preparingTempDir,
      ),
      AnalysisStep(
        title: 'FFmpeg帧提取',
        description: '提取视频帧图像（最耗时）',
        icon: Icons.movie_filter,
        state: AnalysisState.extractingFrames,
        isTimeConsuming: true,
      ),
      AnalysisStep(
        title: '校准检测器',
        description: '检测篮筐位置，校准参数',
        icon: Icons.tune,
        state: AnalysisState.calibrating,
      ),
      AnalysisStep(
        title: '帧分析处理',
        description: 'AI分析每一帧，检测进球',
        icon: Icons.analytics,
        state: AnalysisState.analyzing,
      ),
      AnalysisStep(
        title: '生成视频剪辑',
        description: '根据检测结果生成精彩剪辑',
        icon: Icons.content_cut,
        state: AnalysisState.generatingClips,
      ),
      AnalysisStep(
        title: '清理临时文件',
        description: '清理临时文件，释放存储空间',
        icon: Icons.cleaning_services,
        state: AnalysisState.cleaningUp,
      ),
    ];
  }
  
  /// 获取当前步骤索引
  int _getCurrentStepIndex() {
    final steps = _getAnalysisSteps();
    for (int i = 0; i < steps.length; i++) {
      if (steps[i].state == currentState) {
        return i;
      }
    }
    
    // 特殊状态处理
    switch (currentState) {
      case AnalysisState.completed:
        return steps.length; // 所有步骤完成
      case AnalysisState.error:
        return -1; // 错误状态
      default:
        return 0;
    }
  }
}

/// 单个步骤项
class _StepItem extends StatelessWidget {
  final AnalysisStep step;
  final bool isActive;
  final bool isCompleted;
  final bool isNext;
  final bool isLast;
  final double progress;
  final String message;
  
  const _StepItem({
    required this.step,
    required this.isActive,
    required this.isCompleted,
    required this.isNext,
    required this.isLast,
    required this.progress,
    required this.message,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 步骤指示器
            Column(
              children: [
                _buildStepIndicator(),
                if (!isLast) _buildConnector(),
              ],
            ),
            
            const SizedBox(width: AppSizes.spacingM),
            
            // 步骤内容
            Expanded(
              child: _buildStepContent(context),
            ),
          ],
        ),
        
        if (!isLast) const SizedBox(height: AppSizes.spacingS),
      ],
    );
  }
  
  /// 构建步骤指示器
  Widget _buildStepIndicator() {
    Color backgroundColor;
    Color iconColor;
    IconData iconData;
    
    if (isCompleted) {
      backgroundColor = AppColors.successGreen;
      iconColor = Colors.white;
      iconData = Icons.check;
    } else if (isActive) {
      backgroundColor = AppColors.primaryOrange;
      iconColor = Colors.white;
      iconData = step.icon;
    } else {
      backgroundColor = AppColors.textHint.withOpacity(0.2);
      iconColor = AppColors.textHint;
      iconData = step.icon;
    }
    
    Widget indicator = Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(16),
        border: isActive ? Border.all(
          color: AppColors.primaryOrange.withOpacity(0.3),
          width: 2,
        ) : null,
      ),
      child: Icon(
        iconData,
        color: iconColor,
        size: 16,
      ),
    );
    
    // 如果是活动状态，添加脉冲动画
    if (isActive) {
      indicator = Stack(
        alignment: Alignment.center,
        children: [
          // 脉冲圆环
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.8, end: 1.2),
            duration: const Duration(milliseconds: 1000),
            builder: (context, value, child) {
              return Transform.scale(
                scale: value,
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: AppColors.primaryOrange.withOpacity(0.3),
                      width: 1,
                    ),
                  ),
                ),
              );
            },
          ),
          indicator,
        ],
      );
    }
    
    return indicator;
  }
  
  /// 构建连接线
  Widget _buildConnector() {
    return Container(
      width: 2,
      height: 24,
      margin: const EdgeInsets.symmetric(vertical: 2),
      color: isCompleted 
          ? AppColors.successGreen.withOpacity(0.5)
          : AppColors.textHint.withOpacity(0.3),
    );
  }
  
  /// 构建步骤内容
  Widget _buildStepContent(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 标题行
        Row(
          children: [
            Expanded(
              child: Text(
                step.title,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: isActive 
                      ? AppColors.primaryOrange
                      : isCompleted 
                          ? AppColors.successGreen
                          : AppColors.textSecondary,
                ),
              ),
            ),
            
            // 耗时标识
            if (step.isTimeConsuming && (isActive || isNext))
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 1,
                ),
                decoration: BoxDecoration(
                  color: AppColors.warningAmber.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AppColors.warningAmber.withOpacity(0.3),
                    width: 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.schedule,
                      size: 10,
                      color: AppColors.warningAmber,
                    ),
                    const SizedBox(width: 2),
                    Text(
                      '耗时较长',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppColors.warningAmber,
                        fontSize: 9,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        
        const SizedBox(height: 2),
        
        // 描述
        Text(
          step.description,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: AppColors.textSecondary,
            height: 1.2,
            fontSize: 12,
          ),
        ),
        
        // 活动状态的详细信息
        if (isActive) ...[
          const SizedBox(height: 6),
          
          // 进度条
          Container(
            height: 3,
            decoration: BoxDecoration(
              color: AppColors.primaryOrange.withOpacity(0.1),
              borderRadius: BorderRadius.circular(1.5),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(1.5),
              child: LinearProgressIndicator(
                value: progress,
                backgroundColor: Colors.transparent,
                valueColor: AlwaysStoppedAnimation<Color>(
                  AppColors.primaryOrange,
                ),
                minHeight: 3,
              ),
            ),
          ),
          
          // 状态消息
          if (message.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: AppColors.primaryOrange,
                fontWeight: FontWeight.w500,
                fontSize: 10,
              ),
            ),
          ],
        ],
      ],
    );
  }
}

/// 分析步骤数据模型
class AnalysisStep {
  final String title;
  final String description;
  final IconData icon;
  final AnalysisState state;
  final bool isTimeConsuming;
  
  const AnalysisStep({
    required this.title,
    required this.description,
    required this.icon,
    required this.state,
    this.isTimeConsuming = false,
  });
}