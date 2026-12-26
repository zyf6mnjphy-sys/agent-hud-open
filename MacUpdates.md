# SwiftHUD 的 macOS 更新

[下载最新 Apple Silicon 版](https://github.com/zyf6mnjphy-sys/agent-hud-open/releases/latest) · [构建记录](https://github.com/zyf6mnjphy-sys/agent-hud-open/actions/workflows/mac-release.yml)

将 SwiftHUD.app 放入“应用程序”目录。GitHub 构建使用临时代码签名，未经 Apple 公证。首次打开受 macOS 安全策略限制。如果系统未允许打开，可以从审阅过的源码构建，并使用自己的有效开发签名。不要关闭系统安全保护。

## 检查和安装

在应用菜单或面板中选择“检查更新…”（向下箭头）。运行期间，应用每天自动检查一次，网络错误会稍后重试。没有更新时不弹窗。可选择“下载并安装”“稍后提醒”“跳过此版本”或查看发布页。手动检查会重新显示跳过的版本。

开始安装前请保存工作，并等待下载、同步等操作完成。应用会验证版本清单的 Ed25519 签名、应用标识、构建号、文件大小、SHA-256 和包内签名，然后就地替换并重启。若原版用本机开发证书签名，需要在钥匙串中保留同一身份用于本地签名。没有对应证书时会停止升级。不会把 Apple 开发者私钥传到 GitHub。

## 发布

- 向 `main` 推送或在 Actions 中手动运行 `macOS release`，GitHub 会在 Apple Silicon 上编译和校验，发布 ZIP、`SHA256SUMS` 和 `macOS-arm64.json`。只有主分支的当前提交可以发布。
- `mac-<构建号>` 是不可复用的版本标识。构建号取工作流运行编号加 1000。请保留工作流文件名和递增编号，修复后用新的提交或手动运行发版。
- 工作流只在清单签名步骤访问该仓库的 `MACOS_UPDATE_KEY`。这是独立的 Ed25519 私钥，存储为 32 字节种子的 Base64。公钥固定在 `MacUpdater.swift` 和 `SignRelease.swift`。切换密钥需要安排信任迁移，直接替换会让旧版拒绝新签名。
- 首次安装前可在下载目录运行 `shasum -a 256 -c SHA256SUMS` 核对文件。需要从受信源码核对签名时，从仓库根目录执行以下命令，把后两个参数指向同一版本的下载文件。

```bash
swiftc -parse-as-library -D FEED_TEST swift-ui/Sources/MacUpdater.swift Scripts/UpdateFeedTests.swift -o "$TMPDIR/SwiftHUD-check"
"$TMPDIR/SwiftHUD-check" macOS-arm64.json SwiftHUD-macOS-arm64.zip
```

应用从本仓库的 GitHub Releases 读取更新清单。请求不需要登录，不附带任何本机账户、文档或应用数据。
