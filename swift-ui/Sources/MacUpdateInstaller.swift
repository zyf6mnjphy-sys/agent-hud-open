import Foundation
import Security
import CryptoKit
import Darwin

/// Receives the private ZIP already authenticated by MacUpdater. Run off the main thread.
enum MacUpdateInstaller {
    private struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private static var fm: FileManager { FileManager.default }
    private static let invalid = Failure("更新包的文件结构、签名或版本信息与当前应用不符。")
    private static let signing = Failure("无法沿用本机原签名。请检查 Apple Development 证书和钥匙串中的私钥。")

    private static let publisher = Failure("应用或辅助程序的签名与固定发布证书不符，已停止更新。")
    private static let publisherSHA256 = "bd10386d236e0158488b0dd8936324e8aa621c0f6d856bcfc72e5374a61e2e15"

    /// The caller terminates normally on the main actor only after this returns successfully.
    static func install(archive: URL, appName: String, bundleID: String, build: Int) throws {
        let current = Bundle.main.bundleURL
        let parent = current.deletingLastPathComponent()
        let directories = ["/Applications", fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
        guard appName.range(of: "^[A-Za-z][A-Za-z0-9]+$", options: .regularExpression) != nil,
              current.lastPathComponent == appName + ".app", directories.contains(parent.path),
              current.resolvingSymlinksInPath().path == current.path,
              Bundle.main.bundleIdentifier == bundleID,
              Bundle.main.executableURL?.path == current.appendingPathComponent("Contents/MacOS/" + appName).path,
              access(parent.path, W_OK | X_OK) == 0 else {
            throw Failure("请从可写的“应用程序”目录启动此应用后重试。")
        }
        let lock = open(current.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard lock >= 0 else { throw Failure("无法读取当前应用。") }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw Failure("当前应用正在更新。") }

        let oldBuild = try validateBundle(current, name: appName, id: bundleID)
        guard build > oldBuild else { throw Failure("此版本已安装或有更新的本地版本。") }
        let previous = try signatures(current, name: appName)
        guard let installed = previous.last, installed.identifier == bundleID else { throw invalid }
        if installed.isPublisher { try requirePublisher(previous, app: current, name: appName, id: bundleID) }
        var me: SecCode?
        var running: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &running) == errSecSuccess, let running,
              try Signature(code: running).hash == previous.last?.hash else {
            throw Failure("磁盘上的应用已更改，请重新启动后再更新。")
        }

        // A private sibling on the same volume makes the final rename atomic.
        let stage = parent.appendingPathComponent(".\(appName)-update-\(UUID().uuidString)", isDirectory: true)
        guard mkdir(stage.path, 0o700) == 0 else { throw Failure("无法在应用目录创建临时文件夹。") }
        var keepStage = false
        defer { if !keepStage { try? fm.removeItem(at: stage) } }
        let candidate = stage.appendingPathComponent(current.lastPathComponent, isDirectory: true)
        try unpack(archive, in: stage, to: candidate)
        guard try validateBundle(candidate, name: appName, id: bundleID) == build else { throw invalid }
        let incoming = try signatures(candidate, name: appName)
        try requirePublisher(incoming, app: candidate, name: appName, id: bundleID)

        // Legacy ad hoc builds migrate once. The publisher's private key is never needed here.
        // Local Apple Development installations retain their existing privacy identity.
        let ready: [Signature]
        if let certificate = installed.leaf, !installed.isPublisher {
            try restoreIdentity(certificate, previous: previous, incoming: incoming, in: candidate, name: appName)
            ready = try signatures(candidate, name: appName)
        } else {
            ready = incoming
        }
        for (old, new) in zip(previous, ready) {
            guard !old.runtime || new.runtime else { throw invalid }
            if old.leaf != nil {
                guard let oldDR = old.requirement, let newDR = new.requirement,
                      old.leaf == new.leaf, old.identifier == new.identifier,
                      old.requirementData == new.requirementData,
                      SecStaticCodeCheckValidity(new.code, [], oldDR) == errSecSuccess,
                      SecStaticCodeCheckValidity(old.code, [], newDR) == errSecSuccess else {
                    throw installed.isPublisher ? publisher : signing
                }
            }
        }

        // Refuse to race another installer, even one that does not take this lock.
        var locked = stat(), disk = stat()
        guard fstat(lock, &locked) == 0, lstat(current.path, &disk) == 0,
              locked.st_ino == disk.st_ino, locked.st_dev == disk.st_dev else { throw invalid }
        func swap() -> Bool { renamex_np(candidate.path, current.path, UInt32(RENAME_SWAP)) == 0 }
        guard swap() else { throw Failure("无法原子替换应用，请检查应用目录的写入权限。") }
        do {
            let committed = try signatures(current, name: appName)
            guard committed.map(\.hash) == ready.map(\.hash),
                  committed.map(\.leaf) == ready.map(\.leaf),
                  committed.map(\.requirementData) == ready.map(\.requirementData),
                  try validateBundle(current, name: appName, id: bundleID) == build else { throw invalid }
            try scheduleRelaunch(current, stage: stage, name: appName)
            keepStage = true // The relaunch worker now owns the backup.
        } catch {
            if !swap() {
                keepStage = true
                throw Failure("更新回滚失败。原应用已保留在 \(candidate.path)")
            }
            throw error
        }
    }

    private static func unpack(_ file: URL, in stage: URL, to candidate: URL) throws {
        guard file.isFileURL, try fm.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType == .typeRegular
        else { throw invalid }
        // Only plain Unix files and directories under the declared root. Check before extraction.
        let listing = try run("/usr/bin/zipinfo", ["-l", file.path])
        var total = 0, names = Set<String>()
        for line in listing.split(separator: "\n").dropFirst(2).dropLast() {
            let parts = line.split(separator: " ")
            guard parts.count == 10, let mode = parts.first, mode.first == "d" || mode.first == "-",
                  let size = Int(parts[3]), (0...128_000_000).contains(size), names.count < 4096 else { throw invalid }
            let name = String(parts[9])
            let path = name.hasSuffix("/") ? String(name.dropLast()) : name
            let components = path.split(separator: "/", omittingEmptySubsequences: false)
            guard components.count <= 32, components.first.map(String.init) == candidate.lastPathComponent,
                  (mode.first == "d") == name.hasSuffix("/"),
                  path.range(of: "^[A-Za-z0-9_./-]+$", options: .regularExpression) != nil,
                  !components.contains(where: { $0 == "." || $0 == ".." || $0.isEmpty }),
                  names.insert(path.lowercased()).inserted else { throw invalid }
            total += size
            guard total < 256_000_000 else { throw invalid }
        }
        guard !names.isEmpty else { throw invalid }
        try run("/usr/bin/ditto", ["-x", "-k", file.path, stage.path])
        guard try fm.contentsOfDirectory(atPath: stage.path) == [candidate.lastPathComponent] else { throw invalid }
        try inspectTree(candidate)
    }

    private static func inspectTree(_ url: URL) throws {
        let attributes = try fm.attributesOfItem(atPath: url.path)
        switch attributes[.type] as? FileAttributeType {
        case .typeDirectory:
            for child in try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
                try inspectTree(child)
            }
        case .typeRegular:
            guard (attributes[.referenceCount] as? NSNumber)?.intValue == 1,
                  let permissions = attributes[.posixPermissions] as? NSNumber,
                  permissions.intValue & 0o6000 == 0 else { throw invalid }
        default: throw invalid
        }
    }

    private static func validateBundle(_ app: URL, name: String, id: String) throws -> Int {
        let info = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard let plist = try PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any],
              plist["CFBundleIdentifier"] as? String == id, plist["CFBundleExecutable"] as? String == name,
              plist["CFBundlePackageType"] as? String == "APPL",
              let version = plist["LSMinimumSystemVersion"] as? String else { throw invalid }
        guard version.range(of: #"^[0-9]{1,3}(\.[0-9]{1,3}){0,2}$"#, options: .regularExpression) != nil else { throw invalid }
        let parts = version.split(separator: ".").compactMap { Int($0) }
        let os = parts + [0, 0]
        guard ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: os[0], minorVersion: os[1], patchVersion: os[2]))
        else { throw Failure("此版本需要 macOS \(version) 或更高版本。") }
        guard let number = plist["MacUpdateBuild"] else { return 0 }
        guard let build = number as? NSNumber, CFGetTypeID(build) != CFBooleanGetTypeID(),
              ["i", "s", "q", "l"].contains(String(cString: build.objCType)),
              build.intValue > 0, plist["CFBundleVersion"] as? String == String(build.intValue) else { throw invalid }
        return build.intValue
    }

    private struct Signature {
        let code: SecStaticCode
        let identifier: String
        let hash: Data
        let leaf: Data?
        let runtime: Bool
        let requirement: SecRequirement?
        let requirementData: Data?

        var isPublisher: Bool {
            guard let leaf else { return false }
            return SHA256.hash(data: leaf).map { String(format: "%02x", $0) }.joined() == publisherSHA256
        }

        init(code: SecStaticCode) throws {
            self.code = code
            var raw: CFDictionary?
            guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &raw) == errSecSuccess,
                  let info = raw as? [String: Any], let flags = info[kSecCodeInfoFlags as String] as? NSNumber,
                  let id = info[kSecCodeInfoIdentifier as String] as? String,
                  let digest = info[kSecCodeInfoUnique as String] as? Data else { throw invalid }
            hash = digest
            identifier = id
            let options = SecCodeSignatureFlags(rawValue: flags.uint32Value)
            runtime = options.contains(.runtime)
            if options.contains(.adhoc) {
                leaf = nil
                requirement = nil
                requirementData = nil
            } else {
                var policy: SecRequirement?
                var bytes: CFData?
                guard let cert = (info[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first,
                      SecCodeCopyDesignatedRequirement(code, [], &policy) == errSecSuccess, let policy,
                      SecRequirementCopyData(policy, [], &bytes) == errSecSuccess, let bytes,
                      SecStaticCodeCheckValidity(code, [], policy) == errSecSuccess else { throw publisher }
                leaf = SecCertificateCopyData(cert) as Data
                requirement = policy
                requirementData = bytes as Data
            }
        }
    }

    // Only the pinned leaf and its normal per-binary designated requirement are accepted.
    // SHA-1 here is the certificate reference syntax of a macOS code requirement. The
    // separate SHA-256 pin above authenticates the complete DER leaf, including on first migration.
    private static func requirePublisher(_ signatures: [Signature], app: URL, name: String, id: String) throws {
        let ids = targets(app, name: name).dropLast().map(\.lastPathComponent) + [id]
        guard signatures.count == ids.count else { throw publisher }
        for (signature, expectedID) in zip(signatures, ids) {
            guard signature.isPublisher, let leaf = signature.leaf, signature.identifier == expectedID,
                  expectedID.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else { throw publisher }
            let fingerprint = Insecure.SHA1.hash(data: leaf).map { String(format: "%02x", $0) }.joined()
            let expression = #"identifier "\#(expectedID)" and certificate leaf = H"\#(fingerprint)""#
            var dr: SecRequirement?
            var data: CFData?
            guard SecRequirementCreateWithString(expression as CFString, [], &dr) == errSecSuccess, let dr,
                  SecRequirementCopyData(dr, [], &data) == errSecSuccess, let data,
                  signature.requirementData == data as Data else { throw publisher }
        }
    }

    /// Nested tools must always be checked and signed before the enclosing bundle.
    private static func targets(_ app: URL, name: String) -> [URL] {
        let tools = ["SwiftDown": "swiftdown-native-host", "SwiftTick": "swifttick-mcp", "SwiftHUD": "agent-hud-engine"]
        guard let helper = tools[name] else { return [app] }
        return [app.appendingPathComponent("Contents/MacOS/" + helper), app]
    }

    private static func signatures(_ app: URL, name: String) throws -> [Signature] {
        let files = targets(app, name: name)
        let expected = [name] + files.dropLast().map(\.lastPathComponent)
        let bin = app.appendingPathComponent("Contents/MacOS")
        guard try Set(fm.contentsOfDirectory(atPath: bin.path)) == Set(expected) else { throw invalid }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        let signatures = try files.map { url -> Signature in
            var code: SecStaticCode?
            guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
                  SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess else { throw invalid }
            return try Signature(code: code)
        }
        guard let main = signatures.last, signatures.allSatisfy({ $0.leaf == main.leaf }) else { throw publisher }
        return signatures
    }

    private static func restoreIdentity(_ cert: Data, previous: [Signature], incoming: [Signature],
                                        in app: URL, name: String) throws {
        // SHA-1 is the keychain selector required by codesign. Compare the full leaf DER as well.
        let pin = Insecure.SHA1.hash(data: cert).map { String(format: "%02X", $0) }.joined()
        let apple = "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.2] exists"
        try run("/usr/bin/codesign", ["--verify", "--strict", "-R=" + apple, Bundle.main.bundlePath], failure: signing)
        let identities = try run("/usr/bin/security", ["find-identity", "-v", "-p", "codesigning"], failure: signing)
        guard identities.contains(pin) else { throw signing }
        for (index, file) in targets(app, name: name).enumerated() {
            var args = ["--force", "--sign", pin, "--timestamp=none", "--identifier", previous[index].identifier]
            if previous[index].runtime || incoming[index].runtime { args += ["--options", "runtime"] }
            try run("/usr/bin/codesign", args + [file.path], failure: signing)
        }
    }

    @discardableResult
    private static func run(_ executable: String, _ arguments: [String], failure: Failure = invalid) throws -> String {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments
        task.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C", "HOME": fm.homeDirectoryForCurrentUser.path]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw failure }
        return String(decoding: data, as: UTF8.self)
    }

    private static func scheduleRelaunch(_ app: URL, stage: URL, name: String) throws {
        // Fixed script only. All paths are positional arguments, never shell source.
        let script = #"""
        for ((n=0; n<600; n++)); do
            kill -0 "$1" 2>/dev/null || break
            /bin/sleep 0.1
        done
        kill -0 "$1" 2>/dev/null && exit 1
        launch() {
            if [[ "$4" == background ]]; then
                /usr/bin/open -g "$2" --args --background
            else
                /usr/bin/open -g "$2"
            fi
        }
        if launch "$@"; then
            /bin/rm -rf "$3"
        else
            # Keep both bundles if Launch Services refuses the new build.
            if [[ "$(/usr/bin/stat -f %i "$2")" == "$5" ]] &&
               /bin/mv "$2" "$3/Failed.app"; then
                /bin/mv "$3/${2##*/}" "$2" || { /bin/mv "$3/Failed.app" "$2"; exit 1; }
                launch "$@"
            fi
        fi
        """#
        let bg = ["SwiftDown", "SwiftTick", "SwiftHUD"].contains(name)
        var disk = stat()
        guard lstat(app.path, &disk) == 0 else { throw invalid }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        task.arguments = ["--noprofile", "--norc", "-c", script, "relaunch", String(getpid()),
                          app.path, stage.path, bg ? "background" : "normal", String(disk.st_ino)]
        task.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": fm.homeDirectoryForCurrentUser.path]
        task.currentDirectoryURL = URL(fileURLWithPath: "/")
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
    }
}
