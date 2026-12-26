import AppKit
import Foundation

enum VendorIconLoader {
    private static var cache: [String: NSImage] = [:]

    static func assetFilename(for vendor: String) -> String? {
        switch vendor.lowercased() {
        case "claude", "claude-code", "anthropic": return "claude.png"
        case "codex", "codex-cli", "openai", "chatgpt": return "chatgpt.png"
        case "antigravity": return "antigravity.png"
        case "cursor": return "cursor.png"
        case "deepseek": return "deepseek.png"
        case "grok", "grok-cli": return "grok.png"
        case "copilot", "github-copilot": return "copilot.png"
        case "qwen": return "qwen.png"
        case "kimi": return "kimi.png"
        default: return nil
        }
    }

    static func rawIcon(for vendor: String) -> NSImage? {
        let key = vendor.lowercased()
        if let cached = cache[key] { return cached }

        if let filename = assetFilename(for: key) {
            if let dir = Bundle.main.resourceURL?.appendingPathComponent("VendorIcons"),
               let img = NSImage(contentsOf: dir.appendingPathComponent(filename)) {
                cache[key] = img
                return img
            }
        }
        return NSImage(systemSymbolName: "cpu", accessibilityDescription: vendor)
    }

    static func tintedIcon(for vendor: String, size: CGFloat, color: NSColor) -> NSImage? {
        guard let src = rawIcon(for: vendor) else { return nil }
        let out = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            src.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        out.isTemplate = false
        return out
    }
}

/// Ultra-compact single-NSStatusItem view packing all AI modules tightly side-by-side.
/// Each AI renders as a ~24pt stacked micro-module: [10.5pt Brand Icon] over [8.5pt %].
/// Eliminates macOS's huge inter-status-item gaps while keeping per-AI hover, tooltip, and click!
final class CompactMenuBarStripView: NSView, NSViewToolTipOwner {
    struct Slot {
        let group: EngineStore.ProviderQuotaGroup
        let rect: NSRect
        let pctText: String
    }

    var groups: [EngineStore.ProviderQuotaGroup] = []
    var showRemaining: Bool = false
    var onLeftClick: ((String, NSRect, NSWindow) -> Void)?
    var onRightClick: ((String?, NSView) -> Void)?

    private var slots: [Slot] = []
    private var hoveredVendor: String?
    private var trackingArea: NSTrackingArea?

    private let heightVal: CGFloat = 22.0
    private let iconSize: CGFloat = 10.5
    private let slotGap: CGFloat = 3.0
    private let outerPad: CGFloat = 2.0

    func update(groups: [EngineStore.ProviderQuotaGroup], showRemaining: Bool) -> CGFloat {
        self.groups = groups
        self.showRemaining = showRemaining
        rebuildSlots()
        let totalW = slots.last.map { $0.rect.maxX + outerPad } ?? 24.0
        self.frame = NSRect(x: 0, y: 0, width: ceil(totalW), height: heightVal)
        rebuildToolTips()
        needsDisplay = true
        return ceil(totalW)
    }

    private func rebuildSlots() {
        var nextX = outerPad
        var newSlots: [Slot] = []
        let pctFont = NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: pctFont]

        for group in groups {
            let primary = group.primaryQuota
            let pct = primary.map { showRemaining ? $0.remainingPercent : $0.clampedUsedPercent } ?? 0
            let pctText = primary != nil ? "\(Int(round(pct)))%" : "—"
            let textW = (pctText as NSString).size(withAttributes: attrs).width
            let slotW = ceil(max(22.0, textW + 4.0))
            let rect = NSRect(x: nextX, y: 0, width: slotW, height: heightVal)
            newSlots.append(Slot(group: group, rect: rect, pctText: pctText))
            nextX += slotW + slotGap
        }
        self.slots = newSlots
    }

    private func rebuildToolTips() {
        removeAllToolTips()
        for slot in slots {
            addToolTip(slot.rect, owner: self, userData: nil)
        }
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard let slot = slots.first(where: { $0.rect.contains(point) }) else {
            return HUDIdentity.name
        }
        return MenuBarModuleRenderer.tooltip(for: slot.group, showRemaining: showRemaining)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let ta = trackingArea { removeTrackingArea(ta) }
        let ta = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(ta)
        trackingArea = ta
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hit = slots.first(where: { $0.rect.contains(pt) })?.group.vendor
        if hit != hoveredVendor {
            hoveredVendor = hit
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredVendor != nil {
            hoveredVendor = nil
            needsDisplay = true
        }
    }

    func slot(at point: NSPoint) -> Slot? {
        if let exact = slots.first(where: { $0.rect.contains(point) }) {
            return exact
        }
        // Fallback to nearest slot by x-coordinate so edge clicks never miss
        return slots.min(by: { abs($0.rect.midX - point.x) < abs($1.rect.midX - point.x) })
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil // Let NSStatusBarButton receive clicks directly
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let baseColor: NSColor = isDark ? .white : .black

        for slot in slots {
            let group = slot.group
            let primary = group.primaryQuota

            if hoveredVendor == group.vendor {
                let hi = slot.rect.insetBy(dx: 0.5, dy: 1.5)
                let path = NSBezierPath(roundedRect: hi, xRadius: 4, yRadius: 4)
                baseColor.withAlphaComponent(0.16).setFill()
                path.fill()
            }

            let iconTint = group.stale ? baseColor.withAlphaComponent(0.45) : baseColor.withAlphaComponent(0.95)
            let pctColor: NSColor = {
                guard let p = primary else { return baseColor.withAlphaComponent(0.55) }
                if p.isStale { return baseColor.withAlphaComponent(0.45) }
                if p.status == "critical" || p.clampedUsedPercent >= 90 {
                    return NSColor(srgbRed: 1.0, green: 0.34, blue: 0.34, alpha: 1)
                }
                if p.status == "warning" || p.clampedUsedPercent >= 75 {
                    return NSColor(srgbRed: 1.0, green: 0.72, blue: 0.18, alpha: 1)
                }
                return baseColor.withAlphaComponent(0.94)
            }()

            // Top: centered 10.5pt brand icon
            if let icon = VendorIconLoader.tintedIcon(for: group.vendor, size: iconSize, color: iconTint) {
                let iconX = round(slot.rect.midX - iconSize / 2.0)
                let iconY: CGFloat = 10.8
                icon.draw(in: NSRect(x: iconX, y: iconY, width: iconSize, height: iconSize))
            }

            // Bottom: centered 8.5pt compact percentage
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .semibold),
                .foregroundColor: pctColor
            ]
            let sz = (slot.pctText as NSString).size(withAttributes: attrs)
            let textX = round(slot.rect.midX - sz.width / 2.0)
            let textY: CGFloat = 0.5
            (slot.pctText as NSString).draw(at: NSPoint(x: textX, y: textY), withAttributes: attrs)
        }
    }
}

enum MenuBarModuleRenderer {
    static func tooltip(for group: EngineStore.ProviderQuotaGroup, showRemaining: Bool) -> String {
        guard let p = group.primaryQuota else {
            return "\(group.displayName) · 点击查看详情"
        }
        let pct = showRemaining ? p.remainingPercent : p.clampedUsedPercent
        let tag = showRemaining ? "剩余" : "已用"
        return "\(group.displayName) · \(p.displayLabel): \(tag) \(String(format: "%.1f", pct))% (重置 \(Formatters.resetCountdown(p.resetAt)))"
    }
}
