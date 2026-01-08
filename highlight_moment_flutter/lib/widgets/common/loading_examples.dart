/// 加载动画组件使用示例
/// 展示如何在不同场景中使用各种加载动画
library;

import 'package:flutter/material.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import 'bouncing_text.dart';
import 'loading_animation.dart';

/// 加载动画示例页面
class LoadingExamplesView extends StatefulWidget {
  const LoadingExamplesView({super.key});

  @override
  State<LoadingExamplesView> createState() => _LoadingExamplesViewState();
}

class _LoadingExamplesViewState extends State<LoadingExamplesView> {
  double _progress = 0.3;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('加载动画示例'),
        backgroundColor: AppColors.primaryOrange,
        foregroundColor: Colors.white,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSizes.spacingL),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSection(
              '跳动文字动画',
              Column(
                children: [
                  // 单行跳动文字
                  const BouncingText(
                    text: 'HIGHLIGHT MOMENT',
                    color: AppColors.primaryOrange,
                    fontSize: 24,
                    fontFamily: 'FreckleFace',
                  ),
                  
                  const SizedBox(height: AppSizes.spacingL),
                  
                  // 多行跳动文字
                  const MultiLineBouncingText(
                    lines: [
                      BouncingTextLine(
                        text: '加载中',
                        color: Colors.blue,
                        fontSize: 20,
                        bounceHeight: 8,
                      ),
                      BouncingTextLine(
                        text: 'Loading...',
                        color: Colors.green,
                        fontSize: 16,
                        letterDelay: 0.15,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            
            _buildSection(
              '进度条动画',
              Column(
                children: [
                  AnimatedProgressBar(
                    progress: _progress,
                    width: 300,
                    height: 6,
                  ),
                  
                  const SizedBox(height: AppSizes.spacingM),
                  
                  Slider(
                    value: _progress,
                    onChanged: (value) {
                      setState(() {
                        _progress = value;
                      });
                    },
                    activeColor: AppColors.primaryOrange,
                  ),
                  
                  Text('进度: ${(_progress * 100).toInt()}%'),
                ],
              ),
            ),
            
            _buildSection(
              '脉冲加载动画',
              const Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  PulseLoadingAnimation(
                    color: AppColors.primaryOrange,
                    size: 60,
                  ),
                  PulseLoadingAnimation(
                    color: AppColors.successGreen,
                    size: 40,
                    pulseCount: 2,
                  ),
                  PulseLoadingAnimation(
                    color: AppColors.infoBlue,
                    size: 50,
                    pulseCount: 4,
                  ),
                ],
              ),
            ),
            
            _buildSection(
              '旋转加载动画',
              const Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  SpinLoadingAnimation(
                    icon: Icons.refresh,
                    color: AppColors.primaryOrange,
                  ),
                  SpinLoadingAnimation(
                    icon: Icons.sports_basketball,
                    color: AppColors.successGreen,
                    size: 50,
                  ),
                  SpinLoadingAnimation(
                    icon: Icons.sync,
                    color: AppColors.infoBlue,
                    reverse: true,
                  ),
                ],
              ),
            ),
            
            _buildSection(
              '点状加载动画',
              const Column(
                children: [
                  DotsLoadingAnimation(
                    color: AppColors.primaryOrange,
                  ),
                  SizedBox(height: AppSizes.spacingM),
                  DotsLoadingAnimation(
                    color: AppColors.successGreen,
                    dotCount: 5,
                    dotSize: 6,
                  ),
                  SizedBox(height: AppSizes.spacingM),
                  DotsLoadingAnimation(
                    color: AppColors.infoBlue,
                    dotCount: 4,
                    dotSize: 10,
                    spacing: 8,
                  ),
                ],
              ),
            ),
            
            _buildSection(
              '完整加载动画',
              Container(
                height: 300,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFF1A1A2E),
                      Color(0xFF16213E),
                      Color(0xFF0F0F1A),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(AppSizes.radiusL),
                ),
                child: CompleteLoadingAnimation(
                  logoIcon: Icons.sports_basketball,
                  appName: 'HIGHLIGHT MOMENT',
                  subtitle: '篮球进球 AI 智能检测',
                  progress: _progress,
                  loadingMessage: '正在加载模型',
                  primaryColor: AppColors.primaryOrange,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
  
  Widget _buildSection(String title, Widget content) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppSizes.spacingXL),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: AppSizes.spacingM),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppSizes.spacingL),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(AppSizes.radiusL),
              boxShadow: AppColors.cardShadow,
            ),
            child: content,
          ),
        ],
      ),
    );
  }
}

/// 简单的加载对话框
class LoadingDialog extends StatelessWidget {
  final String message;
  final double? progress;
  final bool showProgress;
  
  const LoadingDialog({
    super.key,
    this.message = '加载中...',
    this.progress,
    this.showProgress = false,
  });
  
  /// 显示加载对话框
  static void show(
    BuildContext context, {
    String message = '加载中...',
    double? progress,
    bool showProgress = false,
  }) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => LoadingDialog(
        message: message,
        progress: progress,
        showProgress: showProgress,
      ),
    );
  }
  
  /// 隐藏加载对话框
  static void hide(BuildContext context) {
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.all(AppSizes.spacingXL),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(AppSizes.radiusL),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 加载动画
            const PulseLoadingAnimation(
              color: AppColors.primaryOrange,
              size: 60,
            ),
            
            const SizedBox(height: AppSizes.spacingL),
            
            // 加载文字
            Text(
              message,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: AppColors.textPrimary,
              ),
              textAlign: TextAlign.center,
            ),
            
            // 进度条（可选）
            if (showProgress && progress != null) ...[
              const SizedBox(height: AppSizes.spacingL),
              AnimatedProgressBar(
                progress: progress!,
                width: 200,
                height: 4,
              ),
              const SizedBox(height: AppSizes.spacingS),
              Text(
                '${(progress! * 100).toInt()}%',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 页面级加载覆盖层
class LoadingOverlay extends StatelessWidget {
  final Widget child;
  final bool isLoading;
  final String loadingMessage;
  final double? progress;
  final bool showProgress;
  
  const LoadingOverlay({
    super.key,
    required this.child,
    this.isLoading = false,
    this.loadingMessage = '加载中...',
    this.progress,
    this.showProgress = false,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        child,
        if (isLoading)
          Container(
            color: Colors.black.withOpacity(0.5),
            child: Center(
              child: Container(
                padding: const EdgeInsets.all(AppSizes.spacingXL),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(AppSizes.radiusL),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SpinLoadingAnimation(
                      icon: Icons.sports_basketball,
                      color: AppColors.primaryOrange,
                      size: 50,
                    ),
                    
                    const SizedBox(height: AppSizes.spacingL),
                    
                    Text(
                      loadingMessage,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    
                    if (showProgress && progress != null) ...[
                      const SizedBox(height: AppSizes.spacingL),
                      AnimatedProgressBar(
                        progress: progress!,
                        width: 200,
                      ),
                      const SizedBox(height: AppSizes.spacingS),
                      Text('${(progress! * 100).toInt()}%'),
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}