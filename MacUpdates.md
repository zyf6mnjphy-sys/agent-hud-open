# SwiftHUD 的 macOS 更新

[最新正式版](https://github.com/zyf6mnjphy-sys/agent-hud-open/releases/latest) · [构建记录](https://github.com/zyf6mnjphy-sys/agent-hud-open/actions/workflows/mac-release.yml)

## 首次安装

在 Apple Silicon Mac 上，从最新正式版下载 `SwiftHUD-macOS-signed-arm64.zip`，解压后将 `SwiftHUD.app` 放入“应用程序”目录。同一版本的签名清单是 `macOS-signed-arm64.json`。首次安装请勿使用过渡版。

本项目使用独立的长期自签名证书，未经 Apple 公证。首次打开受 macOS 安全策略限制。请勿将证书设为受信任的根证书或关闭系统保护。若系统阻止打开，可审阅源码后在本机构建并使用自己的开发证书签名。

发布证书的 SHA-256 指纹（DER 格式）为 `bd10386d236e0158488b0dd8936324e8aa621c0f6d856bcfc72e5374a61e2e15`。

## 检查和安装更新

应用运行时每天自动检查一次，网络错误会稍后重试。也可在应用菜单或面板中选择“检查更新…”（部分面板显示向下箭头），包括重新查看跳过的版本。检查无需登录，不附带本机账户、文档或应用数据。

选择“下载并安装”前，请先保存工作并等待下载、同步等任务完成。应用会验证清单的 Ed25519 签名、应用标识、构建号、文件大小、SHA-256 和包内签名，核对固定证书后就地替换并重启。

- **旧版升级时**，早期版本只接受临时签名（ad hoc）。旧清单 `macOS-arm64.json` 指向一次性过渡版 [mac-1100](https://github.com/zyf6mnjphy-sys/agent-hud-open/releases/tag/mac-1100)。重启几秒后，过渡版会自动检查固定签名版，也可手动检查。首次安装或签名切换时，macOS 可能要求重新授权。
- **本机开发签名**的应用会沿用本机身份重签。请在钥匙串中保留对应证书和私钥，缺失时更新会停止。Apple 开发者私钥不会上传到 GitHub。

如需独立验证下载文件，请在受信源码的仓库根目录执行以下命令，最后两个参数应指向同一正式版的清单与 ZIP。

```bash
swiftc -parse-as-library -D FEED_TEST swift-ui/Sources/MacUpdater.swift Scripts/UpdateFeedTests.swift -o "$TMPDIR/SwiftHUD-check"
"$TMPDIR/SwiftHUD-check" macOS-signed-arm64.json SwiftHUD-macOS-signed-arm64.zip
```

## 维护与发布

向 `main` 推送或在 Actions 中手动运行 `macOS release`，只发布主分支的当前提交。正式版构建号为 `2000 + GITHUB_RUN_NUMBER`。保持编号递增，不复用 `mac-<构建号>`。请保留 `mac-1100` 预发布及其安装包，并在每个正式版中继续提供原有的旧清单。

构建与签名分属独立任务。签名任务从本仓库的 GitHub Actions Secrets 读取 `MACOS_CODESIGN_P12` 和 `MACOS_CODESIGN_PASSWORD`，将发布身份导入临时钥匙串。清单签名使用独立的 Ed25519 密钥 `MACOS_UPDATE_KEY`。

请保护好仓库的签名凭据，GitHub Secrets 无法直接导出。客户端固定了证书指纹和清单公钥，直接换证或换密钥会导致旧版拒绝更新。轮换前应先用原签名发布支持迁移的版本。若原密钥丢失，用户可能需要手动安装并重新授权。
