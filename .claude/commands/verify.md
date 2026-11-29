---
description: 提交前验证：构建 + 单元测试，给出「可提交 / 不可提交」
allowed-tools: Bash(xcodebuild:*), Bash(rtk:*), Read, Grep, Glob
---

按顺序执行，任一步失败即停：

1. `xcodebuild build -project HighlightMoment.xcodeproj -scheme HighlightMoment -destination 'platform=macOS'`
2. `xcodebuild test -project HighlightMoment.xcodeproj -scheme HighlightMoment -destination 'platform=macOS' -parallel-testing-enabled NO -only-testing:HighlightMomentTests`

> 必须关并行测试，否则本机会卡在 testmanagerd 交付阶段，见 `/test`。

然后输出一句话结论：

- **可提交** —— 构建通过 + 单元测试全绿（注明跑了多少个测试）
- **不可提交** —— 贴失败摘要，说明卡在哪一步

## 附加检查（只在结论为「可提交」时做）

- `git status --short`：是否有本次任务之外的文件被意外修改
- 改了 `Localizable.strings` 的话，检查 `en` 和 `zh-Hans` 两个文件 key 是否一致
- 改了 `HighlightMoment.xcodeproj/project.pbxproj` 的话，确认没改动签名相关设置

不要为了让测试变绿去改测试本身——除非测试断言确实写错了，并说明理由。
