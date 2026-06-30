# Python 进球检测调试工具说明

## 文件说明

`goal_detection_debug.py` - 完整实现了 VideoAnalysisSDK 的进球检测逻辑的可视化调试工具

## 核心检测逻辑

### 1. 校准阶段 (Calibration)

```python
# 收集 30 帧篮筐位置
calibration_buffer = []  # 收集篮筐位置
if len(calibration_buffer) >= 30:
    # 计算平均位置，锁定篮筐
    rim_box = average(calibration_buffer)
    
    # 计算上方检测区域
    target_zone = {
        x: rim_box.minX - 0.01,
        y: rim_box.minY - 0.06,  # 上方 6%
        width: rim_box.width + 0.02,
        height: 0.06
    }
    
    # 计算下方检测区域（关键）
    below_target_zone = {
        x: rim_box.minX - 0.01,
        y: rim_box.maxY,  # 从篮筐底部开始
        width: rim_box.width + 0.02,
        height: 0.08  # 下方 8%
    }
```

### 2. 进球检测逻辑 (Event Detection)

```python
def detect_goal(ball_position, timestamp):
    # 条件1: 冷却时间检查
    if timestamp - last_event_time < 3.0:
        return False  # 冷却中
    
    # 条件2: 检测交互
    has_interaction = False
    
    # 2.1 距离检测
    distance = calculate_distance(ball_center, rim_center)
    if distance < 0.20:  # interactionDistanceThreshold
        has_interaction = True
        last_interaction_time = timestamp
    
    # 2.2 扩展区域检测
    expanded_rect = expand(rim_box, 0.10)  # expansionFactor
    if ball_center in expanded_rect:
        has_interaction = True
        last_interaction_time = timestamp
    
    # 条件3: 检测区域
    in_upper_zone = ball_center in target_zone
    in_below_zone = ball_center in below_target_zone  # 关键
    
    in_valid_zone = in_below_zone or in_upper_zone
    
    # 条件4: 进球判定
    if in_valid_zone and has_interaction:
        time_diff = abs(timestamp - last_interaction_time)
        
        if time_diff <= 2.5:  # eventWindow
            last_event_time = timestamp
            return True  # 🎉 进球！
    
    return False
```

## 可视化元素

### 颜色说明

| 颜色 | 元素 | 说明 |
|-----|------|------|
| 🟢 绿色 | 篮筐 (RIM) | 检测到的篮筐位置 |
| 🔵 蓝色 | 上方区域 (UPPER ZONE) | 篮筐上方检测区 |
| 🔴 红色 | 下方区域 (BELOW ZONE) | 篮筐下方检测区（关键） |
| 🟡 黄色虚线 | 扩展区域 | 交互检测的扩展区域 |
| 🟣 紫色圆圈 | 交互距离 | 距离检测的范围 |
| 🟠 橙色 | 篮球 (BALL) | 检测到的篮球 |
| 🟡 黄色轨迹 | 球的轨迹 | 最近30帧的球位置 |

### 信息面板

左上角显示：
- 当前时间
- 校准状态
- 帧数统计
- 检测状态
- 配置参数

## 配置参数对照表

| Python 参数 | Swift 参数 | 默认值 | 说明 |
|------------|-----------|--------|------|
| `CONF_THRESHOLD_BALL` | `confidenceThreshold` | 0.15 | 篮球置信度阈值 |
| `CONF_THRESHOLD_RIM` | `confidenceThreshold` | 0.15 | 篮筐置信度阈值 |
| `CALIBRATION_FRAMES` | `calibrationFrames` | 30 | 校准帧数 |
| `TARGET_ZONE_HEIGHT` | `targetZoneHeight` | 0.06 | 上方区域高度 |
| `TARGET_ZONE_BELOW_HEIGHT` | `targetZoneBelowHeight` | 0.08 | 下方区域高度 |
| `TARGET_ZONE_H_EXPANSION` | `targetZoneHorizontalExpansion` | 0.01 | 水平扩展 |
| `INTERACTION_DISTANCE` | `interactionDistanceThreshold` | 0.20 | 交互距离阈值 |
| `EXPANSION_FACTOR` | `expansionFactor` | 0.10 | 扩展区域系数 |
| `EVENT_WINDOW` | `eventWindow` | 2.5 | 事件时间窗口(秒) |
| `EVENT_COOLDOWN` | `eventCooldown` | 3.0 | 事件冷却时间(秒) |

## 使用方法

### 1. 修改配置

```python
# 在文件顶部修改
VIDEO_PATH = "你的视频路径"
MODEL_PATH = "你的模型路径"
START_MIN = 0  # 从第几分钟开始

# 调整检测参数
class DetectionConfig:
    TARGET_ZONE_HEIGHT = 0.06       # 上方区域
    TARGET_ZONE_BELOW_HEIGHT = 0.08 # 下方区域
    INTERACTION_DISTANCE = 0.20     # 交互距离
    EVENT_WINDOW = 2.5              # 时间窗口
    EVENT_COOLDOWN = 3.0            # 冷却时间
```

### 2. 运行脚本

```bash
python goal_detection_debug.py
```

### 3. 快捷键操作

- `空格` - 暂停/继续
- `F` - 下一帧（暂停时）
- `D` - 快进 5秒
- `A` - 快退 5秒
- `Q` - 退出

## 调试技巧

### 场景1: 误判（假阳性）

如果看到不是进球却判定为进球：

```python
# 减小空间参数
TARGET_ZONE_HEIGHT = 0.04          # 0.06 → 0.04
TARGET_ZONE_BELOW_HEIGHT = 0.06    # 0.08 → 0.06
INTERACTION_DISTANCE = 0.12        # 0.20 → 0.12

# 缩短时间窗口
EVENT_WINDOW = 1.5                 # 2.5 → 1.5

# 提高置信度
CONF_THRESHOLD_BALL = 0.5          # 0.15 → 0.5
```

### 场景2: 漏检（假阴性）

如果进球了却没检测到：

```python
# 增大空间参数
TARGET_ZONE_BELOW_HEIGHT = 0.12    # 0.08 → 0.12
INTERACTION_DISTANCE = 0.25        # 0.20 → 0.25

# 延长时间窗口
EVENT_WINDOW = 3.5                 # 2.5 → 3.5

# 降低置信度
CONF_THRESHOLD_BALL = 0.1          # 0.15 → 0.1
```

### 场景3: 观察检测过程

1. 暂停视频（空格）
2. 逐帧查看（F键）
3. 观察：
   - 球是否进入下方区域（红色框）
   - 是否有交互（紫色圆圈或黄色虚线框）
   - 信息面板显示的状态

## 检测流程图

```
开始
  ↓
校准阶段 (30帧)
  ├─ 检测篮筐
  ├─ 计算平均位置
  ├─ 设置上方区域
  └─ 设置下方区域 ✨
  ↓
检测阶段
  ↓
检测到篮球？
  ├─ 否 → 继续
  └─ 是 ↓
  
冷却时间已过？
  ├─ 否 → 继续
  └─ 是 ↓
  
检测交互
  ├─ 距离 < 0.20？
  └─ 在扩展区域内？
  ↓
有交互？
  ├─ 否 → 继续
  └─ 是 ↓
  
检测区域
  ├─ 在下方区域？✨ (优先)
  └─ 在上方区域？
  ↓
在有效区域？
  ├─ 否 → 继续
  └─ 是 ↓
  
时间窗口满足？
  ├─ 否 → 继续
  └─ 是 ↓
  
🎉 进球！
```

## 关键改进点

### 下方区域检测

这是最重要的改进：

```python
# 旧逻辑：只检测上方
if ball in upper_zone and has_interaction:
    goal = True

# 新逻辑：优先检测下方
if (ball in below_zone or ball in upper_zone) and has_interaction:
    goal = True
    if ball in below_zone:
        confidence = "高"  # 球真正穿过篮筐
    else:
        confidence = "中"  # 球可能只是接近
```

### 可视化优势

- 🎯 实时看到所有检测区域
- 📊 清楚了解检测状态
- 🔍 逐帧分析问题
- ⚙️ 快速调整参数

## 输出示例

运行结束后会显示：

```
✅ 视频播放结束
📊 最终统计:
   总帧数: 5420
   篮筐检测帧: 5380
   篮球检测帧: 1250
   进球事件: 3

🎯 进球列表:
   1. 时间=45.23s, 帧=1357, 类型=下方区域(高置信)
   2. 时间=128.67s, 帧=3860, 类型=下方区域(高置信)
   3. 时间=201.45s, 帧=6044, 类型=上方区域(可能)
```

## 与 Swift SDK 的对应关系

| Swift 类/方法 | Python 对应 |
|--------------|------------|
| `VideoAnalysisConfig` | `DetectionConfig` 类 |
| `AnalysisLogicService` | 主检测逻辑函数 |
| `processCalibration()` | `process_calibration()` |
| `processEventDetection()` | `process_event_detection()` |
| `targetZone` | `state.target_zone` |
| `belowTargetZone` | `state.below_target_zone` |
| `lastInteractionTime` | `state.last_interaction_time` |
| `lastEventTime` | `state.last_event_time` |

## 总结

这个 Python 工具完整实现了 Swift SDK 的检测逻辑，并提供了：

✅ 实时可视化所有检测区域
✅ 详细的状态信息显示
✅ 灵活的参数调整
✅ 逐帧调试能力
✅ 完整的统计信息

使用这个工具可以：
- 验证检测逻辑是否正确
- 找出误判和漏检的原因
- 优化参数配置
- 理解检测过程
