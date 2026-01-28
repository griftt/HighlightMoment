# AGENTS.md - Highlight Moment iOS/macOS Projects (Main focus)

This document provides practical guidelines and workflows for AI agents and human developers working on the iOS and macOS portions of the Highlight Moment project. It focuses on build, lint, test pipelines, code style conventions, and collaboration patterns. Flutter-based parts are explicitly out of scope for this document.

## 1) Scope and audience
- Primary focus: iOS (Swift/Objective-C) and macOS (Swift/Objective-C) implementations within this repository.
- Secondary focus: cross-platform integration touchpoints, where relevant to native iOS/macOS modules.
- Audience: engineers, build agents, QA, and automation scripts; agents should follow this document when operating on iOS/macOS code paths.

## 2) Build and run commands
- Project discovery: determine whether the project uses Xcode project (.xcodeproj) or workspace (.xcworkspace). Use the appropriate path in commands.
- iOS targets
  - Install dependencies (CocoaPods or Swift Package Manager if used):
    - CocoaPods: pod install --repo-update
    - SwiftPM: xcodebuild -resolvePackageDependencies or Xcode will resolve automatically during build
  - Build for a simulator:
    - Workspace/project-based (example):
      xcodebuild -workspace HighlightMoment.xcworkspace -scheme HighlightMoment -destination 'platform=iOS Simulator,OS=latest,name=iPhone 14' clean build
    - Project-based (example):
      xcodebuild -project HighlightMoment.xcodeproj -scheme HighlightMoment -destination 'platform=iOS Simulator,OS=latest,name=iPhone 14' clean build
  - Run on a simulator via xcrun:
      xcrun simctl boot 'iPhone 14'

- macOS targets
  - Build for macOS (release/debug):
      xcodebuild -project HighlightMoment.xcodeproj -scheme HighlightMoment-macOS -destination 'platform=macOS,arch=x86_64' clean build

- Running tests (XCTest)
  - For iOS/macOS using workspace:
      xcodebuild test -workspace HighlightMoment.xcworkspace -scheme HighlightMoment -destination 'platform=iOS Simulator,name=iPhone 14,OS=latest' -runtime $RUNTIME
  - Using a project:
      xcodebuild test -project HighlightMoment.xcodeproj -scheme HighlightMoment -destination 'platform=iOS Simulator,name=iPhone 14,OS=latest'

- Quick validation: use the built-in Xcode UI for quick smoke tests when necessary.

- CI integration note: on macOS runners (GitHub Actions), use macos-latest (or macos-xx) with proper codesigning setup.

## 3) Linting, formatting, and static checks
- SwiftLint: lint in CI or locally to catch style violations
  - Run: swiftlint lint --quiet
- SwiftFormat: automatic formatting for Swift sources
  - Run: swift format .
- If there is a separate lint tool for Objective-C, run its checks as configured (e.g., OCLint, clang-tidy if used in your project).
- Unit/UI tests: run XCTest suite via xcodebuild test as shown above.

## 4) Code style guidelines
- Language: Swift preferred for new code; Objective-C only where necessary.
- Naming: CamelCase for types and methods; lowerCamelCase for variables; constants in UPPER_SNAKE_CASE or k-prefix in Swift depending on team convention.
- Access control: explicit access modifiers (public/internal/private) for API boundaries.
- Error handling: use Result<T, Error> or do/catch where appropriate; propagate meaningful errors.
- Optionals: use optional binding (if let/guard let) to unwrap safely; avoid force unwraps.
- Imports: organize by system frameworks, third-party, local modules; avoid circular imports.
- Threading: use async/await where possible; dispatch to main queue only for UI work.
- UI and architecture: MVVM/C MVVM or a project-specific pattern; separate concerns with clear boundaries between view, view-model, and model.
- Testing: add targeted unit tests for critical paths; ensure tests are hermetic and deterministic; mock network and IO as needed.

## 5) Cursor and Copilot guidance
- Cursor rules directory: .cursor/rules/ or .cursorrules (if present). If absent, note that this repository does not currently enforce cursor rules here.
- Copilot instructions: If there is a .github/copilot-instructions.md, follow its guidance for code generation and safety.
- Always document any generated code with comments indicating intent, risks, and trade-offs where necessary.

## 6) Directory structure and conventions (iOS/macOS)
- Typical Swift sources live under Sources/; tests under Tests/.
- Resources placed under Resources/ or asset catalogs as appropriate.
- Use Swift Package Manager or CocoaPods as dependency managers per project configuration.
- Follow the project's existing conventions for: naming, error handling, and tests.

## 7) Collaboration and review
- Use pull requests with clear descriptions; reference issue IDs where applicable.
- Run local builds and tests before opening PRs.
- Include automated tests for new features or bug fixes.

## 8) Evidence and verification
- For each task: provide a brief summary of what changed, the commands used to verify, and the test results.
- Include a note about any known issues or follow-up work.

## 9) Open questions and decisions
- If multiple architectures exist (e.g., a distinct macOS app target vs. iOS app target), document the decision and create separate work items for each.

---

This document can be extended with project-specific CI configuration, code signing steps, and platform-specific tips as the codebase evolves.

## 10) Targets/Schemes/Workspaces - 定制化命令与测试流程
- 目标：在 iOS/macOS 项目中，针对多 Target/Schemes/Workspaces 场景，提供稳定的构建与测试流程。
- 1) 自动检测 workspace 与 project
```bash
#!/usr/bin/env bash
set -euo pipefail

# 快速检测当前目录下的 workspace 与 project
WS=$(ls -1 *.xcworkspace 2>/dev/null | head -n1 || true)
PRJ=$(ls -1 *.xcodeproj 2>/dev/null | head -n1 || true)
if [[ -n "$WS" ]]; then
  echo "Using workspace: $WS"
else
  echo "Workspace not found, using project: $PRJ"
fi
```
- 2) 列出可用的 Scheme
```bash
if [[ -n "$WS" ]]; then
  xcodebuild -list -workspace "$WS"
else
  xcodebuild -list -project "$PRJ"
fi
```
- 3) 构建示例（iOS 模拟器）
```bash
SCHEME="HighlightMoment"  # 根据实际情况替换
DEST="platform=iOS Simulator,OS=latest,name=iPhone 14"
if [[ -n "$WS" ]]; then
  xcodebuild -scheme "$SCHEME" -workspace "$WS" -destination "$DEST" clean build
else
  xcodebuild -scheme "$SCHEME" -project "$PRJ" -destination "$DEST" clean build
fi
```
- 4) 构建示例（macOS）
```bash
DEST_MAC="platform=macOS,arch=x86_64"
SCHEME_MAC="HighlightMoment-macOS"  # 替换为实际 macOS Scheme
if [[ -n "$WS" ]]; then
  xcodebuild -scheme "$SCHEME_MAC" -workspace "$WS" -destination "$DEST_MAC" clean build
else
  xcodebuild -scheme "$SCHEME_MAC" -project "$PRJ" -destination "$DEST_MAC" clean build
fi
```
- 5) 依赖安装（Pod/SwiftPM）
```bash
if [ -f Podfile ]; then
  pod install --repo-update
fi
```
- 6) 运行测试（iOS 模拟器）
```bash
DEST_TST="platform=iOS Simulator,name=iPhone 14,OS=latest"
SCHEME_TEST="HighlightMoment"  # 替换为实际 Scheme
if [[ -n "$WS" ]]; then
  xcodebuild test -scheme "$SCHEME_TEST" -workspace "$WS" -destination "$DEST_TST"
else
  xcodebuild test -scheme "$SCHEME_TEST" -project "$PRJ" -destination "$DEST_TST"
fi
```
- 7) 运行单独测试（类/方法）
```bash
-only-testing:MyTarget/MyTestClass
-only-testing:MyTarget/MyTestName
-only-testing:MyTarget/MyTestFile
```
- 8) Derived Data 与并行测试
```bash
DD_PATH=$(pwd)/DerivedData
for SC in "HighlightMoment" "HighlightMoment-macOS"; do
  if [[ -n "$WS" ]]; then
    xcodebuild -scheme "$SC" -workspace "$WS" -derivedDataPath "$DD_PATH" -destination "platform=iOS Simulator,name=iPhone 14" test
  else
    xcodebuild -scheme "$SC" -project "$PRJ" -derivedDataPath "$DD_PATH" -destination "platform=iOS Simulator,name=iPhone 14" test
  fi
done
```
- 9) 代码签名（CI 场景）
```bash
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
export DEVELOPMENT_TEAM="YOUR_TEAM_ID"
export CODE_SIGN_IDENTITY="Apple Development"
export PROVISIONING_PROFILE_SPECIFIER="YOUR_PROFILE_ID"
```
- 10) 持续集成示例（macOS runner）
```yaml
name: CI - iOS/macOS
on: [push, pull_request]
jobs:
  ios_mac:
    runs-on: macos-latest
    steps:
      - uses: actions/checkout@v4
      - name: Install dependencies
        run: |
          gem install cocoapods
          pod install --repo-update || true
      - name: Build & Test
        run: |
          ./scripts/ci-iosmac.sh
```
- 11) 验证要点（证据）
请在完成每个步骤后记录：执行命令、输出摘要、构建/测试结果、遇到的警告与解决方案。
