# 篮球进球检测应用 - 设计风格指南

## 🎨 设计理念

### 主题定位
**现代运动科技风** - 结合篮球运动的活力与AI技术的专业感

### 设计原则
- **简约现代**：干净的界面布局，突出核心功能
- **运动活力**：体现篮球运动的动感和激情
- **科技专业**：展现AI技术的精准和智能
- **用户友好**：直观易用的交互体验

---

## 🎯 配色方案

### 主色调：橙色系（篮球色彩）

```dart
// 主色调
const primaryOrange = Color(0xFFFF6B35);      // 活力橙 - 主要按钮、强调元素
const primaryDeepOrange = Color(0xFFE55100);  // 深橙 - 渐变、悬停状态
const primaryLightOrange = Color(0xFFFFB74D); // 浅橙 - 背景、辅助元素

// 主要渐变
const orangeGradient = LinearGradient(
  colors: [Color(0xFFFF6B35), Color(0xFFE55100)],
);
```

### 功能状态色

```dart
// 成功状态 - 进球检测成功
const successGreen = Color(0xFF4CAF50);

// 警告状态 - 校准阶段
const warningAmber = Color(0xFFFFC107);

// 错误状态 - 分析失败
const errorRed = Color(0xFFF44336);

// 信息状态 - 加载模型
const infoBlue = Color(0xFF2196F3);

// 剪辑功能 - 视频处理
const clipPurple = Color(0xFF9C27B0);
```

### 中性色调

```dart
// 背景色
const backgroundLight = Color(0xFFFAFAFA);    // 浅灰背景
const backgroundWhite = Color(0xFFFFFFFF);    // 纯白背景
const backgroundDark = Color(0xFF212121);     // 深色背景（日志界面）

// 文字色
const textPrimary = Color(0xFF212121);        // 主要文字
const textSecondary = Color(0xFF757575);      // 次要文字
const textHint = Color(0xFFBDBDBD);           // 提示文字

// 分割线和边框
const dividerColor = Color(0xFFE0E0E0);       // 分割线
const borderColor = Color(0xFFBDBDBD);        // 边框
```

---

## 🎨 视觉风格

### 1. 卡片设计

```dart
// 主要卡片样式
Container(
  decoration: BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(16),
    boxShadow: [
      BoxShadow(
        color: Colors.black.withOpacity(0.05),
        blurRadius: 10,
        offset: Offset(0, 4),
      ),
    ],
  ),
)

// Hero 卡片样式（带渐变）
Container(
  decoration: BoxDecoration(
    gradient: LinearGradient(
      colors: [Color(0xFFFF6B35), Color(0xFFE55100)],
    ),
    borderRadius: BorderRadius.circular(20),
    boxShadow: [
      BoxShadow(
        color: Color(0xFFFF6B35).withOpacity(0.4),
        blurRadius: 20,
        offset: Offset(0, 10),
      ),
    ],
  ),
)
```

### 2. 按钮样式

```dart
// 主要按钮
ElevatedButton.styleFrom(
  backgroundColor: Color(0xFFFF6B35),
  foregroundColor: Colors.white,
  elevation: 0,
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
  ),
  padding: EdgeInsets.symmetric(horizontal: 24, vertical: 12),
)

// 次要按钮
OutlinedButton.styleFrom(
  foregroundColor: Color(0xFFFF6B35),
  side: BorderSide(color: Color(0xFFFF6B35), width: 2),
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
  ),
  padding: EdgeInsets.symmetric(horizontal: 24, vertical: 12),
)

// 图标按钮
IconButton.styleFrom(
  backgroundColor: Color(0xFFFF6B35).withOpacity(0.1),
  foregroundColor: Color(0xFFFF6B35),
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(12),
  ),
)
```

### 3. 进度指示器

```dart
// 线性进度条
LinearProgressIndicator(
  minHeight: 10,
  backgroundColor: Colors.grey.shade200,
  valueColor: AlwaysStoppedAnimation<Color>(Color(0xFFFF6B35)),
  borderRadius: BorderRadius.circular(10),
)

// 圆形进度指示器
CircularProgressIndicator(
  strokeWidth: 3,
  valueColor: AlwaysStoppedAnimation<Color>(Color(0xFFFF6B35)),
)
```

---

## 🏀 分析状态配色

### 状态颜色映射

```dart
Map<AnalysisState, StateStyle> stateStyles = {
  AnalysisState.loadingModel: StateStyle(
    color: Color(0xFF2196F3),
    icon: Icons.downloading,
    name: '加载模型',
  ),
  AnalysisState.calibrating: StateStyle(
    color: Color(0xFFFFC107),
    icon: Icons.tune,
    name: '校准中',
  ),
  AnalysisState.analyzing: StateStyle(
    color: Color(0xFFFF6B35),
    icon: Icons.analytics,
    name: '分析中',
  ),
  AnalysisState.generatingClips: StateStyle(
    color: Color(0xFF9C27B0),
    icon: Icons.content_cut,
    name: '生成剪辑',
  ),
  AnalysisState.completed: StateStyle(
    color: Color(0xFF4CAF50),
    icon: Icons.check_circle,
    name: '完成',
  ),
  AnalysisState.error: StateStyle(
    color: Color(0xFFF44336),
    icon: Icons.error,
    name: '错误',
  ),
};
```

### 功能模块配色

```dart
// 功能特色配色
const Map<String, Color> featureColors = {
  'ai_detection': Color(0xFFFF6B35),    // AI检测 - 橙色
  'goal_judgment': Color(0xFF4CAF50),   // 进球判定 - 绿色
  'auto_clipping': Color(0xFF9C27B0),   // 自动剪辑 - 紫色
  'cross_platform': Color(0xFF2196F3), // 跨平台 - 蓝色
};
```

---

## 🎯 界面布局

### 1. 主界面布局

```dart
// 背景渐变
Container(
  decoration: BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Color(0xFFFFF3E0), // 浅橙背景
        Colors.white,
      ],
    ),
  ),
)

// 头部区域
Row(
  children: [
    // 应用图标
    Container(
      padding: EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Color(0xFFFF6B35),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Icon(Icons.sports_basketball, color: Colors.white, size: 32),
    ),
    // 应用标题
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Highlight Moment', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
        Text('篮球进球检测', style: TextStyle(fontSize: 14, color: Colors.grey)),
      ],
    ),
  ],
)
```

### 2. 卡片间距

```dart
// 标准间距
const double spacingXS = 4.0;   // 极小间距
const double spacingS = 8.0;    // 小间距
const double spacingM = 16.0;   // 中等间距
const double spacingL = 24.0;   // 大间距
const double spacingXL = 32.0;  // 极大间距

// 圆角半径
const double radiusS = 8.0;     // 小圆角
const double radiusM = 12.0;    // 中等圆角
const double radiusL = 16.0;    // 大圆角
const double radiusXL = 20.0;   // 极大圆角
```

---

## 🏀 篮球元素设计

### 1. 图标系统

```dart
// 篮球相关图标
const Map<String, IconData> basketballIcons = {
  'basketball': Icons.sports_basketball,
  'goal': Icons.sports_score,
  'analysis': Icons.analytics,
  'clip': Icons.content_cut,
  'play': Icons.play_circle_fill,
  'settings': Icons.tune,
};
```

### 2. 动画效果

```dart
// 篮球弹跳动画
AnimationController bounceController;
Animation<double> bounceAnimation = Tween<double>(
  begin: 0.0,
  end: 10.0,
).animate(CurvedAnimation(
  parent: bounceController,
  curve: Curves.bounceOut,
));

// 进度加载动画
AnimationController progressController;
Animation<Color?> progressColorAnimation = ColorTween(
  begin: Color(0xFFFFB74D),
  end: Color(0xFFFF6B35),
).animate(progressController);
```

### 3. 数据可视化

```dart
// 统计徽章样式
Container(
  padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
  decoration: BoxDecoration(
    color: Color(0xFFFF6B35).withOpacity(0.1),
    borderRadius: BorderRadius.circular(20),
  ),
  child: Row(
    children: [
      Icon(Icons.sports_basketball, size: 16, color: Color(0xFFFF6B35)),
      SizedBox(width: 6),
      Text('进球: 3', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
    ],
  ),
)
```

---

## 🎨 深色模式适配

### 深色主题配色

```dart
// 深色模式配色
const Map<String, Color> darkThemeColors = {
  'background': Color(0xFF121212),
  'surface': Color(0xFF1E1E1E),
  'primary': Color(0xFFFF6B35),
  'onPrimary': Colors.white,
  'secondary': Color(0xFFFFB74D),
  'onSecondary': Color(0xFF121212),
  'error': Color(0xFFCF6679),
  'onError': Colors.white,
};

// 深色模式卡片
Container(
  decoration: BoxDecoration(
    color: Color(0xFF1E1E1E),
    borderRadius: BorderRadius.circular(16),
    border: Border.all(color: Color(0xFF333333)),
  ),
)
```

---

## 📱 响应式设计

### 屏幕尺寸适配

```dart
// 屏幕断点
const double mobileBreakpoint = 600;
const double tabletBreakpoint = 900;
const double desktopBreakpoint = 1200;

// 响应式间距
double getResponsiveSpacing(BuildContext context) {
  final width = MediaQuery.of(context).size.width;
  if (width < mobileBreakpoint) return 16.0;
  if (width < tabletBreakpoint) return 24.0;
  return 32.0;
}

// 响应式字体大小
double getResponsiveFontSize(BuildContext context, double baseSize) {
  final width = MediaQuery.of(context).size.width;
  if (width < mobileBreakpoint) return baseSize;
  if (width < tabletBreakpoint) return baseSize * 1.1;
  return baseSize * 1.2;
}
```

---

## 🎯 实施建议

### 1. 优先级
1. **高优先级**：主色调、按钮样式、卡片设计
2. **中优先级**：状态指示、动画效果、图标系统
3. **低优先级**：深色模式、高级动画、响应式优化

### 2. 实施步骤
1. 创建设计系统文件 (`lib/theme/app_theme.dart`)
2. 定义颜色常量 (`lib/theme/app_colors.dart`)
3. 创建通用组件 (`lib/widgets/common/`)
4. 逐步应用到现有界面
5. 添加动画和交互效果

### 3. 设计一致性
- 使用统一的颜色变量
- 保持一致的圆角半径
- 统一的阴影效果
- 一致的间距系统

---

## 📚 参考资源

- [Material Design 3](https://m3.material.io/)
- [Flutter Theme Guide](https://docs.flutter.dev/cookbook/design/themes)
- [Color Tool](https://material.io/resources/color/)
- [篮球UI设计灵感](https://dribbble.com/tags/basketball_app)

---

*最后更新：2026-01-06*