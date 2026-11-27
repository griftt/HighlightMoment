# HighlightMoment

> 把一整场篮球录像丢进去，自动剪出所有进球。

一个**全程本地运行**的 macOS 应用：AI 自己找篮筐、自己判断进没进，把进球切成片段，再一键合成集锦。

**免费 · 开源 · 视频不上传**

![HighlightMoment 封面](design-demos/promo/card-1.png)

---

## 它解决什么问题

打完一场球，群里都在等集锦。1 小时的录像要剪出十几个进球，得从头拖到尾，剪完天都亮了。

这个工具把这步省掉：

1. 把整场录像拖进去
2. 等它自己跑完（1 小时素材约 15 分钟）
3. 删掉不要的片段，点一下合成

不用打点、不用标时间、不用对着时间线找球。

## 能做什么

- **自动锁筐**：开局 30 帧内锁定篮筐位置，之后只追踪篮球穿框轨迹
- **双阶段判定**：球进框 + 穿网才算进，砸铁弹飞、筐底顶网、远处干扰球都会被过滤
- **自动切片**：每个进球按「前 4 秒 / 后 2 秒」切出，可调
- **样片筛选**：左侧播放器 + 右侧缩略图网格，`←` `→` 切球，废片一键删
- **一键合成**：横屏原画，或 9:16 竖屏（直接发抖音/小红书）
- **参数可调**：严格 / 均衡 / 宽松三档判定，剪辑时长、导出目录都能改
- **中英双语**，自动跟随系统

## 拍摄要求（很重要）

识别效果高度依赖机位，**不满足这两条基本用不了**：

1. 相机**固定在篮下立柱**上，不要手持、不要晃
2. **篮筐必须完整拍进画面**，顶部居中最好

推荐用大疆 Action 这类超广角运动相机磁吸/绑在立柱上。App 里有内置的机位指南可以对照。

![怎么拍](design-demos/promo/card-2.png)

## 实测数据

| 素材时长 | 处理耗时 | 速度 | 帧率 |
|---|---|---|---|
| 19 分钟 | 258.8 秒 | **4.4× 实时** | 86–134 FPS |

按这个比例，**1 小时整场大约 15 分钟**跑完（M 系列芯片，1280×720 推理）。

## 使用流程

导入 → 自动分析 → 样片筛选 → 合成导出。

![样片筛选](design-demos/promo/card-3.png)

所有参数在设置里改，不用改代码：

![参数设置](design-demos/promo/card-4.png)

## 快速开始

**环境要求**

- macOS 15.0 及以上
- Xcode 16 及以上
- Apple Silicon 实测可用（Intel 未验证）

**构建**

```bash
git clone https://github.com/griftt/HighlightMoment.git
cd HighlightMoment
open HighlightMoment.xcodeproj
```

选择 `HighlightMoment` scheme，运行即可。命令行构建：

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

三者的分工：

- 想改 **UI / 产品行为** → `HighlightMoment/`
- 想改 **检测逻辑 / 切片** → `VideoAnalysisSDK/`
- 想改 **模型本身** → `ball-yolo/`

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
- ✅ 检测与切片链路完整（锁筐 → 判定 → 切片 → 合成）
- ⚠️ 仅支持 macOS，Windows 版本尚未开始
- ⚠️ 依赖固定机位，移动跟拍效果会明显下降
- ⚠️ 暂未接入 CI，构建需本地执行

## 贡献

Issue 和 PR 都欢迎。如果识别不准，附上机位截图和大致场景描述，会比单纯说「漏了一个球」好定位得多。

## License

**尚未指定开源协议。** 在你补充之前，默认保留所有权利（可以看代码，但不能直接商用或分发）。
建议补一个 [MIT](https://choosealicense.com/licenses/mit/) 或 [Apache-2.0](https://choosealicense.com/licenses/apache-2.0/)。
