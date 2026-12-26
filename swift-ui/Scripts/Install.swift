import AppKit

enum HUDInstall {
    static let id = "local.personal.agentquota"
    static let legacy = "/Applications/Agent HUD Personal.app"
    static let current = "/Applications/SwiftHUD.app"

    // Only edit the known SwiftUI/ToolHub job. Keep the marker and formatting
    // used by previous versions. A missing file means launch at login is off.
    static func migratedJob(_ original: Data) -> Data? {
        let args = ["/usr/bin/open", "-g", "-a", legacy, "--args", "--background"]
        guard let xml = String(data: original, encoding: .utf8),
              xml.contains("<!-- Agent HUD autostart -->"),
              let plist = try? PropertyListSerialization.propertyList(from: original, format: nil) as? [String: Any],
              Set(plist.keys) == ["Label", "ProgramArguments", "RunAtLoad", "LimitLoadToSessionType"],
              plist["Label"] as? String == id, plist["RunAtLoad"] as? Bool == true,
              plist["LimitLoadToSessionType"] as? String == "Aqua",
              plist["ProgramArguments"] as? [String] == args else { return nil }
        let field = "<string>\(legacy)</string>"
        guard xml.components(separatedBy: field).count == 2 else { return nil }
        return Data(xml.replacingOccurrences(of: field, with: "<string>\(current)</string>").utf8)
    }

    static func run(_ tool: String, _ arguments: [String]) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: tool)
        task.arguments = arguments
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw InstallError.failed(tool) }
    }

    enum InstallError: Error { case failed(String) }

    static func install(source: URL, previous: URL, target: URL) throws {
        let files = FileManager.default
        let exists = files.fileExists(atPath: previous.path)
        guard target.path == current, [legacy, current].contains(previous.path),
              previous == target || !files.fileExists(atPath: target.path),
              !exists || Bundle(url: previous)?.bundleIdentifier == id,
              Bundle(url: source)?.bundleIdentifier == id,
              Bundle(url: source)?.executableURL?.lastPathComponent == "SwiftHUD"
        else { throw InstallError.failed("Unexpected bundle or installation path") }

        // Stage on the destination volume. Only the running copy being replaced
        // is asked to quit. No other HUD or engine processes are terminated.
        let stage = target.deletingLastPathComponent().appendingPathComponent(".SwiftHUD-\(UUID().uuidString)")
        try files.createDirectory(at: stage, withIntermediateDirectories: false)
        let new = stage.appendingPathComponent("SwiftHUD.app")
        let old = stage.appendingPathComponent("Previous.app")
        var preserveStage = false
        defer { if !preserveStage { try? files.removeItem(at: stage) } }
        try files.copyItem(at: source, to: new)
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", new.path])

        let job = files.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(id).plist")
        let attrs = try? files.attributesOfItem(atPath: job.path)
        let regular = attrs?[.type] as? FileAttributeType == .typeRegular && attrs?[.referenceCount] as? Int == 1
        let original = regular ? try Data(contentsOf: job) : nil
        let migration = original.flatMap(migratedJob)
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        for app in running {
            guard app.bundleURL?.path == previous.path, app.terminate() else {
                throw InstallError.failed("Cannot quit an active HUD at another path")
            }
            let deadline = Date().addingTimeInterval(12)
            while !app.isTerminated && Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            guard app.isTerminated else { throw InstallError.failed("HUD did not quit") }
        }

        var installed = false
        var changedJob = false
        do {
            if exists { try files.moveItem(at: previous, to: old) }
            try files.moveItem(at: new, to: target)
            installed = true
            try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", target.path])
            if let migration, try Data(contentsOf: job) == original {
                try migration.write(to: job, options: .atomic)
                changedJob = true
            }
            try run("/usr/bin/open", ["-g", target.path, "--args", "--background"])
        } catch {
            preserveStage = true
            if installed { try files.moveItem(at: target, to: new) }
            if files.fileExists(atPath: old.path) { try files.moveItem(at: old, to: previous) }
            if changedJob, try Data(contentsOf: job) == migration { try original?.write(to: job, options: .atomic) }
            preserveStage = false
            if !running.isEmpty { try run("/usr/bin/open", ["-g", previous.path, "--args", "--background"]) }
            throw error
        }
    }
}

#if !TESTING
@main
struct Install {
    static func main() throws {
        let paths = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0, isDirectory: true) }
        guard paths.count == 3 else { throw HUDInstall.InstallError.failed("Expected source, previous and target paths") }
        try HUDInstall.install(source: paths[0], previous: paths[1], target: paths[2])
    }
}
#endif
