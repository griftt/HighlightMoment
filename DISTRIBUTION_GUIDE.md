# macOS 应用分发指南 (Distribution Guide)

为了让其他用户可以在 macOS 上顺利安装和运行你的应用（避免“无法打开”或“恶意软件”警告），你需要对应用进行**代码签名 (Code Signing)** 和 **公证 (Notarization)**。

## 1. 准备工作

### 1.1 Apple Developer Program
你需要加入 [Apple Developer Program](https://developer.apple.com/programs/) (年费 $99)。

### 1.2 创建证书
1. 打开 Xcode -> Settings -> Accounts。
2. 登录你的 Apple ID。
3. 点击 "Manage Certificates..."。
4. 点击 "+" 选择 **Developer ID Application**。
   - 这将生成用于分发 Mac App 的签名证书。

### 1.3 配置公证凭证 (Notarization Credentials)
为了自动化公证流程，你需要配置本地密钥链凭证。

1. 登录 [App Store Connect](https://appstoreconnect.apple.com/)。
2. 转到 Users and Access -> Keys。
3. 生成一个新的 API Key (类型选择 "App Manager" 或 "Developer")。
4. 下载 `.p8` 私钥文件（保存好，只能下载一次）。
5. 记下 **Key ID** 和 **Issuer ID**。

在终端中运行以下命令保存凭证（替换对应的值）：

```bash
xcrun notarytool store-credentials "AC_PASSWORD" \
           --apple-id "你的AppleID邮箱" \
           --team-id "你的TeamID" \
           --password "你的App专用密码"
```
*注：推荐使用 App 专用密码 (App-Specific Password) 方式，或者上述的 API Key 方式。上面的命令演示的是使用 App 专用密码的方式，profile 名称命名为 `AC_PASSWORD`，在打包脚本中会用到。*

## 2. 使用打包脚本

### 2.1 推荐：一键签名 + 公证（`scripts/release-notarize.sh`）

拿到证书并配置好公证凭证后，直接运行：

```bash
./scripts/release-notarize.sh
```

脚本会自动完成：查找 `Developer ID Application` 证书 → Archive（启用硬化运行时 + 时间戳）→ Export → 打包 DMG → 签名 DMG → 公证 → Staple → Gatekeeper 验证，最后输出 SHA-256。

如果凭证 profile 不叫 `HM_NOTARY`，用环境变量指定：

```bash
NOTARY_PROFILE=你的Profile名 ./scripts/release-notarize.sh
```

脚本会在缺少证书或凭证时给出明确提示并退出，不会产出半成品。

> 注意：公证要求 **硬化运行时（Hardened Runtime）**。工程里已在 Debug/Release 都设了 `ENABLE_HARDENED_RUNTIME = YES`，`HighlightMoment.entitlements` 里的 `allow-jit` / `allow-unsigned-executable-memory` 就是为此保留的 CoreML 例外，别删。

### 2.2 手动配置 `package_installer.sh`

如果你想自己控制每一步，也可以打开 `package_installer.sh`，找到顶部的配置区域，填入你的信息：

```bash
# --- Code Signing & Notarization Config ---
# 你的证书名称，通常格式为 "Developer ID Application: Name (TeamID)"
# 在终端运行 `security find-identity -v -p codesigning` 查看
SIGNING_IDENTITY="Developer ID Application: Your Name (TeamID)"

# 你的公证 Profile 名称 (在 1.3 步中设置的名称，例如 "AC_PASSWORD")
NOTARY_PROFILE="AC_PASSWORD"
```

## 3. 执行打包

在终端运行：

```bash
./package_installer.sh
```

脚本将自动执行以下步骤：
1. **归档 (Archive)**：构建 Release 版本。
2. **导出 (Export)**：导出并签名 App。
3. **打包 (DMG)**：创建安装包。
4. **签名 (Sign)**：对 DMG 文件进行签名。
5. **公证 (Notarize)**：上传 DMG 到 Apple 进行安全检查。
6. **装订 (Staple)**：将公证票据附着到 DMG 上，使其可以离线验证。

## 4. 验证

打包完成后，你可以验证公证状态：

```bash
spctl -a -t open --context context:primary-signature -v build_artifacts/HighlightMoment_Installer_v1.0.dmg
```

如果显示 `source=Notarized Developer ID`，则表示成功！

## 5. 无签名分发 (Ad-Hoc / Unsigned)

如果你**没有**开发者账号或证书，你仍然可以打包并发给朋友，但他们打开时会遇到 macOS 的安全拦截（Gatekeeper）。

### 5.1 用户会看到什么？
- **提示 1**：“无法打开‘HighlightMoment’，因为它来自身份不明的开发者。”
- **提示 2**：“‘HighlightMoment’已损坏，无法打开。你应该将它移到废纸篓。”（这是 macOS 对未签名应用的常见误报）

### 5.2 如何让朋友打开应用？

请告知你的用户执行以下任一操作：

**方法 A：右键打开（推荐）**
1. 将应用拖入“应用程序”文件夹。
2. 在 Finder 中找到应用。
3. **右键点击** (或 Control+点击) 图标，选择 **“打开”**。
4. 在弹出的警告框中点击 **“打开”** 按钮（这个按钮只在右键打开时出现）。

**方法 B：系统设置**
1. 打开 **系统设置** -> **隐私与安全性**。
2. 向下滚动到 **安全性** 部分。
3. 你会看到“已阻止使用‘HighlightMoment’...”。
4. 点击 **“仍要打开”**。

**方法 C：终端修复（针对“已损坏”提示）**
如果用户看到“应用已损坏”的提示，需要在终端运行以下命令来移除隔离属性：

```bash
xattr -cr /Applications/HighlightMoment.app
```
*（注意：需要先将应用拖入 /Applications 文件夹）*
