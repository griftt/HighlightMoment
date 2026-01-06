/// 应用配色方案
/// 基于篮球橙色主题的现代运动科技风 - 增强质感版
library;

import 'package:flutter/material.dart';

class AppColors {
  // 主色调：橙色系（篮球色彩）- 更饱和
  static const Color primaryOrange = Color(0xFFFF5722);      // 深橙色
  static const Color primaryDeepOrange = Color(0xFFE64A19);  // 更深橙
  static const Color primaryLightOrange = Color(0xFFFF8A65); // 浅橙
  static const Color accentOrange = Color(0xFFFF9800);       // 强调橙
  
  // 功能状态色 - 更饱和
  static const Color successGreen = Color(0xFF00C853);   // 成功状态
  static const Color warningAmber = Color(0xFFFFAB00);   // 警告状态
  static const Color errorRed = Color(0xFFFF1744);       // 错误状态
  static const Color infoBlue = Color(0xFF2979FF);       // 信息状态
  static const Color clipPurple = Color(0xFFAA00FF);     // 剪辑功能
  
  // 深色背景 - 更有质感
  static const Color backgroundDark = Color(0xFF0D0D0D);      // 纯黑背景
  static const Color surfaceDark = Color(0xFF1A1A1A);         // 卡片背景
  static const Color surfaceDarkElevated = Color(0xFF242424); // 提升的表面
  
  // 浅色背景
  static const Color backgroundLight = Color(0xFFF5F5F5);
  static const Color backgroundWhite = Color(0xFFFFFFFF);
  
  // 文字色
  static const Color textPrimary = Color(0xFF0D0D0D);
  static const Color textSecondary = Color(0xFF616161);
  static const Color textHint = Color(0xFF9E9E9E);
  static const Color textOnDark = Color(0xFFFAFAFA);
  static const Color textOnDarkSecondary = Color(0xFFB0B0B0);
  
  // 分割线和边框
  static const Color dividerColor = Color(0xFFE0E0E0);
  static const Color borderColor = Color(0xFFBDBDBD);
  static const Color borderDark = Color(0xFF333333);
  
  // 渐变色 - 更有冲击力
  static const LinearGradient orangeGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFFF5722), Color(0xFFE64A19)],
  );
  
  static const LinearGradient heroGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFFF6D00), Color(0xFFFF3D00)],
  );
  
  static const LinearGradient darkGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFF1A1A1A), Color(0xFF0D0D0D)],
  );
  
  static const LinearGradient backgroundGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFFFBE9E7), backgroundWhite],
  );
  
  // 功能模块配色
  static const Map<String, Color> featureColors = {
    'ai_detection': primaryOrange,
    'goal_judgment': successGreen,
    'auto_clipping': clipPurple,
    'cross_platform': infoBlue,
  };
  
  // 分析状态配色
  static const Map<String, Color> stateColors = {
    'loadingModel': infoBlue,
    'calibrating': warningAmber,
    'analyzing': primaryOrange,
    'generatingClips': clipPurple,
    'completed': successGreen,
    'error': errorRed,
  };
  
  // Material 3 ColorScheme
  static const ColorScheme lightColorScheme = ColorScheme(
    brightness: Brightness.light,
    primary: primaryOrange,
    onPrimary: backgroundWhite,
    secondary: primaryLightOrange,
    onSecondary: textPrimary,
    tertiary: clipPurple,
    onTertiary: backgroundWhite,
    error: errorRed,
    onError: backgroundWhite,
    surface: backgroundWhite,
    onSurface: textPrimary,
    background: backgroundLight,
    onBackground: textPrimary,
  );
  
  static const ColorScheme darkColorScheme = ColorScheme(
    brightness: Brightness.dark,
    primary: primaryOrange,
    onPrimary: backgroundWhite,
    secondary: primaryLightOrange,
    onSecondary: backgroundDark,
    tertiary: clipPurple,
    onTertiary: backgroundWhite,
    error: Color(0xFFCF6679),
    onError: backgroundWhite,
    surface: surfaceDark,
    onSurface: textOnDark,
    background: backgroundDark,
    onBackground: textOnDark,
  );
  
  // 阴影 - 更有深度
  static List<BoxShadow> get cardShadow => [
    BoxShadow(
      color: Colors.black.withOpacity(0.08),
      blurRadius: 16,
      offset: const Offset(0, 4),
      spreadRadius: 0,
    ),
    BoxShadow(
      color: Colors.black.withOpacity(0.04),
      blurRadius: 6,
      offset: const Offset(0, 2),
      spreadRadius: 0,
    ),
  ];
  
  static List<BoxShadow> get heroShadow => [
    BoxShadow(
      color: primaryOrange.withOpacity(0.4),
      blurRadius: 24,
      offset: const Offset(0, 12),
      spreadRadius: -4,
    ),
    BoxShadow(
      color: primaryDeepOrange.withOpacity(0.2),
      blurRadius: 40,
      offset: const Offset(0, 20),
      spreadRadius: -8,
    ),
  ];
  
  static List<BoxShadow> get elevatedShadow => [
    BoxShadow(
      color: Colors.black.withOpacity(0.12),
      blurRadius: 24,
      offset: const Offset(0, 8),
      spreadRadius: 0,
    ),
    BoxShadow(
      color: Colors.black.withOpacity(0.06),
      blurRadius: 8,
      offset: const Offset(0, 4),
      spreadRadius: 0,
    ),
  ];
}