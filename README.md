# 🏀 HighlightMoment - 篮球高光时刻检测 iOS App

基于 YOLO 目标检测模型的智能篮球进球识别应用,自动从视频中提取精彩进球瞬间。

## ✨ 功能特性

- 🎯 **智能进球检测** - 基于 YOLO CoreML 模型实时检测篮球进球
- 📹 **自动视频剪辑** - 自动剪辑进球前后精彩片段
- 🎨 **精美界面** - 现代化的 SwiftUI 设计
- ⚙️ **灵活配置** - 丰富的检测参数可调节
- 🚀 **高性能** - 支持 Neural Engine 硬件加速

## 📋 使用步骤

### 1. 准备模型文件

将你的 YOLO 模型文件 `best.mlpackage` 添加到项目中:

1. 在 Xcode 项目导航器中右键点击 `Resources` 文件夹
2. 选择 "Add Files to HighlightMoment..."
3. 选择你的 `best.mlpackage` 文件
4. 确保勾选 "Copy items if needed" 和 "HighlightMoment" target

**模型转换 (如果你有 .pt 文件):**

```bash
# 使用 ultralytics 将 PyTorch 模型转换为 CoreML
from ultralytics import YOLO

model = YOLO('best.pt')
model.export(format='coreml', nms=True, imgsz=1024)
```

### 2. 配置项目权限

在 `Info.plist` 中添加相机和相册访问权限:

- Privacy - Photo Library Usage Description
- Privacy - Photo Library Additions Usage Description

### 3. 运行应用

1. 连接 iOS 设备或选择模拟器
2. 在 Xcode 中按 ⌘ + R 运行
3. 点击 ➕ 添加篮球视频
4. 点击播放按钮开始处理
5. 等待检测完成,查看精彩进球片段

## ⚙️ 检测参数说明

### 性能配置
- **推理尺寸**: 640 或 1024 (更大的尺寸精度更高但速度更慢)
- **跳帧检测**: 每隔几帧检测一次 (建议 3-5 帧)
- **视频旋转**: 如果视频倒置可开启 180° 旋转

### 检测参数
- **篮筐置信度**: 检测篮筐的最低置信度阈值 (建议 0.40)
- **篮球置信度**: 检测篮球的最低置信度阈值 (建议 0.15)
- **校准样本数**: 用于锁定篮筐位置的帧数 (建议 30)
- **投篮检测窗口**: 球从高位到进框的最大时间 (建议 2.5 秒)

### 剪辑参数
- **提前剪辑时间**: 进球前保留的时长 (建议 4 秒)
- **延后剪辑时间**: 进球后保留的时长 (建议 2 秒)
- **冷却时间**: 两次进球检测的最小间隔 (避免重复,建议 3 秒)

## 🎬 工作原理

1. **校准阶段**: 自动检测并锁定篮筐位置
2. **实时检测**: 逐帧分析篮球位置
3. **进球判定**: 
   - 检测球是否经过篮筐上方(高位区域)
   - 检测球是否穿过篮筐进球区域
   - 验证时间窗口内的投篮轨迹
4. **自动剪辑**: 检测到进球后自动剪辑精彩片段

## 📁 项目结构

```
HighlightMoment/
├── Models/
│   └── VideoTask.swift              # 数据模型
├── Services/
│   ├── YOLODetectionService.swift   # YOLO 检测服务
│   └── VideoProcessingService.swift # 视频处理服务
├── ViewModels/
│   └── VideoProcessingViewModel.swift # 视图模型
├── Views/
│   ├── MainView.swift               # 主界面
│   ├── TaskCardView.swift           # 任务卡片
│   ├── ProcessingView.swift         # 处理进度页
│   ├── SettingsView.swift           # 设置页面
│   └── VideoPlayerView.swift        # 视频播放器
└── Resources/
    └── best.mlpackage               # YOLO 模型 (需要添加)
```

## 🛠 技术栈

- **Swift** - 编程语言
- **SwiftUI** - UI 框架
- **Vision** - 计算机视觉框架
- **CoreML** - 机器学习框架
- **AVFoundation** - 音视频处理
- **PhotosUI** - 相册选择器

## 📝 注意事项

1. **模型兼容性**: 确保使用的 YOLO 模型输出格式为标准的目标检测格式
2. **类别ID**: 模型必须支持检测两个类别 - 篮球(0) 和 篮筐(1)
3. **性能优化**: 在真实设备上运行可获得最佳性能 (Neural Engine 加速)
4. **视频格式**: 支持标准的 MP4/MOV 格式
5. **存储空间**: 确保设备有足够空间存储剪辑的视频片段

## 🛠 常见问题解决

### Entitlements 构建错误

如果遇到 "Entitlements file was modified during the build" 错误，请执行以下任一解决方案：

**方案一（推荐）**: 
运行项目根目录下的修复脚本：
```bash
chmod +x fix_entitlements.sh
./fix_entitlements.sh
```

**方案二**: 
手动在 Xcode 中设置：
1. 选择项目根目录
2. 选择 Target "HighlightMoment"
3. 选择 "Build Settings" 标签
4. 搜索 "CODE_SIGN_ALLOW_ENTITLEMENTS_MODIFICATION"
5. 将其设置为 "YES"

## 🎯 未来优化方向

- [x] 添加检测日志功能
- [x] 添加起始时间控制
- [ ] 支持批量处理多个视频
- [ ] 添加实时相机检测模式
- [ ] 支持更多运动类型(足球、排球等)
- [ ] 云端模型更新
- [ ] 视频编辑功能增强
- [ ] 社交分享功能

## 📄 许可

基于原始 Python 代码逻辑开发的 iOS 版本

---

**开发者**: grifft wu  
**日期**: 2025/11/28
