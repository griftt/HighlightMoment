# Bundled On-Device Models Slot

ClipHoop bundles all inference models offline inside the installer/APK.
No first-launch cloud model downloads are performed.

During integration / release packaging, place ONNX / ORT / TFLite model artifacts here
(e.g. `yolo26s_4cls.onnx`, `osnet_shooter.onnx`) so Tauri bundles them into `models/`.
