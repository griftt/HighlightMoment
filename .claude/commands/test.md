---
description: 跑 HighlightMoment 测试（默认只跑单元测试）
argument-hint: [all | ui | <TestClassName>]
allowed-tools: Bash(xcodebuild:*), Bash(rtk:*)
---

跑测试。参数：`$ARGUMENTS`。

## 命令选择

| 参数 | 命令 |
|---|---|
| 空 | 只跑单元测试（最快） |
| `all` | 单元 + UI 测试 |
| `ui` | 只跑 `HighlightMomentUITests` |
| `RimMarkSetTests` 这类类名 | `-only-testing:HighlightMomentTests/<类名>` |

默认（空参数）：

```bash
xcodebuild test -project HighlightMoment.xcodeproj -scheme HighlightMoment -destination 'platform=macOS' -parallel-testing-enabled NO -only-testing:HighlightMomentTests
```

全量：

```bash
xcodebuild test -project HighlightMoment.xcodeproj -scheme HighlightMoment -destination 'platform=macOS' -parallel-testing-enabled NO
```

**必须带 `-parallel-testing-enabled NO`。** 本机开并行时，xcodebuild 会卡在 testmanagerd 交付用例阶段：测试宿主已启动、日志里一条用例都不出现、xcodebuild CPU 0%，可以卡十几分钟不结束。

如果已经构建过，用 `test-without-building` 更快，也避开重复签名：

```bash
xcodebuild test-without-building -project HighlightMoment.xcodeproj -scheme HighlightMoment -destination 'platform=macOS' -parallel-testing-enabled NO -only-testing:HighlightMomentTests
```

## 硬规则

1. **绝对不要给 test 加 `CODE_SIGNING_ALLOWED=NO`**。UI 测试的 runner 未签名会被系统杀掉，报 `Test crashed with signal kill before starting test execution`。单测加了能过，所以「单测通过」不代表写法对。
2. 测试 target 的 `DEVELOPMENT_TEAM` 必须是 `TC6DL8N6MU`，和 App 一致，否则测试 bundle 载入宿主 App 时报 Team ID 不一致。
3. 测试框架两种并存：`HighlightMomentTests.swift` 用 Swift Testing（`@Test` / `#expect`），其余用 XCTest。新增测试跟随同类文件的写法，不要混用。
4. 输出里同时出现 `Executed N tests` 和 `✔ Test run with N test`，后者是 Swift Testing 的，不要把两者相加当重复。

## 回报格式

- 通过 / 失败 / 跳过 数量，总耗时
- 每条失败：测试名 + 首个断言错误信息 + `file:line`
- 如果是编译失败，直接报编译错误，不要报成「测试失败」
- 不贴完整日志；需要细节时再用 `-resultBundlePath` 查
