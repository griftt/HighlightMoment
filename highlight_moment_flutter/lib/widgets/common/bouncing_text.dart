/// 跳动文字动画组件
/// 可复用的文字跳动效果，支持自定义文字、颜色、字体等
library;

import 'dart:math' as math;
import 'package:flutter/material.dart';

/// 跳动文字动画组件
class BouncingText extends StatefulWidget {
  /// 要显示的文字
  final String text;
  
  /// 文字颜色
  final Color color;
  
  /// 字体大小
  final double fontSize;
  
  /// 字体家族
  final String? fontFamily;
  
  /// 字体粗细
  final FontWeight fontWeight;
  
  /// 字母间距
  final double letterSpacing;
  
  /// 跳动高度（像素）
  final double bounceHeight;
  
  /// 动画持续时间
  final Duration duration;
  
  /// 每个字母的延迟间隔
  final double letterDelay;
  
  /// 是否启用缩放效果
  final bool enableScale;
  
  /// 是否启用阴影效果
  final bool enableShadow;
  
  /// 是否自动开始动画
  final bool autoStart;
  
  const BouncingText({
    super.key,
    required this.text,
    this.color = Colors.white,
    this.fontSize = 36,
    this.fontFamily,
    this.fontWeight = FontWeight.w700,
    this.letterSpacing = 2,
    this.bounceHeight = 12,
    this.duration = const Duration(milliseconds: 2000),
    this.letterDelay = 0.1,
    this.enableScale = true,
    this.enableShadow = true,
    this.autoStart = true,
  });

  @override
  State<BouncingText> createState() => _BouncingTextState();
}

class _BouncingTextState extends State<BouncingText>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  
  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: widget.duration,
      vsync: this,
    );
    
    if (widget.autoStart) {
      _controller.repeat();
    }
  }
  
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
  
  /// 开始动画
  void start() {
    _controller.repeat();
  }
  
  /// 停止动画
  void stop() {
    _controller.stop();
  }
  
  /// 重置动画
  void reset() {
    _controller.reset();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: widget.text.split('').asMap().entries.map((entry) {
            final index = entry.key;
            final char = entry.value;
            
            // 计算每个字母的跳动延迟和动画值
            final delay = index * widget.letterDelay;
            final animationValue = (_controller.value + delay) % 1.0;
            
            // 创建跳动效果 - 使用正弦波创建平滑的上下跳动
            final bounce = math.sin(animationValue * math.pi * 2) * 0.3;
            final scale = widget.enableScale 
                ? 1.0 + (math.sin(animationValue * math.pi * 2).abs() * 0.05)
                : 1.0;
            
            return Transform.translate(
              offset: Offset(0, bounce * -widget.bounceHeight),
              child: Transform.scale(
                scale: scale,
                child: Text(
                  char == ' ' ? '\u00A0' : char, // 处理空格
                  style: TextStyle(
                    fontFamily: widget.fontFamily,
                    fontSize: widget.fontSize,
                    color: widget.color,
                    letterSpacing: widget.letterSpacing,
                    height: 1.0,
                    fontWeight: widget.fontWeight,
                    shadows: widget.enableShadow ? [
                      Shadow(
                        color: widget.color.withOpacity(0.3),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ] : null,
                  ),
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }
}

/// 多行跳动文字组件
class MultiLineBouncingText extends StatelessWidget {
  /// 文字行列表
  final List<BouncingTextLine> lines;
  
  /// 行间距
  final double lineSpacing;
  
  const MultiLineBouncingText({
    super.key,
    required this.lines,
    this.lineSpacing = 4,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: lines.asMap().entries.map((entry) {
        final index = entry.key;
        final line = entry.value;
        
        return Column(
          children: [
            if (index > 0) SizedBox(height: lineSpacing),
            BouncingText(
              text: line.text,
              color: line.color,
              fontSize: line.fontSize,
              fontFamily: line.fontFamily,
              fontWeight: line.fontWeight,
              letterSpacing: line.letterSpacing,
              bounceHeight: line.bounceHeight,
              duration: line.duration,
              letterDelay: line.letterDelay,
              enableScale: line.enableScale,
              enableShadow: line.enableShadow,
              autoStart: line.autoStart,
            ),
          ],
        );
      }).toList(),
    );
  }
}

/// 跳动文字行配置
class BouncingTextLine {
  final String text;
  final Color color;
  final double fontSize;
  final String? fontFamily;
  final FontWeight fontWeight;
  final double letterSpacing;
  final double bounceHeight;
  final Duration duration;
  final double letterDelay;
  final bool enableScale;
  final bool enableShadow;
  final bool autoStart;
  
  const BouncingTextLine({
    required this.text,
    this.color = Colors.white,
    this.fontSize = 36,
    this.fontFamily,
    this.fontWeight = FontWeight.w700,
    this.letterSpacing = 2,
    this.bounceHeight = 12,
    this.duration = const Duration(milliseconds: 2000),
    this.letterDelay = 0.1,
    this.enableScale = true,
    this.enableShadow = true,
    this.autoStart = true,
  });
}