# SkillPay 上架说明（highlightmoment-cli）

本文件用于卖家把 `highlightmoment-cli` 上架到 SkillPay，不随买家技能包分发。

## 1. 技能包

已构建好的上传包：

```text
dist/highlightmoment-cli-skillpay.zip
```

重新构建：

```bash
.venv/bin/python scripts/build_skillpay_package.py
```

构建脚本会：

- 校验 `SKILL.md` 顶部 YAML frontmatter 的 `name`（`highlightmoment-cli`）
- 将 `SKILL.md`、`INSTALL.md`、`hm.py`、`requirements*.txt`、`src/`、`models/manifest.json`、`scripts/`、`tests/` 打包到 zip 根目录
- 排除 `.venv/`、ONNX 模型、`__pycache__/`、`.pytest_cache/`、`.git/`、`dist/`
- 校验 zip 不超过 SkillPay 的 3 MB 限制（当前约 88 KB）

买家安装后按 `INSTALL.md` 创建虚拟环境并运行 `models download`，模型从 `models/manifest.json` 中的 GitHub Release URL 下载并校验 sha256。

### 模型 Release（已发布）

`models-v1` Release 已创建并上传模型资产：

- 地址：<https://github.com/griftt/HighlightMoment/releases/tag/models-v1>
- 默认 4 类模型：`yolo26s_4cls_v2_20261222.onnx`（38,162,497 字节，sha256 `fcfc669a97b7f74c6a40e89cccb749e0e9b32afe2d3fdb70bddc7801a230ec34`）
- 历史 3 类回退模型：`yolo26s_3cls_mix_20261213.onnx`（38,170,290 字节，sha256 `8f1d2eff9b9dc3c436a9542641045dd483e4f5180c2fd14646e22bc76567ff61`）

## 2. 卖家上架步骤

1. 打开 SkillPay 创作者后台：<https://skillpay.alipay.com/creator/products>
2. 使用支付宝扫码登录。
3. 在「授权管理」完成两项签约（页面提示 `立即签约 0/2`）：
   - SkillPay 产品协议
   - 即刻收产品协议
4. 点击「上架新商品」，上传 `dist/highlightmoment-cli-skillpay.zip`。
5. 平台会读取 zip 根目录 `SKILL.md` 的 frontmatter：
   - `name: highlightmoment-cli`
   - `description: ...`
6. 补充商品定价、购买方式与商品说明，提交安全检测与审核。

> 上架已完成：2026-12-17 提交审核并通过，商品状态为「销售中」。

## 3. 商品文案建议

- **商品名称**：HighlightMoment CLI 篮球进球检测与剪辑
- **一句话简介**：本地运行的篮球录像进球检测工具，自动输出进球时间戳、前后精彩片段和复核缩略图。
- **详细说明**：
  - 适用：固定或移动机位的篮球比赛/训练录像。
  - 能力：检测球穿过篮筐得分的瞬间；输出事件时间戳、前后切片、复核缩略图；支持后台任务与进度查询。
  - 平台：macOS（CoreML Neural Engine/GPU/CPU + AVAssetReader/VideoToolbox 解码）与 Windows（CUDA/DirectML/CPU）。
  - 隐私：默认全程本地运行，视频和推理结果不上传服务器；仅首次使用需从 GitHub Release 下载 ONNX 模型。
  - 限制：第一版不含球员分组、号码识别、ReID 或战术统计；不处理非篮球视频。
- **定价**：买断制 ¥9.9（2026-12-17 已在 SkillPay 提交并通过审核，状态：销售中；商品 ID `P0806000217897711`，商户 ID `2088802337911327`）。
