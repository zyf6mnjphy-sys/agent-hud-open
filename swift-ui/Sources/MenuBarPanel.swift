import AppKit
import SwiftUI

/// Reliable macOS menu bar popover panel anchored strictly beneath an exact screen rect.
final class MenuBarPanelController: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private(set) var currentKey: String?

    var isShown: Bool { panel?.isVisible == true }

    func toggle<Content: View>(
        key: String,
        anchorButton: NSStatusBarButton,
        @ViewBuilder content: () -> Content
    ) {
        guard let btnWin = anchorButton.window else { return }
        toggle(key: key, anchorScreenRect: btnWin.frame, anchorScreen: btnWin.screen, content: content)
    }

    func toggle<Content: View>(
        key: String,
        anchorScreenRect: NSRect,
        anchorScreen: NSScreen?,
        @ViewBuilder content: () -> Content
    ) {
        if isShown {
            let wasSame = (currentKey == key)
            close()
            if wasSame { return }
        }
        show(key: key, anchorScreenRect: anchorScreenRect, anchorScreen: anchorScreen, content: content())
    }

    func show<Content: View>(
        key: String,
        anchorScreenRect: NSRect,
        anchorScreen: NSScreen?,
        content: Content
    ) {
        close()

        let hosting = NSHostingView(rootView: content)
        hosting.translatesAutoresizingMaskIntoConstraints = false

        let fx = NSVisualEffectView()
        fx.material = .popover
        fx.blendingMode = .behindWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 12
        fx.layer?.masksToBounds = true
        fx.layer?.borderWidth = 0.75
        fx.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        fx.addSubview(hosting)

        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: fx.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: fx.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: fx.bottomAnchor)
        ])

        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize

        let p = KeyableHUDPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.contentView = fx
        p.delegate = self

        position(panel: p, size: size, anchorRect: anchorScreenRect, anchorScreen: anchorScreen)

        self.panel = p
        self.currentKey = key

        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)

        DispatchQueue.main.async { [weak self, weak p, weak hosting] in
            guard let self, let p, let hosting, p.isVisible else { return }
            hosting.layoutSubtreeIfNeeded()
            let updated = hosting.fittingSize
            if abs(updated.width - p.frame.width) > 1 || abs(updated.height - p.frame.height) > 1 {
                self.position(panel: p, size: updated, anchorRect: anchorScreenRect, anchorScreen: anchorScreen)
            }
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.close()
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                self?.close()
                return nil
            }
            return event
        }
    }

    private func position(panel: NSPanel, size: NSSize, anchorRect: NSRect, anchorScreen: NSScreen?) {
        let screen = anchorScreen ?? NSScreen.main ?? NSScreen.screens.first
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x = round(anchorRect.midX - size.width / 2)
        x = min(max(x, vf.minX + 8), max(vf.minX + 8, vf.maxX - size.width - 8))
        let y = max(vf.minY + 8, round(anchorRect.minY - size.height - 5))
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }

    func close() {
        if let m = globalClickMonitor {
            NSEvent.removeMonitor(m)
            globalClickMonitor = nil
        }
        if let m = localKeyMonitor {
            NSEvent.removeMonitor(m)
            localKeyMonitor = nil
        }
        panel?.orderOut(nil)
        panel = nil
        currentKey = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }
}

private final class KeyableHUDPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
