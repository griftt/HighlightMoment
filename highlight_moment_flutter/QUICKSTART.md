# Highlight Moment Flutter - 快速启动指南

## 最新更新 (2026-01)

### 🚀 性能优化 v1.1.0 (2026-01-05)

**重大性能提升！整体处理速度提升 50-70%**

#### 核心优化
1. **推理性能优化** (2-3x 提升)
   - 使用最近邻插值，减少图像预处理时间
   - 启用 ONNX Runtime 图优化和多线程
   - 添加张量缓冲池，复用内存
   - 预热推理引擎，消除首次延迟

2. **帧提取优化** (40-50% 提升)
   - FFmpeg 直接缩放到推理尺寸
   - 使用中等质量 JPEG，减少编码时间
   - 减少磁盘 I/O 和内存占用

3. **动态跳帧策略**
   - 校准阶段使用更密集采样
   - 检测到篮球时自动降低跳帧
   - 无篮球时恢复正常跳帧

4. **内存管理优化** (40-60% 减少)
   - 轨迹历史从 60 减少到 30 个点
   - 日志列表限制为 50 条
   - 及时释放资源

5. **并发处理优化** (50-80% 提升)
   - 剪辑生成并行处理（批次大小=2）
   - 使用 Future.wait 并发执行

6. **UI 性能优化**
   - 进度更新节流（每 100ms）
   - 使用 RepaintBoundary 隔离重绘
   - 减少不必要的 setState

#### 性能对比（60秒视频测试）
| 指标 | 优化前 | 优化后 | 提升 |
|------|--------|--------|------|
| 总耗时 | 180s | 75s | **58%** ⚡ |
| 推理速度 | 100ms/帧 | 42ms/帧 | **58%** ⚡ |
| 内存占用 | 520MB | 280MB | **46%** 💾 |
| 剪辑生成 | 30s | 12s | **60%** ✂️ |

详细优化说明请查看 [PERFORMANCE_OPTIMIZATION.md](PERFORMANCE_OPTIMIZATION.md)

---

### 🎯 进球检测逻辑优化
参考 iOS 版本的 `BasketballLogicService`，优化了进球检测算法：

1. **增强校准逻辑**
   - 添加高线（highLine）：篮筐底部边界，用于判断篮球是否在上方
   - 添加进球区域（goalZone）：篮筐下方15%高度的判定区域
   - 更详细的校准日志输出

2. **改进进球判定**
   - 基于高线交互检测：记录篮球与篮筐的交互时间
   - 基于进球区域判定：篮球进入goalZone时触发检测
   - 时间窗口验证：确保交互到进球的时间在合理范围内（0.05~2.5秒）

3. **标签系统升级**
   - 支持多种标签格式：`rim/1/hoop/basket/class_1`（篮筐）
   - 支持多种标签格式：`ball/0/basketball/sport ball/class_0`（篮球）
   - 新增 `Detection.fromLabel()` 工厂方法自动识别标签

### ⚙️ 配置管理系统
全新的设置页面，支持所有检测参数的可视化配置：

**文件结构**：
- `lib/providers/settings_provider.dart` - 配置管理Provider（支持持久化）
- `lib/views/settings_view.dart` - 设置页面UI

**可配置参数**：
- **校准参数**
  - 篮筐置信度阈值（0.1~0.9）
  - 推理输入尺寸（320/480/640/800px）
  
- **检测参数**
  - 篮球置信度阈值（0.1~0.9）
  - 跳帧间隔（1~10帧）
  
- **进球判定**
  - 进球时间窗口（1~5秒）
  - 进球冷却时间（1~10秒）
  
- **高级选项**
  - 调试模式开关

**功能特性**：
- ✅ 本地持久化存储（SharedPreferences）
- ✅ 实时参数更新
- ✅ 一键重置默认值
- ✅ 参数调整建议提示

---

## 一、环境准备

### 必需软件
- Flutter SDK (3.0+)
- Xcode (iOS 开发)
- Android Studio (Android 开发)
- CocoaPods

### 验证环境
```bash
flutter doctor
```

---

## 二、快速启动

### 方式一：使用脚本（推荐）

```bash
cd /Users/grifftwu/IdeaProjects/HighlightMoment/highlight_moment_flutter

# 交互式菜单
./run.sh

# 或直接执行命令
./run.sh ios           # 运行 iOS 模拟器
./run.sh android       # 运行 Android 模拟器
./run.sh build-apk     # 打包 APK
```

### 方式二：手动命令

#### iOS 模拟器
```bash
cd highlight_moment_flutter

# 启动模拟器
open -a Simulator
xcrun simctl boot "iPhone 16 Pro"

# 运行项目
flutter run -d "iPhone 16 Pro"
```

#### Android 模拟器
```bash
cd highlight_moment_flutter

# 查看可用模拟器
emulator -list-avds

# 启动模拟器 (替换 Pixel_4_API_30 为你的模拟器名称)
emulator -avd Pixel_4_API_30 &

# 运行项目
flutter run -d emulator
```

#### 真机调试
```bash
# iOS 真机
flutter run -d ios

# Android 真机 (需开启 USB 调试)
flutter run -d android
```

---

## 三、打包发布

### iOS 打包

```bash
# 生成 Release 版本
flutter build ios --release

# 输出位置: build/ios/ipa/
# 然后用 Xcode 打开项目进行签名和发布
```

**注意**: iOS 打包需要 Apple 开发者账号和有效证书。

### Android 打包

#### APK (通用安装包)
```bash
flutter build apk --release

# 输出: build/app/outputs/flutter-apk/app-release.apk
```

#### AAB (Google Play)
```bash
flutter build appbundle --release

# 输出: build/app/outputs/bundle/release/app-release.aab
```

---

## 四、常用命令速查

| 命令 | 说明 |
|------|------|
| `flutter pub get` | 安装依赖 |
| `flutter clean` | 清理构建 |
| `flutter run` | 运行项目 |
| `flutter run -d chrome` | 运行 Web 版本 |
| `flutter devices` | 查看可用设备 |
| `flutter doctor` | 检查环境 |

---

## 五、常见问题

### 1. iOS 模拟器无法选择视频
**解决**: 将视频文件拖入模拟器窗口，自动添加到相册。

### 2. Pod install 失败
```bash
cd ios
rm -rf Pods Podfile.lock
pod install --repo-update
```

### 3. Android 模拟器启动慢
- 确保已启用硬件加速 (HAXM/Hyper-V)
- 在 Android Studio 中创建 x86_64 架构的模拟器

### 4. 真机调试无法连接
- iOS: 确保已信任开发者证书
- Android: 确保已开启 USB 调试，并授权电脑

---

## 六、项目结构

```
highlight_moment_flutter/
├── lib/
│   ├── main.dart              # 应用入口
│   ├── models/                # 数据模型
│   ├── services/              # 业务服务
│   ├── views/                 # 页面视图
│   └── widgets/               # 通用组件
├── assets/
│   └── models/best.onnx       # YOLO 模型
├── ios/                       # iOS 原生配置
├── android/                   # Android 原生配置
├── run.sh                     # 快速启动脚本
└── pubspec.yaml               # 依赖配置
```
