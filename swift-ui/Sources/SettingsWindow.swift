import SwiftUI
import AppKit

struct SettingsWindowView: View {
    @ObservedObject var store: EngineStore
    let onResetHUDPosition: () -> Void
    @State private var memInfo: (appMB: Double, engineMB: Double) = (0, 0)

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("通用", systemImage: "gearshape") }
            providersTab
                .tabItem { Label("智能体模块", systemImage: "cpu") }
            diagnosticsTab
                .tabItem { Label("状态", systemImage: "memorychip") }
        }
        .frame(width: 500, height: 380)
        .onAppear {
            memInfo = store.currentProcessMemoryMB()
        }
    }

    private var generalTab: some View {
        Form {
            Section("菜单栏分模块显示（XStats 风格）") {
                Toggle("紧凑标签（显示 CL / CX / AG 缩写）", isOn: $store.compactHUD)
                Toggle("Token 统计包含缓存读取（显示真实总用量）", isOn: $store.includeCacheTokens)
                Toggle("显示剩余百分比（关闭则显示已用%）", isOn: Binding(
                    get: { store.showRemaining },
                    set: { val in
                        store.showRemaining = val
                        store.setSetting(key: "quotaDisplay", value: val ? "remaining" : "consumed")
                    }
                ))
            }

            Section("可选：桌面悬浮条") {
                Toggle("同时显示桌面悬浮胶囊", isOn: $store.hudVisible)
                if store.hudVisible {
                    HStack {
                        Text("悬浮条不透明度")
                        Slider(value: $store.hudOpacity, in: 0.45...1.0)
                        Text("\(Int(store.hudOpacity * 100))%")
                            .font(.system(.caption, design: .monospaced))
                            .frame(width: 38, alignment: .trailing)
                    }
                    Button("重置悬浮条位置") {
                        onResetHUDPosition()
                    }
                }
            }

            Section("系统") {
                Toggle("登录时自动启动（LaunchAgent）", isOn: Binding(
                    get: { store.launchAtLogin }, set: store.updateLaunchAgent(enabled:)
                ))
            }
        }
        .formStyle(.grouped)
    }

    private var providersTab: some View {
        List {
            ForEach((store.snapshot?.providers ?? []).filter { $0.id.lowercased() != "gemini" }) { p in
                HStack {
                    Circle()
                        .fill(ProviderStyle.accentColor(for: p.id))
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(p.name).font(.system(size: 13, weight: .medium))
                            if p.detected {
                                Text("已检测")
                                    .font(.caption2)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.green.opacity(0.15), in: Capsule())
                                    .foregroundStyle(.green)
                            }
                        }
                        if let notice = p.accountStatus?.notice ?? p.notice, !notice.isEmpty {
                            Text(notice)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { p.enabled },
                        set: { val in store.setProviderEnabled(id: p.id, enabled: val) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var diagnosticsTab: some View {
        Form {
            Section("内存占用（纯原生 SwiftUI，无 WebKit）") {
                LabeledContent("SwiftUI 主进程", value: String(format: "%.1f MB", memInfo.appMB))
                LabeledContent("Rust 采集引擎 (PID \(store.enginePID))", value: String(format: "%.1f MB", memInfo.engineMB))
                LabeledContent("合计常驻 RSS", value: String(format: "%.1f MB", memInfo.appMB + memInfo.engineMB))
                Button("刷新内存读数") {
                    memInfo = store.currentProcessMemoryMB()
                }
            }
            Section("数据目录") {
                LabeledContent("路径", value: EngineStore.dataDirectoryURL.path)
                HStack {
                    Button("在 Finder 中打开") {
                        NSWorkspace.shared.open(EngineStore.dataDirectoryURL)
                    }
                    Button("立即刷新全部额度") {
                        store.refreshNow()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
