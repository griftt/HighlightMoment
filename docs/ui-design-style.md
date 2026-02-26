# HighlightMoment 设计理念与风格指南

## 设计定位
- 核心主题：AI 运动剪辑工作台，强调高效、精准与科技感
- 视觉方向：深色基底 + 霓虹点亮 + 玻璃拟态层次
- 体验目标：在复杂数据与流程中保持清晰层级与快速可读性

## 视觉基调
- 氛围：暗场背景与柔和光晕营造“控制室/直播台”氛围
- 质感：半透明材质、低对比描边与柔和阴影形成层次
- 重点强调：高饱和霓虹色用于交互与状态

## 布局与结构
- 结构骨架：左侧导航 + 顶部信息栏 + 主内容区
- 顶部栏：用于全局标题与关键操作，保持紧凑与可扫读
- 内容区：卡片化信息密度控制，优先显示核心流程与状态

## 字体与排版
- 标题：圆角粗体系统字体，强化科技感与稳定性
- 数据：小号等宽数字字体用于进度与计数
- 次级说明：采用较低对比灰度与较小字号

## 色彩系统
- 品牌主色：橙色与红色用于核心动作与高光
- 霓虹强调：蓝、紫、绿用于状态与科技感层次
- 背景与面板：深色背景 + 面板渐变提升可读性

推荐色值（来自主题扩展）：
- brandOrange: 0.99, 0.55, 0.12
- brandRed: 0.95, 0.24, 0.2
- neonBlue: 0.2, 0.72, 1.0
- neonPurple: 0.62, 0.42, 1.0
- neonGreen: 0.32, 0.95, 0.7
- darkBg: 0.03, 0.04, 0.06
- panelBg: 0.08, 0.09, 0.12

## 组件风格
- 玻璃卡片：渐变面板 + ultraThinMaterial + 轻描边 + 柔影
- 状态按钮：圆形按钮 + 霓虹描边 + 轻度悬停放大
- 统计小组件：固定尺寸 HUD 盒子，保证数据对齐与稳定
- 进度指示：线性进度条搭配高对比色强调进度

## 图标体系
- **组件库**：统一使用 Apple 原生 **SF Symbols**。
- **实现方式**：SwiftUI 中使用 `Image(systemName: "name")`。
- **风格选择**：
  - 优先使用实心变体（`.fill`）以增强在深色背景下的视觉权重（如 `basketball.fill`, `bolt.fill`）。
  - 保持图标风格一致性，避免线性和实心混用（除非表达选中/未选中状态）。
- **尺寸与排版**：
  - 图标应与相邻文本字号匹配（使用 `.font(...)` 修饰符）。
  - 独立图标按钮通常需要 32x32 或 44x44 的点击区域。
- **色彩应用**：
  - 功能性图标跟随品牌色（Brand Orange/Red）。
  - 装饰性或状态图标使用霓虹辅助色（Neon Blue/Purple）。
  - 次要图标使用 `.secondary` 或半透明白色。

## 动效与交互
- 交互反馈：悬停缩放与描边变化为主，避免过度动效
- 过渡：使用轻量淡入淡出与位移过渡
- 动效节奏：时长保持 0.2-0.3s 以内

## 使用建议
- 保持强层级：标题清晰、操作集中、信息卡片化
- 控制密度：面板间留出足够空间，避免过度拥挤
- 强化主流程：关键按钮与进度状态始终可见

## 禁止事项
- 避免浅色主背景与高亮配色过度混用
- 避免过度复杂纹理导致信息可读性下降
- 避免在同一视图内出现多种风格的按钮体系

## 关键实现参考
- 主题与材质：[Theme+Extensions.swift](file:///Users/grifftwu/IdeaProjects/HighlightMoment/HighlightMoment/Helpers/Theme+Extensions.swift)
- 页面结构与氛围：[ModernAutoEditorView.swift](file:///Users/grifftwu/IdeaProjects/HighlightMoment/HighlightMoment/Views/ModernAutoEditorView.swift)
- HUD 组件风格：[DashboardComponents.swift](file:///Users/grifftwu/IdeaProjects/HighlightMoment/HighlightMoment/Components/DashboardComponents.swift)
