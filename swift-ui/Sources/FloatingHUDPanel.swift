import AppKit
import SwiftUI

final class DraggableHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class FloatingHUDController: NSObject {
    private let store: EngineStore
    private var panel: DraggableHUDPanel?
    private var hostingView: NSHostingView<FloatingHUDView>?
    private var onOpenPopover: (() -> Void)?
    private var onOpenStats: (() -> Void)?
    private var onOpenSettings: (() -> Void)?
    private var onQuit: (() -> Void)?

    private static let posXKey = "hudPosX"
    private static let posYKey = "hudPosY"

    init(
        store: EngineStore,
        onOpenPopover: @escaping () -> Void,
        onOpenStats: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.store = store
        self.onOpenPopover = onOpenPopover
        self.onOpenStats = onOpenStats
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
        super.init()
        setupPanel()
    }

    private func setupPanel() {
        let rootView = FloatingHUDView(
            store: store,
            onTap: { [weak self] in self?.onOpenPopover?() },
            onOpenStats: { [weak self] in self?.onOpenStats?() },
            onOpenSettings: { [weak self] in self?.onOpenSettings?() },
            onQuit: { [weak self] in self?.onQuit?() }
        )
        let host = NSHostingView(rootView: rootView)
        host.translatesAutoresizingMaskIntoConstraints = false
        self.hostingView = host

        let fitting = host.fittingSize
        let initialFrame = defaultFrame(size: NSSize(width: max(220, fitting.width), height: max(32, fitting.height)))

        let p = DraggableHUDPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.contentView = host
        p.hidesOnDeactivate = false

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(panelDidMove),
            name: NSWindow.didMoveNotification,
            object: p
        )

        self.panel = p
        if store.hudVisible {
            p.orderFrontRegardless()
        }
    }

    private func defaultFrame(size: NSSize) -> NSRect {
        let ud = UserDefaults.standard
        if ud.object(forKey: Self.posXKey) != nil && ud.object(forKey: Self.posYKey) != nil {
            let x = ud.double(forKey: Self.posXKey)
            let y = ud.double(forKey: Self.posYKey)
            return clampToScreen(NSRect(x: x, y: y, width: size.width, height: size.height))
        }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = visible.minX + (visible.width - size.width) * 0.35
        let y = visible.maxY - size.height - 6
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func clampToScreen(_ rect: NSRect) -> NSRect {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return rect }
        let target = screens.first(where: { $0.visibleFrame.intersects(rect) }) ?? NSScreen.main ?? screens[0]
        let vf = target.visibleFrame
        let x = min(max(rect.minX, vf.minX + 4), max(vf.minX + 4, vf.maxX - rect.width - 4))
        let y = min(max(rect.minY, vf.minY + 4), max(vf.minY + 4, vf.maxY - rect.height - 4))
        return NSRect(x: x, y: y, width: rect.width, height: rect.height)
    }

    @objc private func panelDidMove() {
        guard let origin = panel?.frame.origin else { return }
        UserDefaults.standard.set(Double(origin.x), forKey: Self.posXKey)
        UserDefaults.standard.set(Double(origin.y), forKey: Self.posYKey)
    }

    func setVisible(_ visible: Bool) {
        guard let panel else { return }
        if visible {
            resizeToFit()
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
    }

    func resizeToFit() {
        guard let panel, let host = hostingView else { return }
        let targetSize = host.fittingSize
        guard targetSize.width > 20, targetSize.height > 16 else { return }
        let old = panel.frame
        let newOriginY = old.maxY - targetSize.height
        let updated = clampToScreen(NSRect(x: old.minX, y: newOriginY, width: targetSize.width, height: targetSize.height))
        panel.setFrame(updated, display: true)
    }

    func resetPosition() {
        UserDefaults.standard.removeObject(forKey: Self.posXKey)
        UserDefaults.standard.removeObject(forKey: Self.posYKey)
        guard let panel, let host = hostingView else { return }
        let size = host.fittingSize
        panel.setFrame(defaultFrame(size: size), display: true)
    }
}

struct FloatingHUDView: View {
    @ObservedObject var store: EngineStore
    let onTap: () -> Void
    let onOpenStats: () -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    var body: some View {
        let groups = store.groupedQuotas
        HStack(spacing: store.compactHUD ? 8 : 10) {
            // Live indicator dot
            HStack(spacing: 4) {
                Circle()
                    .fill(store.activeSessionCount > 0 ? Color.green : Color.secondary.opacity(0.6))
                    .frame(width: 6, height: 6)
                if store.activeSessionCount > 0 {
                    Text("\(store.activeSessionCount)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.green)
                }
            }
            .padding(.leading, 2)

            if groups.isEmpty {
                Text(store.engineStatus)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
            } else {
                ForEach(groups) { group in
                    HUDProviderChip(
                        group: group,
                        showRemaining: store.showRemaining,
                        compact: store.compactHUD
                    )
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(Color(NSColor.windowBackgroundColor).opacity(0.15))
                .background(
                    Capsule()
                        .fill(Color.black.opacity(0.76 * store.hudOpacity))
                )
        )
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75)
        )
        .fixedSize()
        .contentShape(Capsule())
        .onTapGesture {
            onTap()
        }
        .contextMenu {
            Button("立即刷新额度") { store.refreshNow() }
            Button("打开用量统计") { onOpenStats() }
            Button("设置…") { onOpenSettings() }
            Button("检查更新…") { MacUpdater.shared.check() }
            Divider()
            Toggle("显示剩余百分比", isOn: $store.showRemaining)
            Toggle("紧凑模式", isOn: $store.compactHUD)
            Button("隐藏悬浮条") { store.hudVisible = false }
            Divider()
            Button("退出 \(HUDIdentity.name)") { onQuit() }
        }
    }
}

private struct HUDProviderChip: View {
    let group: EngineStore.ProviderQuotaGroup
    let showRemaining: Bool
    let compact: Bool

    var body: some View {
        HStack(spacing: 5) {
            Text(compact ? ProviderStyle.shortTag(for: group.vendor) : group.displayName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(ProviderStyle.accentColor(for: group.vendor))

            HStack(spacing: 4) {
                ForEach(group.quotas.prefix(compact ? 2 : 4)) { q in
                    let pct = showRemaining ? q.remainingPercent : q.clampedUsedPercent
                    let barColor = ProviderStyle.quotaBarColor(usedPercent: q.clampedUsedPercent, status: q.status)
                    HStack(spacing: 3) {
                        if !compact && group.quotas.count > 1 {
                            Text(shortWindowLabel(q))
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.14))
                                .frame(width: compact ? 22 : 28, height: 4.5)
                            Capsule()
                                .fill(barColor)
                                .frame(width: max(2, (compact ? 22 : 28) * CGFloat(pct / 100.0)), height: 4.5)
                        }
                        Text("\(Int(round(pct)))%")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(q.isStale ? .white.opacity(0.45) : .white.opacity(0.92))
                    }
                    .help("\(group.displayName) · \(q.displayLabel)\n已用 \(String(format: "%.1f", q.clampedUsedPercent))% · 重置: \(Formatters.resetCountdown(q.resetAt))")
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
    }

    private func shortWindowLabel(_ q: QuotaItem) -> String {
        let lower = q.displayLabel.lowercased()
        if lower.contains("gemini") && lower.contains("5h") { return "G5h" }
        if lower.contains("gemini") && (lower.contains("7d") || lower.contains("week")) { return "G7d" }
        if lower.contains("3rd") && lower.contains("5h") { return "3P5h" }
        if lower.contains("3rd") && (lower.contains("7d") || lower.contains("week")) { return "3P7d" }
        if lower.contains("5h") || lower.contains("5-hour") || q.windowDurationSeconds == 18000 { return "5h" }
        if lower.contains("7d") || lower.contains("week") || q.windowDurationSeconds == 604800 { return "7d" }
        return String(q.displayLabel.prefix(6))
    }
}
