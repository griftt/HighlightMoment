import os
from ultralytics import YOLO

# 1. 加载你训练好的 .pt 模型
# 可用环境变量覆盖：HM_PT_MODEL / HM_IMGSZ
MODEL_PATH = os.environ.get(
    "HM_PT_MODEL",
    "runs/detect/runs/train/yolo26s_640_train_hd_person/weights/best.pt",
)
IMGSZ = int(os.environ.get("HM_IMGSZ", "640"))

if not os.path.exists(MODEL_PATH):
    raise SystemExit(f"❌ 找不到模型: {MODEL_PATH}\n   用 HM_PT_MODEL=/path/to/best.pt 指定，或改脚本里的默认路径。")

model = YOLO(MODEL_PATH)

# 2. 导出为 CoreML
# format='coreml': 目标格式
# imgsz: 必须固定分辨率，且与 App 侧推理尺寸一致（当前 App 用 640）
# nms=True: 关键！让模型直接输出最终框，减少 Python/Swift 侧计算量
# half=True: 使用 FP16 半精度（速度快，精度几乎无损，M芯片原生支持）
model.export(format="coreml", imgsz=IMGSZ, nms=True, half=True)
