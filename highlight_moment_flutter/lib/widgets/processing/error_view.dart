/// 错误视图组件
library;

import 'package:flutter/material.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/app_button.dart';

/// 错误视图
class ErrorView extends StatelessWidget {
  final String message;
  
  const ErrorView({
    super.key,
    required this.message,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSizes.spacingXL),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(AppSizes.spacingL),
              decoration: BoxDecoration(
                color: AppColors.errorRed.withOpacity(0.1),
                borderRadius: BorderRadius.circular(AppSizes.radiusXL),
              ),
              child: const Icon(
                Icons.error_outline,
                size: 64,
                color: AppColors.errorRed,
              ),
            ),
            
            const SizedBox(height: AppSizes.spacingL),
            
            Text(
              '分析失败',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: AppColors.errorRed,
              ),
            ),
            
            const SizedBox(height: AppSizes.spacingM),
            
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
            
            const SizedBox(height: AppSizes.spacingXL),
            
            AppButton(
              text: '返回',
              onPressed: () => Navigator.pop(context),
              icon: Icons.arrow_back,
            ),
          ],
        ),
      ),
    );
  }
}