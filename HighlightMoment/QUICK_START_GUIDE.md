# Highlight Moment - 自动篮球集锦剪辑功能快速启动指南

## 项目结构

```
HighlightMoment/
├── Views/
│   └── AutoHighlightEditorView.swift  # 自动剪辑主界面
├── ViewModels/
│   └── ProcessingViewModel.swift      # 处理状态管理
├── Services/
│   ├── VideoAnalysisService.swift     # 视频分析服务
│   ├── InferenceService.swift         # AI推理服务
│   ├── BasketballLogicService.swift   # 篮球逻辑服务
│   └── VideoClipService.swift         # 视频剪辑服务
├── Models/
│   ├── AnalysisEvent.swift            # 分析事件模型
│   └── DetectorConfig.swift           # 检测配置模型
├── ContentView.swift                  # 应用主入口
├── AutoHighlightEditor.html           # Web版原型
└── AUTO_EDITOR_FEATURE.md             # 功能说明文档
```

## 快速启动步骤

### 1. 打开项目
```bash
# 使用Xcode打开项目
open HighlightMoment.xcodeproj
```

### 2. 构建并运行
- 选择目标设备（iOS模拟器或Mac）
- 点击"Run"按钮或按下 `Cmd+R`

### 3. 功能使用
1. 启动应用后进入自动剪辑编辑器界面
2. 点击"Start Auto-Editing"按钮开始处理
3. 查看实时处理进度和统计信息
4. 处理完成后查看生成的集锦结果

## 核心功能模块

### 自动剪辑编辑器 (AutoHighlightEditorView.swift)
- 导航分割视图界面
- 实时处理状态显示
- 统计信息面板
- 终端日志输出

### 处理服务 (Services/)
- **VideoAnalysisService**: 协调视频分析流程
- **InferenceService**: AI推理和目标检测
- **BasketballLogicService**: 篮球游戏逻辑和进球判定
- **VideoClipService**: 视频剪辑和导出

### 数据模型 (Models/)
- **AnalysisEvent**: 分析过程中产生的各种事件
- **DetectorConfig**: 检测参数配置

## 主要特性

### 实时处理
- 实时进度可视化
- 统计信息更新（进球数、帧率、置信度）
- 终端日志输出

### 智能检测
- 篮球和篮筐识别
- 进球事件判定
- 时间戳精确标记

### 自动剪辑
- 根据检测结果自动剪辑视频片段
- 保持原始视频质量
- 生成高质量MP4文件

### 用户界面
- 现代化深色主题
- 响应式布局
- 直观的操作流程

## 自定义配置

### 检测参数
在 `DetectorConfig.swift` 中可调整：
- 检测置信度阈值
- 跳帧间隔
- 投篮窗口时间
- 调试模式开关

### 界面定制
在 `AutoHighlightEditorView.swift` 中可调整：
- 颜色主题
- 界面布局
- 统计信息显示

## 故障排除

### 常见问题
1. **模型加载失败**: 确保CoreML模型文件存在且命名正确
2. **视频处理缓慢**: 检查视频分辨率和长度
3. **检测精度低**: 调整检测置信度参数

### 调试信息
- 查看终端日志输出
- 检查处理进度和统计信息
- 使用调试模式查看详细信息

## 技术栈

- **前端**: SwiftUI
- **AI推理**: Vision + CoreML
- **视频处理**: AVFoundation
- **编程语言**: Swift
- **UI框架**: SwiftUI (跨平台: iOS/macOS)

## 扩展功能

此自动剪辑功能可进一步扩展：
- 支持更多体育项目
- 添加更多剪辑规则
- 集成云处理能力
- 添加社交分享功能

## 学习资源

如需深入了解相关技术，请参考：
- Apple Developer Documentation
- Vision Framework Guide
- CoreML Documentation
- AVFoundation Programming Guide