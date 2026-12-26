# SwiftHUD for Windows

Windows 个人版沿用 Mac SwiftHUD 的原生界面与独立采集引擎结构。WinForms 使用 UTF-8 JSON Lines 与同目录的 `agent-hud-engine.exe` 通信，直接复用仓库中的 Rust 采集、计价、额度、会话和统计逻辑。个人版入口为根目录的 `build-swift-hud.ps1`。上游 Tauri 桌面包和原版安装流程保留，二者可以分别构建。

## 安装和更新

需要 Windows 10/11 x64、.NET Framework 4.8、Rust MSVC 工具链（Rust 1.90 或以上）、Visual Studio C++ Build Tools 和 Windows SDK。首次构建需要下载 Cargo.lock 中的依赖。在仓库根目录执行以下 PowerShell 命令。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\build-swift-hud.ps1 -Launch
```

- 默认构建、验证、安装到当前用户的开始菜单。更新前从托盘退出已有 SwiftHUD。只构建和测试用 `-BuildOnly`。只改前端且已有本仓库的 `target\release\agent-hud-engine.exe` 时可用 `-SkipRustBuild`。
- 主程序和引擎位于 `%LOCALAPPDATA%\Programs\SwiftHUD`。引擎数据放在 `%LOCALAPPDATA%\local.personal.agentquota`，显示偏好放在 `%LOCALAPPDATA%\SwiftHUD`。两个目录均与上游应用分开。卸载可使用 Windows 设置或 `windows\uninstall.ps1`，保留数据。
- 常规启动会使用本机已启用的智能体数据源。只看示例时，先退出常规实例，再运行 `SwiftHUD.exe --demo`。演示模式使用引擎自建的临时数据库，演示数值没有账单含义。主窗口关闭后仍驻留托盘，从托盘退出时一并关闭引擎。

## 使用

- 深色主窗口复用托盘的额度卡片。按上下键选择卡片，回车查看详情。底部汇总为当前快照的累计量，托盘的近 24 小时统计单独计算。设置按通用、智能体和运行状态分组，可直接刷新全部额度。
- 打开主面板可查看额度窗口、重置倒计时、套餐、活跃会话和 Token。过期数据单独标注，缺失百分比显示为横线。切换已用或剩余百分比后，详情、托盘模块、悬浮窗和统计会同步。
- 选中服务商查看 6 小时、24 小时或 7 天的额度曲线、重置点、近期费用、模型、会话及使用热图。没有额度的已检测智能体仍可查本地用量。保留 Mac 版的独立 Gemini 模块过滤规则。
- 用量统计提供今天、近 7 天、30 天、90 天和近一年、智能体筛选、缓存读取开关、模型与成本明细、趋势、24 周日历和 7 × 24 小时热图。缓存命中率按缓存读取占总输入的比例计算。价格为引擎估算，无法作实际账单使用。
- 托盘的仪表图标打开总览。每个有额度的服务商还可显示一个数字图标，下方短线表示当前百分比。悬停可预览套餐、额度、重置时间和最近 24 小时含缓存的 Token 数及 API 估价。这个滚动时间段和统计页的本地自然日“今天”起点不同。预览使用最新快照，不会触发额外的账号请求。
- 左键或右键单击图标展开快捷面板。点击服务商卡片查看详情，也可以切换已用或剩余、刷新、打开统计和设置。按 Tab 切换控件、Enter 确认、Esc 或点外部收起。面板过高时可滚轮滚动。ToolHub 合并主图标时，独立的服务商图标仍由 SwiftHUD 设置控制。
- 在快捷面板打开“悬浮窗”，即可把各智能体并排显示为可拖动的横向状态条。悬停和点击各个模块也能展开对应卡片。状态条默认关闭，支持紧凑模式、不透明度与重置位置。设置页还提供服务商启停、登录自启和内存读数。具体额度来源取决于 Windows 采集器和本机授权，macOS 专属 Keychain、LaunchAgent 和虚拟机环境不会自动迁移。
- `--panel` 打开快捷面板。开始菜单和 `--show` 打开完整主窗口，`--tray` 后台运行，`--stats` 打开统计，`--togglehud` 切换悬浮状态条，`--quit` 退出。

## 验证

`-BuildOnly` 会执行 `--self-test`、`--smoke-test` 和 `--engine-test`。测试涵盖 RPC 解码、时区、统计与图表、真实演示快照和窗口显示。集成测试还在独立的临时用户目录中启动不读取账号的引擎，写入合成 Claude 会话，检查缓存计数、按服务商筛选、刷新去重以及 CLI 和桌面开关联动。真实账号登录和在线额度查询不在测试范围内。
