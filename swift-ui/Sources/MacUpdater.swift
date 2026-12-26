import AppKit
import CryptoKit
import Foundation

/// A manifest authenticates the release before the first byte of the app is unpacked.
enum MacUpdateFeed {
    static let project = "zyf6mnjphy-sys/agent-hud-open"
    static let appName = "SwiftHUD"
    static let bundleID = "local.personal.agentquota"
    static let publicKey = "bEYsV4lJYxI9vyWm91Zr4BBTBU8l//3JoumiElcVVWU="
    static let releases = URL(string: "https://github.com/\(project)/releases")!
    static let archiveName = "\(appName)-macOS-signed-arm64.zip"
    static let latest = releases.appendingPathComponent("latest/download/macOS-signed-arm64.json")

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
        init(_ text: String) { message = text }
    }
    struct Envelope: Decodable { let payload, signature: Data }
    struct Release: Codable, Sendable {
        let project, bundleID, version, commit, sha256: String
        let build, bytes: Int
        var download: URL {
            MacUpdateFeed.releases.appendingPathComponent("download/mac-\(build)/\(MacUpdateFeed.archiveName)")
        }
    }

    static func decode(_ data: Data, key: String = publicKey) throws -> Release {
        guard data.count <= 16_384, let rawKey = Data(base64Encoded: key),
              let verifier = try? Curve25519.Signing.PublicKey(rawRepresentation: rawKey),
              let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              verifier.isValidSignature(envelope.signature, for: envelope.payload) else {
            throw Failure("版本清单签名无效，已停止更新。")
        }
        let release = try JSONDecoder().decode(Release.self, from: envelope.payload)
        guard release.project == project, release.bundleID == bundleID,
              (1...999_999_999).contains(release.build), (1...268_435_456).contains(release.bytes),
              release.version.range(of: #"^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,9}$"#, options: .regularExpression) != nil,
              release.commit.count == 40, release.commit.allSatisfy(\.isHexDigit),
              release.sha256.count == 64, release.sha256.allSatisfy(\.isHexDigit) else {
            throw Failure("更新清单与当前应用不匹配。")
        }
        return release
    }

    static func verify(_ url: URL, release: Release) throws {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard size == release.bytes else { throw Failure("下载不完整，请重试。") }
        let digest = SHA256.hash(data: try Data(contentsOf: url, options: .mappedIfSafe))
        guard digest.map({ String(format: "%02x", $0) }).joined() == release.sha256 else {
            throw Failure("安装包校验失败，已停止更新。")
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 300
        return URLSession(configuration: config)
    }()

    private static func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, http.url?.scheme == "https" else {
            throw Failure("无法连接 GitHub。")
        }
        guard http.statusCode == 200 else {
            throw Failure("GitHub 返回 HTTP \(http.statusCode)，请稍后再试。")
        }
    }

    static func fetch() async throws -> Release {
        let (data, response) = try await session.data(from: latest)
        try validate(response)
        let result = try decode(data)
        guard result.build > 2000 else { throw Failure("版本清单不属于固定签名更新通道。") }
        return result
    }

    #if !FEED_TEST
    static func install(_ release: Release) async throws {
        let (zip, response) = try await session.download(from: release.download)
        defer { try? FileManager.default.removeItem(at: zip) }
        try validate(response)
        try verify(zip, release: release)
        try MacUpdateInstaller.install(archive: zip, appName: appName, bundleID: bundleID, build: release.build)
    }
    #endif
}

#if !FEED_TEST
@MainActor
final class MacUpdater: NSObject {
    static let shared = MacUpdater()
    private let app = MacUpdateFeed.appName
    private let defaults = UserDefaults.standard
    private var started = false
    private var busy = false
    private var progress: NSPanel?
    private var build: Int { (Bundle.main.infoDictionary?["MacUpdateBuild"] as? NSNumber)?.intValue ?? 0 }
    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "本地构建" }

    func start() {
        guard !started, Bundle.main.bundleIdentifier == MacUpdateFeed.bundleID else { return }
        started = true
        // Stagger co-installed login items. A failed request never interrupts the user.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: (build == 1100 ? 5 : UInt64.random(in: 25...240)) * 1_000_000_000)
            while !Task.isCancelled {
                let elapsed = Date().timeIntervalSince1970 - defaults.double(forKey: "MacSignedUpdateLastSuccess")
                if !busy && (elapsed >= 86400 || elapsed < 0) { await run(manual: false) }
                try? await Task.sleep(nanoseconds: 3600 * 1_000_000_000)
            }
        }
    }

    func menuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "检查更新…", action: #selector(check), keyEquivalent: "")
        item.target = self
        return item
    }

    @objc func check() {
        if busy { progress?.orderFrontRegardless(); return }
        Task { @MainActor in await run(manual: true) }
    }

    private func showProgress(_ title: String) {
        hideProgress()
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 332, height: 84),
                            styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = app
        panel.isReleasedWhenClosed = false
        let label = NSTextField(labelWithString: title)
        label.frame = NSRect(x: 20, y: 44, width: 292, height: 20)
        let bar = NSProgressIndicator(frame: NSRect(x: 20, y: 18, width: 292, height: 16))
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        panel.contentView?.addSubview(label)
        panel.contentView?.addSubview(bar)
        panel.center()
        panel.level = .floating
        panel.orderFrontRegardless()
        progress = panel
    }

    private func hideProgress() { progress?.orderOut(nil); progress = nil }

    private func run(manual: Bool) async {
        guard !busy else { return }
        busy = true
        defer { hideProgress(); busy = false }
        var reportErrors = manual
        do {
            if manual { showProgress("正在检查 \(app) 更新…") }
            let candidate = try await MacUpdateFeed.fetch()
            hideProgress()
            defaults.set(Date().timeIntervalSince1970, forKey: "MacSignedUpdateLastSuccess")
            guard candidate.build > build else {
                if manual { _ = alert("\(app) 已是最新版本", "当前版本 \(version)（\(build)）", ["好"]) }
                return
            }
            if !manual && defaults.integer(forKey: "MacSignedUpdateSkippedBuild") >= candidate.build { return }
            let size = ByteCountFormatter.string(fromByteCount: Int64(candidate.bytes), countStyle: .file)
            let message = "当前版本 \(version) → \(candidate.version)（\(size)）。\n更新会退出并重新打开 \(app)，请先保存工作并等待正在运行的任务完成。"
            let choice = alert("\(app) 有新版本", message, ["下载并安装", "稍后提醒", "跳过此版本", "查看发布页"])
            if choice == .alertThirdButtonReturn {
                defaults.set(candidate.build, forKey: "MacSignedUpdateSkippedBuild")
            } else if choice.rawValue == NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + 3 {
                NSWorkspace.shared.open(MacUpdateFeed.releases.appendingPathComponent("tag/mac-\(candidate.build)"))
            }
            guard choice == .alertFirstButtonReturn else { return }
            reportErrors = true
            showProgress("正在下载并验证 \(app) \(candidate.version)…")
            try await Task.detached(priority: .userInitiated) { try await MacUpdateFeed.install(candidate) }.value
            hideProgress()
            NSApp.terminate(nil)
        } catch {
            hideProgress()
            if reportErrors {
                let answer = alert("\(app) 更新未完成", error.localizedDescription, ["好", "打开发布页"])
                if answer == .alertSecondButtonReturn { NSWorkspace.shared.open(MacUpdateFeed.releases) }
            }
        }
    }

    private func alert(_ title: String, _ details: String, _ buttons: [String]) -> NSApplication.ModalResponse {
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = details
        buttons.forEach { dialog.addButton(withTitle: $0) }
        if buttons.count > 2 {
            dialog.buttons[0].keyEquivalent = ""
            dialog.buttons[1].keyEquivalent = "\r"
            dialog.buttons[1].keyEquivalentModifierMask = []
        }
        NSApp.activate(ignoringOtherApps: true)
        return dialog.runModal()
    }
}
#endif
