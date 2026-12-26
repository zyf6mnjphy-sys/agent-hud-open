import AppKit
import SwiftUI

enum HUDIdentity {
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "SwiftHUD"
    static let symbol = "gauge.with.needle"
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = EngineStore()

    // Single ultra-compact NSStatusItem hosting all AI micro-modules tightly side-by-side
    private var statusItem: NSStatusItem!
    private var stripView: CompactMenuBarStripView!

    private let menuPanel = MenuBarPanelController()
    private var hudController: FloatingHUDController!
    private var statsWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var appearanceObservation: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: EngineStore.bundleId)
        if running.count > 1 {
            if let other = running.first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
                other.activate()
            }
            NSApp.terminate(nil)
            return
        }

        NSApp.setActivationPolicy(.accessory)
        setupCompactMenuBar()
        setupFloatingHUD()

        store.onHUDVisibilityChanged = { [weak self] visible in
            self?.hudController.setVisible(visible)
        }
        store.onSnapshotUpdated = { [weak self] _ in
            DispatchQueue.main.async {
                self?.refreshMenuBarStrip()
                self?.hudController.resizeToFit()
            }
        }
        store.onMenuBarNeedsRedraw = { [weak self] in
            DispatchQueue.main.async {
                self?.refreshMenuBarStrip()
            }
        }

        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.stripView.needsDisplay = true
            }
        }

        store.start()
        MacUpdater.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.stop()
    }

    private func setupCompactMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "local.personal.agentquota.compactstrip"

        stripView = CompactMenuBarStripView(frame: NSRect(x: 0, y: 0, width: 24, height: 22))
        stripView.onLeftClick = { [weak self] vendor, screenRect, win in
            self?.openVendorPanel(vendor: vendor, anchorScreenRect: screenRect, anchorScreen: win.screen)
        }
        stripView.onRightClick = { [weak self] vendor, view in
            self?.showContextMenu(vendor: vendor, on: view)
        }

        if let btn = statusItem.button {
            btn.image = NSImage(systemSymbolName: HUDIdentity.symbol, accessibilityDescription: HUDIdentity.name)
            btn.image?.isTemplate = true
            btn.setAccessibilityLabel(HUDIdentity.name)
            btn.action = #selector(handleStatusBarClick(_:))
            btn.target = self
            btn.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
    }

    private func refreshMenuBarStrip() {
        let groups = store.groupedQuotas
        guard let btn = statusItem.button else { return }

        btn.action = #selector(handleStatusBarClick(_:))
        btn.target = self
        btn.sendAction(on: [.leftMouseDown, .rightMouseDown])

        if groups.isEmpty {
            stripView.removeFromSuperview()
            statusItem.length = NSStatusItem.squareLength
            btn.image = NSImage(systemSymbolName: HUDIdentity.symbol, accessibilityDescription: HUDIdentity.name)
            btn.image?.isTemplate = true
            return
        }

        btn.image = nil
        btn.title = ""
        let width = stripView.update(groups: groups, showRemaining: store.showRemaining)
        statusItem.length = width
        if stripView.superview !== btn {
            btn.addSubview(stripView)
        }
        stripView.frame = NSRect(x: 0, y: 0, width: width, height: 22)
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = (event?.type == .rightMouseDown || event?.type == .rightMouseUp)

        guard !store.groupedQuotas.isEmpty, let win = sender.window else {
            if isRightClick {
                showContextMenu(vendor: nil, on: sender)
            } else {
                handleFallbackClick(sender)
            }
            return
        }

        // Always use global screen mouseLocation so coordinate conversion is 100% accurate
        // regardless of which app or window was active when the status bar was clicked.
        let screenPt = NSEvent.mouseLocation
        let ptInWin = win.convertPoint(fromScreen: screenPt)
        let ptInStrip = stripView.convert(ptInWin, from: nil)

        guard let slot = stripView.slot(at: ptInStrip) else {
            handleFallbackClick(sender)
            return
        }

        if isRightClick {
            showContextMenu(vendor: slot.group.vendor, on: sender)
            return
        }

        let winRect = stripView.convert(slot.rect, to: nil)
        let screenRect = win.convertToScreen(winRect)
        openVendorPanel(vendor: slot.group.vendor, anchorScreenRect: screenRect, anchorScreen: win.screen)
    }

    private func openVendorPanel(vendor: String, anchorScreenRect: NSRect, anchorScreen: NSScreen?) {
        menuPanel.toggle(key: vendor, anchorScreenRect: anchorScreenRect, anchorScreen: anchorScreen) {
            ProviderDetailPopoverView(
                vendor: vendor,
                store: self.store,
                onOpenStats: { [weak self] provider in self?.openStatisticsWindow(provider: provider) },
                onOpenSettings: { [weak self] in self?.openSettingsWindow() },
                onQuit: { NSApp.terminate(nil) }
            )
        }
    }

    @objc private func handleFallbackClick(_ sender: NSStatusBarButton) {
        menuPanel.toggle(key: "__overview__", anchorButton: sender) {
            PopoverView(
                store: self.store,
                onOpenStats: { [weak self] in self?.openStatisticsWindow(provider: nil) },
                onOpenSettings: { [weak self] in self?.openSettingsWindow() },
                onQuit: { NSApp.terminate(nil) }
            )
        }
    }

    private func showContextMenu(vendor: String?, on view: NSView) {
        menuPanel.close()
        let menu = NSMenu()
        if let vendor {
            let statsItem = menu.addItem(withTitle: "查看 \(ProviderStyle.displayName(for: vendor)) 完整统计与热力图…", action: #selector(menuOpenVendorStats(_:)), keyEquivalent: "")
            statsItem.representedObject = vendor
            statsItem.target = self
            menu.addItem(.separator())
        }
        menu.addItem(withTitle: "立即刷新全部额度", action: #selector(menuRefresh), keyEquivalent: "r").target = self
        menu.addItem(withTitle: "全部 AI 统计与年度热力图…", action: #selector(menuOpenStats), keyEquivalent: "").target = self
        menu.addItem(withTitle: store.showRemaining ? "切换为显示已用%" : "切换为显示剩余%", action: #selector(menuToggleDisplay), keyEquivalent: "").target = self
        menu.addItem(withTitle: "设置…", action: #selector(menuOpenSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "检查更新…", action: #selector(menuCheckUpdates), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 \(HUDIdentity.name)", action: #selector(menuQuit), keyEquivalent: "q").target = self
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: view)
    }

    @objc private func menuRefresh() { store.refreshNow() }
    @objc private func menuToggleDisplay() {
        store.showRemaining.toggle()
        store.setSetting(key: "quotaDisplay", value: store.showRemaining ? "remaining" : "consumed")
    }
    @objc private func menuOpenStats() { openStatisticsWindow(provider: nil) }
    @objc private func menuOpenVendorStats(_ sender: NSMenuItem) {
        let vendor = sender.representedObject as? String
        openStatisticsWindow(provider: vendor)
    }
    @objc private func menuCheckUpdates() {
        Task { @MainActor in MacUpdater.shared.check() }
    }

    @objc private func menuOpenSettings() { openSettingsWindow() }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    private func setupFloatingHUD() {
        hudController = FloatingHUDController(
            store: store,
            onOpenPopover: { [weak self] in self?.openStatisticsWindow(provider: nil) },
            onOpenStats: { [weak self] in self?.openStatisticsWindow(provider: nil) },
            onOpenSettings: { [weak self] in self?.openSettingsWindow() },
            onQuit: { NSApp.terminate(nil) }
        )
    }

    func openStatisticsWindow(provider: String? = nil) {
        menuPanel.close()
        store.fetchStatistics(range: store.statsSelection.range, provider: provider)
        if let win = statsWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let vc = NSHostingController(rootView: StatisticsWindowView(store: store))
        let win = NSWindow(contentViewController: vc)
        win.title = "\(HUDIdentity.name) · 总览详情"
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        win.setContentSize(NSSize(width: 960, height: 670))
        win.center()
        win.isReleasedWhenClosed = false
        self.statsWindow = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openSettingsWindow() {
        menuPanel.close()
        store.refreshLaunchAtLogin()
        if let win = settingsWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let vc = NSHostingController(rootView: SettingsWindowView(
            store: store,
            onResetHUDPosition: { [weak self] in self?.hudController.resetPosition() }
        ))
        let win = NSWindow(contentViewController: vc)
        win.title = "\(HUDIdentity.name) · 设置"
        win.styleMask = [.titled, .closable]
        win.setContentSize(NSSize(width: 500, height: 380))
        win.center()
        win.isReleasedWhenClosed = false
        self.settingsWindow = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
