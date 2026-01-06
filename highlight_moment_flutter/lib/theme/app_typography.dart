/// 应用字体排版系统
/// 基于 Barlow 字体族的运动风格设计
library;

import 'package:flutter/material.dart';

class AppTypography {
  // 运动风格字体配置
  // Barlow Condensed (标题) + Barlow (正文)
  
  static const String _headingFont = 'Barlow Condensed';
  static const String _bodyFont = 'null';
  
  static const TextTheme textTheme = TextTheme(
    // 大标题 - 应用名称
    displayLarge: TextStyle(
      fontFamily: _headingFont,
      fontSize: 32,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.5,
      height: 1.2,
    ),
    
    // 中标题 - 页面标题
    displayMedium: TextStyle(
      fontFamily: _headingFont,
      fontSize: 28,
      fontWeight: FontWeight.w500,
      letterSpacing: -0.3,
      height: 1.3,
    ),
    
    // 小标题 - 卡片标题
    displaySmall: TextStyle(
      fontFamily: _headingFont,
      fontSize: 24,
      fontWeight: FontWeight.w500,
      letterSpacing: -0.2,
      height: 1.3,
    ),
    
    // 大标题
    headlineLarge: TextStyle(
      fontFamily: _headingFont,
      fontSize: 22,
      fontWeight: FontWeight.w500,
      letterSpacing: 0,
      height: 1.4,
    ),
    
    // 中标题
    headlineMedium: TextStyle(
      fontFamily: _headingFont,
      fontSize: 20,
      fontWeight: FontWeight.w500,
      letterSpacing: 0,
      height: 1.4,
    ),
    
    // 小标题
    headlineSmall: TextStyle(
      fontFamily: _headingFont,
      fontSize: 18,
      fontWeight: FontWeight.w500,
      letterSpacing: 0,
      height: 1.4,
    ),
    
    // 标题文本
    titleLarge: TextStyle(
      fontFamily: _bodyFont,
      fontSize: 16,
      fontWeight: FontWeight.w700,
      letterSpacing: 0,
      height: 1.5,
    ),
    
    titleMedium: TextStyle(
      fontFamily: _bodyFont,
      fontSize: 14,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.1,
      height: 1.5,
    ),
    
    titleSmall: TextStyle(
      fontFamily: _bodyFont,
      fontSize: 12,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.1,
      height: 1.5,
    ),
    
    // 正文文本
    bodyLarge: TextStyle(
      fontFamily: _bodyFont,
      fontSize: 16,
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
      height: 1.6,
    ),
    
    bodyMedium: TextStyle(
      fontFamily: _bodyFont,
      fontSize: 14,
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
      height: 1.6,
    ),
    
    bodySmall: TextStyle(
      fontFamily: _bodyFont,
      fontSize: 12,
      fontWeight: FontWeight.w400,
      letterSpacing: 0.1,
      height: 1.5,
    ),
    
    // 标签文本
    labelLarge: TextStyle(
      fontFamily: _bodyFont,
      fontSize: 14,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.1,
      height: 1.4,
    ),
    
    labelMedium: TextStyle(
      fontFamily: _bodyFont,
      fontSize: 12,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.2,
      height: 1.4,
    ),
    
    labelSmall: TextStyle(
      fontFamily: _bodyFont,
      fontSize: 10,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.2,
      height: 1.4,
    ),
  );
  
  // 响应式字体大小
  static double getResponsiveFontSize(BuildContext context, double baseSize) {
    final width = MediaQuery.of(context).size.width;
    if (width < 600) return baseSize;
    if (width < 900) return baseSize * 1.1;
    return baseSize * 1.2;
  }
  
  // 特殊用途的文本样式
  static const TextStyle buttonText = TextStyle(
    fontFamily: _bodyFont,
    fontSize: 16,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.1,
  );
  
  static const TextStyle captionText = TextStyle(
    fontFamily: _bodyFont,
    fontSize: 11,
    fontWeight: FontWeight.w400,
    letterSpacing: 0.2,
  );
  
  static const TextStyle overlineText = TextStyle(
    fontFamily: _bodyFont,
    fontSize: 10,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.5,
  );
  
  // 代码/日志文本样式
  static const TextStyle codeText = TextStyle(
    fontFamily: 'monospace',
    fontSize: 12,
    fontWeight: FontWeight.w400,
    letterSpacing: 0,
    height: 1.4,
  );
}