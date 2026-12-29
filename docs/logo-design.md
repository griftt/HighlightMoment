# HighlightMoment Logo 设计文档（2B 去网格纯净版）

## 一、设计背景

HighlightMoment 是一款 **AI 驱动的篮球比赛高光时刻自动检测与剪辑工具**，覆盖 macOS 与 iOS 双端。Logo 需在极小尺寸（16×16 菜单栏/Dock）到高分展示（1024×1024 App Store / 宣发视觉）全范围内清晰传达 **「投篮轨迹 + 精准锁定 + 篮球高光」** 三重核心心智。

当前定稿版本为 **「2B 去网格纯净版」**：以明亮通透的浅灰渐变底配合暖橙与冷灰双柔光，去除背景网格干扰，前景由一条渐粗物理抛物线导引至放大后的深蓝准星与四线对称篮球，兼具运动张力与专业 AI 检测工具的秩序感。

## 二、设计理念

### 2.1 核心表达

| 维度 | 关键词 | 视觉映射 |
|------|--------|----------|
| 运动属性 | 篮球、投篮瞬间 | 四线对称橙色篮球 + 渐粗物理抛物线 |
| AI / 算法属性 | 目标检测、精准锁定 | 放大深蓝准星环 + 白色四向刻度线 |
| 品牌调性 | 纯净、现代、专业 | 浅灰渐变底 + 暖橙/冷灰双氛围柔光（无网格底纹） |
| 情感传达 | 高光命中、视觉聚焦 | 轨迹由浅渐浓、由细渐粗汇入橙色光晕核心 |

### 2.2 双版本源文件规范

两份矢量源文件统一归档于 `docs/assets/`：

| 版本 | 归档路径 | 适用场景 | 透明通道要求 |
|------|----------|----------|--------------|
| **macOS / 通用圆角透明底版（Squircle Clean）** | `docs/assets/app-icon-2b-clean.svg` | macOS `AppIcon.appiconset`、官网、视频/封面宣发素材 | RGBA（四角透明 + 圆角底板外投影） |
| **iOS / 满幅无透明边版（Avatar Clean）** | `docs/assets/app-icon-2b-avatar-clean.svg` | iOS `AppIcon.appiconset`、社媒头像等由系统裁切圆角的场景 | **RGB 无 Alpha 通道**（满幅浅灰渐变底） |

## 三、色彩方案

### 3.1 背景与氛围光

| 色彩角色 | 色值 (Hex) | 不透明度 / 位置 | 用途 |
|----------|------------|-----------------|------|
| 浅灰底渐变起点 | `#fbfcfd` | 0% (左上) | 底板背景高光端 |
| 浅灰底渐变中段 | `#f4f6fa` | 55% | 底板主基调 |
| 浅灰底渐变终点 | `#eaedf5` | 100% (右下) | 底板微冷阴影端 |
| 暖橙柔光 | `#ff9d66` | 8.5%（Squircle）/ 9%（Avatar），左上角 | 呼应篮球与投篮能量 |
| 冷灰柔光 | `#94a3b8` | 14.5%（Squircle）/ 15%（Avatar），右下角 | 平衡画面冷暖与层次 |
| 底板内描边 / 外描边 | `#ffffff` / `#0f172a` | 85%（2px）/ 8%（1.5px） | Squircle 玻璃质感光边与轮廓界定 |

### 3.2 核心前景（抛物线、准星与篮球）

| 色彩角色 | 色值 (Hex) | 渐变 / 用途 |
|----------|------------|-------------|
| 抛物线渐粗轨迹 (`arc-g`) | `#fac8b0` (45%) → `#ff864a` (90%) → `#ff5e1a` (100%) → `#f0470a` (100%) | 从起点圆点 `#f7b699`（白描边）渐粗跃升至准星 |
| 深蓝准星主体 (`navy-g`) | `#193978` (0%) → `#102859` (55%) → `#0a1b3d` (100%) | 外包纯白描边环 `#ffffff`，附深蓝投影 `#0c1e46` (26%) |
| 准星内发光晕 (`halo-g`) | `#ff6b22` (68%: 45% → 100%: 0%) | 准星内部与篮球外沿的暖橙光环 |
| 四向准星刻度 | `#ffffff` (92%) | 上/下/左/右 4 条圆头短刻度线 |
| 篮球径向渐变 (`ball-g`) | `#ffa34d` (0%) → `#ff6b22` (46%) → `#e8490c` (88%) → `#c93805` (100%) | 球体光源偏左上 (`cx=38%, cy=32%`) |
| 篮球四线纹路 | `#0f2557` | 深蓝四线对称纹路，呼应深蓝准星 |
| 球面高光 | `#fff4e6` (56%) | 左上旋转 `-28°` 椭圆高光 |

## 四、图形结构与几何规格

以矢量画布 `viewBox="0 0 512 512"`（默认导出 `1024×1024`）为基准：

### 4.1 层级顺序（从底到顶）

1. **底板层**
   - Squircle 版：`x=44, y=44, width=424, height=424, rx=96, ry=96`（约占画布 82.8%，符合 macOS 图标安全区），附外投影 `sq-shadow` (`dy=10, stdDeviation=12, #0f172a @ 16%`)。
   - Avatar 版：`x=0, y=0, width=512, height=512` 满幅无缝铺满。
2. **双氛围柔光层** — 左上暖橙大圆柔光 + 右下冷灰大圆柔光（纯净无网格）。
3. **渐粗物理抛物线层** — 起于左下 `(118, 368)`（Avatar 版整体平移 `(-6, 2)`），经最高点弧顶平滑转向右侧落入准星，尾部渐粗形成强方向动势；起点配 `r=6` 圆点标记。
4. **放大深蓝准星层** — 圆心位于 `(332, 212)`（Avatar 版为 `(326, 214)`）：
   - 外白环 `r=76` + 深蓝环 `r=71.5`，附投影 `ret-shadow` (`dy=6, stdDeviation=8, #0c1e46 @ 26%`)
   - 内橙光晕 `r=59`
   - 四向白色刻度线（长 `12`，线宽 `4`，圆头端点）
5. **四线对称篮球层** — 同心于准星，半径 `r=49`：
   - 球体裁切内绘制主横弧线、主纵弧线（线宽 `4.5`）与左右对称侧弧线（线宽 `4`，右弧不透明度 `0.85`）
   - 左上角 `rx=11, ry=8` 倾斜 `-28°` 柔和高光椭圆
6. **外轮廓收边层**（仅 Squircle 版）— 圆角矩形 `1.5px` 低透明度深色外描边，保证浅色背景下的边界清晰度。

## 五、多端输出规格与生成方式

### 5.1 仓库内 AppIcon 资产

| 平台 | 目录 / 文件 | 矢量源 | 精确像素尺寸 | 透明通道 |
|------|-------------|--------|--------------|----------|
| **macOS** | `HighlightMoment/macOS/Assets.xcassets/AppIcon.appiconset/icon_16x16.png` | `app-icon-2b-clean.svg` | 16×16 | RGBA (有 Alpha) |
| **macOS** | `HighlightMoment/macOS/Assets.xcassets/AppIcon.appiconset/icon_16x16@2x.png` | `app-icon-2b-clean.svg` | 32×32 | RGBA (有 Alpha) |
| **macOS** | `HighlightMoment/macOS/Assets.xcassets/AppIcon.appiconset/icon_32x32.png` | `app-icon-2b-clean.svg` | 32×32 | RGBA (有 Alpha) |
| **macOS** | `HighlightMoment/macOS/Assets.xcassets/AppIcon.appiconset/icon_32x32@2x.png` | `app-icon-2b-clean.svg` | 64×64 | RGBA (有 Alpha) |
| **macOS** | `HighlightMoment/macOS/Assets.xcassets/AppIcon.appiconset/icon_128x128.png` | `app-icon-2b-clean.svg` | 128×128 | RGBA (有 Alpha) |
| **macOS** | `HighlightMoment/macOS/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png` | `app-icon-2b-clean.svg` | 256×256 | RGBA (有 Alpha) |
| **macOS** | `HighlightMoment/macOS/Assets.xcassets/AppIcon.appiconset/icon_256x256.png` | `app-icon-2b-clean.svg` | 256×256 | RGBA (有 Alpha) |
| **macOS** | `HighlightMoment/macOS/Assets.xcassets/AppIcon.appiconset/icon_256x256@2x.png` | `app-icon-2b-clean.svg` | 512×512 | RGBA (有 Alpha) |
| **macOS** | `HighlightMoment/macOS/Assets.xcassets/AppIcon.appiconset/icon_512x512.png` | `app-icon-2b-clean.svg` | 512×512 | RGBA (有 Alpha) |
| **macOS** | `HighlightMoment/macOS/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png` | `app-icon-2b-clean.svg` | 1024×1024 | RGBA (有 Alpha) |
| **iOS** | `HighlightMoment/iOS/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` | `app-icon-2b-avatar-clean.svg` | 1024×1024 | **RGB (无 Alpha)** |

### 5.2 渲染命令参考

使用 `resvg` 从归档 SVG 精确渲染 PNG，确保小尺寸无重采样糊边；iOS 图标渲染后需移除 Alpha 通道以满足 App Store Connect 校验要求：

```bash
# macOS 圆角透明底图标示例
resvg --width 1024 --height 1024 \
  docs/assets/app-icon-2b-clean.svg \
  HighlightMoment/macOS/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png

# iOS 满幅不透明图标（渲染后转为无 Alpha 的 RGB PNG）
resvg --width 1024 --height 1024 \
  docs/assets/app-icon-2b-avatar-clean.svg /tmp/app-icon-ios-rgba.png
python3 -c 'from PIL import Image; Image.open("/tmp/app-icon-ios-rgba.png").convert("RGB").save("HighlightMoment/iOS/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png", "PNG", optimize=True)'
rm -f /tmp/app-icon-ios-rgba.png
```

### 5.3 宣发与官网资产

本地宣发工具链（`promo/`）与落地页（`website/`）中的活跃图标副本统一基于 `docs/assets/app-icon-2b-clean.svg` 按原位尺寸导出（宣发工具 `1024×1024`、网站 `192×192`），确保软件内、封面、宣传视频与官网的品牌形象完全一致。

## 六、版本演进记录

- **v2（2B 去网格纯净版，当前）**：从深色暗底 + 星芒方案升级为浅灰渐变底 + 暖橙/冷灰双柔光 + 渐粗物理抛物线 + 放大深蓝准星与四线对称篮球；改用矢量 SVG 源 + `resvg` 精确渲染，并同步提供 macOS Squircle 与 iOS 无透明通道满幅双版本。
- **v1（历史归档）**：早期深蓝黑背景 + 橙色篮球 + 八角 AI 星芒方案（曾由根目录 `generate_icon.swift` 生成）。
