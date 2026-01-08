/// 加载动画组件集合
/// 包含各种可复用的加载动画效果
library;

import 'package:flutter/material.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';

/// 渐进式进度条
class AnimatedProgressBar extends StatefulWidget {
  /// 当前进度值 (0.0 - 1.0)
  final double progress;
  
  /// 进度条宽度
  final double width;
  
  /// 进度条高度
  final double height;
  
  /// 背景颜色
  final Color backgroundColor;
  
  /// 进度颜色
  final Color progressColor;
  
  /// 是否显示渐变效果
  final bool useGradient;
  
  /// 渐变色列表
  final List<Color>? gradientColors;
  
  /// 是否显示发光效果
  final bool enableGlow;
  
  /// 圆角半径
  final double borderRadius;
  
  /// 动画持续时间
  final Duration animationDuration;
  
  const AnimatedProgressBar({
    super.key,
    required this.progress,
    this.width = 200,
    this.height = 4,
    this.backgroundColor = const Color(0x1AFFFFFF),
    this.progressColor = AppColors.primaryOrange,
    this.useGradient = true,
    this.gradientColors,
    this.enableGlow = true,
    this.borderRadius = 2,
    this.animationDuration = const Duration(milliseconds: 300),
  });

  @override
  State<AnimatedProgressBar> createState() => _AnimatedProgressBarState();
}

class _AnimatedProgressBarState extends State<AnimatedProgressBar>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _progressAnimation;
  double _currentProgress = 0.0;
  
  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: widget.animationDuration,
      vsync: this,
    );
    
    _progressAnimation = Tween<double>(
      begin: 0.0,
      end: widget.progress,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOut,
    ));
    
    _controller.forward();
  }
  
  @override
  void didUpdateWidget(AnimatedProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.progress != widget.progress) {
      _progressAnimation = Tween<double>(
        begin: _currentProgress,
        end: widget.progress,
      ).animate(CurvedAnimation(
        parent: _controller,
        curve: Curves.easeInOut,
      ));
      _controller.reset();
      _controller.forward();
    }
  }
  
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _progressAnimation,
      builder: (context, child) {
        _currentProgress = _progressAnimation.value;
        
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            color: widget.backgroundColor,
            borderRadius: BorderRadius.circular(widget.borderRadius),
          ),
          child: FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: _currentProgress.clamp(0.0, 1.0),
            child: Container(
              decoration: BoxDecoration(
                gradient: widget.useGradient ? LinearGradient(
                  colors: widget.gradientColors ?? [
                    AppColors.primaryOrange,
                    AppColors.primaryDeepOrange,
                  ],
                ) : null,
                color: widget.useGradient ? null : widget.progressColor,
                borderRadius: BorderRadius.circular(widget.borderRadius),
                boxShadow: widget.enableGlow ? [
                  BoxShadow(
                    color: widget.progressColor.withOpacity(0.5),
                    blurRadius: 8,
                  ),
                ] : null,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 脉冲加载动画
class PulseLoadingAnimation extends StatefulWidget {
  /// 脉冲颜色
  final Color color;
  
  /// 脉冲大小
  final double size;
  
  /// 动画持续时间
  final Duration duration;
  
  /// 脉冲数量
  final int pulseCount;
  
  const PulseLoadingAnimation({
    super.key,
    this.color = AppColors.primaryOrange,
    this.size = 60,
    this.duration = const Duration(milliseconds: 1500),
    this.pulseCount = 3,
  });

  @override
  State<PulseLoadingAnimation> createState() => _PulseLoadingAnimationState();
}

class _PulseLoadingAnimationState extends State<PulseLoadingAnimation>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  
  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: widget.duration,
      vsync: this,
    );
    _controller.repeat();
  }
  
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          return Stack(
            alignment: Alignment.center,
            children: List.generate(widget.pulseCount, (index) {
              final delay = index / widget.pulseCount;
              final animationValue = (_controller.value + delay) % 1.0;
              final scale = 0.3 + (animationValue * 0.7);
              final opacity = 1.0 - animationValue;
              
              return Transform.scale(
                scale: scale,
                child: Container(
                  width: widget.size,
                  height: widget.size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.color.withOpacity(opacity * 0.3),
                    border: Border.all(
                      color: widget.color.withOpacity(opacity),
                      width: 2,
                    ),
                  ),
                ),
              );
            }),
          );
        },
      ),
    );
  }
}

/// 旋转加载动画
class SpinLoadingAnimation extends StatefulWidget {
  /// 图标
  final IconData icon;
  
  /// 图标颜色
  final Color color;
  
  /// 图标大小
  final double size;
  
  /// 旋转速度
  final Duration duration;
  
  /// 是否反向旋转
  final bool reverse;
  
  const SpinLoadingAnimation({
    super.key,
    this.icon = Icons.refresh,
    this.color = AppColors.primaryOrange,
    this.size = 40,
    this.duration = const Duration(milliseconds: 1000),
    this.reverse = false,
  });

  @override
  State<SpinLoadingAnimation> createState() => _SpinLoadingAnimationState();
}

class _SpinLoadingAnimationState extends State<SpinLoadingAnimation>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  
  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: widget.duration,
      vsync: this,
    );
    _controller.repeat();
  }
  
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Transform.rotate(
          angle: (widget.reverse ? -_controller.value : _controller.value) * 2 * 3.14159,
          child: Icon(
            widget.icon,
            color: widget.color,
            size: widget.size,
          ),
        );
      },
    );
  }
}

/// 弹跳点加载动画
class DotsLoadingAnimation extends StatefulWidget {
  /// 点的颜色
  final Color color;
  
  /// 点的大小
  final double dotSize;
  
  /// 点的数量
  final int dotCount;
  
  /// 点之间的间距
  final double spacing;
  
  /// 动画持续时间
  final Duration duration;
  
  const DotsLoadingAnimation({
    super.key,
    this.color = AppColors.primaryOrange,
    this.dotSize = 8,
    this.dotCount = 3,
    this.spacing = 4,
    this.duration = const Duration(milliseconds: 1200),
  });

  @override
  State<DotsLoadingAnimation> createState() => _DotsLoadingAnimationState();
}

class _DotsLoadingAnimationState extends State<DotsLoadingAnimation>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  
  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: widget.duration,
      vsync: this,
    );
    _controller.repeat();
  }
  
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(widget.dotCount, (index) {
        return AnimatedBuilder(
          animation: _controller,
          builder: (context, child) {
            final delay = index / widget.dotCount;
            final animationValue = (_controller.value + delay) % 1.0;
            final scale = 0.5 + (0.5 * (1 + (animationValue * 2 - 1).abs()));
            final opacity = 0.3 + (0.7 * (1 - (animationValue * 2 - 1).abs()));
            
            return Container(
              margin: EdgeInsets.only(
                right: index < widget.dotCount - 1 ? widget.spacing : 0,
              ),
              child: Transform.scale(
                scale: scale,
                child: Container(
                  width: widget.dotSize,
                  height: widget.dotSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.color.withOpacity(opacity),
                  ),
                ),
              ),
            );
          },
        );
      }),
    );
  }
}

/// 组合加载动画 - 包含Logo、文字和进度条
class CompleteLoadingAnimation extends StatelessWidget {
  /// Logo图标
  final IconData? logoIcon;
  
  /// Logo大小
  final double logoSize;
  
  /// 应用名称
  final String? appName;
  
  /// 副标题
  final String? subtitle;
  
  /// 当前进度
  final double progress;
  
  /// 加载消息
  final String loadingMessage;
  
  /// 主题色
  final Color primaryColor;
  
  /// 是否显示跳动文字
  final bool enableBouncingText;
  
  const CompleteLoadingAnimation({
    super.key,
    this.logoIcon,
    this.logoSize = 120,
    this.appName,
    this.subtitle,
    required this.progress,
    required this.loadingMessage,
    this.primaryColor = AppColors.primaryOrange,
    this.enableBouncingText = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        // Logo
        if (logoIcon != null) ...[
          Container(
            width: logoSize,
            height: logoSize,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  primaryColor,
                  primaryColor.withOpacity(0.8),
                ],
              ),
              borderRadius: BorderRadius.circular(30),
              boxShadow: [
                BoxShadow(
                  color: primaryColor.withOpacity(0.5),
                  blurRadius: 40,
                  offset: const Offset(0, 15),
                ),
              ],
            ),
            child: Icon(
              logoIcon,
              color: Colors.white,
              size: logoSize * 0.5,
            ),
          ),
          const SizedBox(height: AppSizes.spacingXL),
        ],
        
        // 应用名称
        if (appName != null) ...[
          Text(
            appName!,
            style: TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.bold,
              color: Colors.white,
              letterSpacing: 2,
              shadows: [
                Shadow(
                  color: primaryColor.withOpacity(0.3),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSizes.spacingS),
        ],
        
        // 副标题
        if (subtitle != null) ...[
          Text(
            subtitle!,
            style: TextStyle(
              fontSize: 16,
              color: Colors.white.withOpacity(0.7),
              letterSpacing: 1,
            ),
          ),
          const SizedBox(height: AppSizes.spacingXL * 2),
        ],
        
        // 进度条
        AnimatedProgressBar(
          progress: progress,
          progressColor: primaryColor,
        ),
        
        const SizedBox(height: AppSizes.spacingM),
        
        // 加载文字
        Text(
          '$loadingMessage ${(progress * 100).toInt()}%',
          style: TextStyle(
            fontSize: 12,
            color: Colors.white.withOpacity(0.5),
            letterSpacing: 0.5,
          ),
        ),
      ],
    );
  }
}