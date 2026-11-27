# HighlightMoment

> 把一整场篮球录像丢进去，自动剪出所有进球。

**免费开源 · 全程本地运行 · 视频不上传**

![四步出片](design-demos/promo/flow.png)

---

## 下载安装

**[⬇️ 下载 v0.0.1 Beta](https://github.com/griftt/HighlightMoment/releases/tag/v0.0.1-beta)** · macOS 15.0+ · Intel / Apple Silicon 通用

打开 DMG，把 `HighlightMoment` 拖到 `Applications` 文件夹即可。

> **首次打开被系统拦住？** 这个项目没有付费 Apple 开发者账号，安装包未做公证，macOS 会提示「无法验证开发者」。
> 任选一种方式放行：
>
> - 打开 **系统设置 → 隐私与安全性**，页面底部点 **「仍要打开」**
> - 或在终端执行一次：
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/HighlightMoment.app
> ```

不想下载编译好的包，也可以从源码运行，见下面的 [快速开始](#快速开始)。

---

## 它解决什么问题

打完一场球，群里都在等集锦。1 小时的录像要剪出十几个进球，得从头拖到尾，剪完天都亮了。

这个工具把这一步省掉：整场录像丢进去，它自己找篮筐、判断进没进、把进球切成片段；你只负责删掉不要的、点一下合成。

## 能做什么

- **自动锁筐**：开局 30 帧内锁定篮筐，之后只追踪篮球穿框轨迹
- **双阶段判定**：进框 + 穿网才算进球，砸铁弹飞、筐底顶网、远处干扰球都会过滤
- **自动切片**：每个进球按「前 4 秒 / 后 2 秒」切出，时长可调
- **样片筛选**：左侧播放器 + 右侧缩略图，`←` `→` 切球，废片一键删
- **一键合成**：横屏原画，或 9:16 竖屏（直接发抖音/小红书）
- **参数可调**：严格 / 均衡 / 宽松三档，剪辑时长、导出目录都能改
- **中英双语**，跟随系统自动切换

## 拍摄要求（很重要）

识别效果高度依赖机位，不满足这两条基本用不了：

1. 相机**固定在篮下立柱**上，不要手持、不要晃
2. **篮筐必须完整拍进画面**，顶部居中最好

推荐大疆 Action 这类超广角运动相机磁吸或绑在立柱上，App 里有内置机位指南可以对照。

## 实测数据

| 素材时长 | 处理耗时 | 速度 | 帧率 |
|---|---|---|---|
| 19 分钟 | 258.8 秒 | **4.4× 实时** | 86–134 FPS |

按这个比例，**1 小时整场约 15 分钟**跑完（M 系列芯片，1280×720 推理）。

## 快速开始

要求：macOS 15.0+，Xcode 16+，Apple Silicon 实测可用（Intel 未验证）。

```bash
git clone https://github.com/griftt/HighlightMoment.git
cd HighlightMoment
open HighlightMoment.xcodeproj
```

选择 `HighlightMoment` scheme 运行即可。命令行构建：

```bash
xcodebuild build -project HighlightMoment.xcodeproj -scheme HighlightMoment -destination 'platform=macOS'
```

## 项目结构

```
HighlightMoment/          SwiftUI macOS 应用
VideoAnalysisSDK/         视频分析与切片（本地 Swift Package）
ball-yolo/                YOLO 训练 / CoreML 导出 / 检测实验
design-demos/promo/       宣传图素材与 HTML 源文件
docs/                     设计与配置文档
```

想改 UI 去 `HighlightMoment/`，想改检测逻辑去 `VideoAnalysisSDK/`，想重训模型去 `ball-yolo/`。

## 文档

- [运行和测试指南](运行和测试指南.md)
- [打包指南](打包指南.md)
- [权限配置指南](权限配置指南.md)
- [SDK 集成指南](集成SDK到HighlightMoment指南.md)
- [发布与分发](DISTRIBUTION_GUIDE.md)
- [编码规范](CODING_STANDARDS.md)
- [UI 设计风格](docs/ui-design-style.md)

## 当前状态

- ✅ macOS 应用可正常构建、运行
- ✅ 检测链路完整：锁筐 → 判定 → 切片 → 合成
- ⚠️ 仅支持 macOS，Windows 版本尚未开始
- ⚠️ 依赖固定机位，手持跟拍效果会明显下降
- ⚠️ 暂无 CI，构建需本地执行

## 贡献

Issue 和 PR 都欢迎。如果识别不准，附上机位截图和场景描述，会比「漏了一个球」好定位得多。

## License

[MIT](LICENSE) © 2026 griftt

可以自由使用、修改、商用和分发，保留版权声明即可。
