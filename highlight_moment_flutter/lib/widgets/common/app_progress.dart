/// 进度指示器组件
/// 符合设计系统的进度显示
library;

import 'package:flutter/material.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';

/// 线性进度条
class AppLinearProgress extends StatelessWidget {
  final double value;
  final Color? color;
  final Color? backgroundColor;
  final double height;
  final String? label;
  
  const AppLinearProgress({
    super.key,
    required this.value,
    this.color,
    this.backgroundColor,
    this.height = 10,
    this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null) ...[
          Text(
            label!,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: AppSizes.spacingS),
        ],
        ClipRRect(
          borderRadius: BorderRadius.circular(height / 2),
          child: LinearProgressIndicator(
            value: value,
            minHeight: height,
            backgroundColor: backgroundColor ?? AppColors.backgroundLight,
            valueColor: AlwaysStoppedAnimation<Color>(
              color ?? AppColors.primaryOrange,
            ),
          ),
        ),
      ],
    );
  }
}

/// 圆形进度指示器
class AppCircularProgress extends StatelessWidget {
  final double? value;
  final Color? color;
  final double size;
  final double strokeWidth;
  
  const AppCircularProgress({
    super.key,
    this.value,
    this.color,
    this.size = 40,
    this.strokeWidth = 3,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CircularProgressIndicator(
        value: value,
        strokeWidth: strokeWidth,
        valueColor: AlwaysStoppedAnimation<Color>(
          color ?? AppColors.primaryOrange,
        ),
        backgroundColor: AppColors.backgroundLight,
      ),
    );
  }
}

/// 状态进度指示器 - 带图标和文本
class StatusProgress extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final double progress;
  final Color color;
  final bool isActive;
  
  const StatusProgress({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.progress,
    required this.color,
    this.isActive = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSizes.spacingL),
      decoration: BoxDecoration(
        color: isActive ? color.withOpacity(0.1) : Colors.transparent,
        borderRadius: BorderRadius.circular(AppSizes.radiusL),
        border: Border.all(
          color: isActive ? color.withOpacity(0.3) : Colors.transparent,
          width: 1,
        ),
      ),
      child: Column(
        children: [
          // 图标和标题
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(AppSizes.spacingM),
                decoration: BoxDecoration(
                  color: color.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(AppSizes.radiusM),
                ),
                child: Icon(
                  icon,
                  color: color,
                  size: 24,
                ),
              ),
              const SizedBox(width: AppSizes.spacingL),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: isActive ? color : AppColors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: AppSizes.spacingXS),
                      Text(
                        subtitle!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (isActive)
                AppCircularProgress(
                  value: progress,
                  color: color,
                  size: 32,
                  strokeWidth: 2,
                ),
            ],
          ),
          
          // 进度条
          if (isActive) ...[
            const SizedBox(height: AppSizes.spacingL),
            AppLinearProgress(
              value: progress,
              color: color,
              height: 6,
            ),
          ],
        ],
      ),
    );
  }
}