import CryptoKit
import Foundation

@main
struct UpdateFeedTests {
    private static func reject<T>(_ operation: () throws -> T) {
        do { _ = try operation(); fatalError("Accepted invalid update") } catch { }
    }

    static func main() async throws {
        if CommandLine.arguments.count == 3 {
            let manifest = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
            let release = try MacUpdateFeed.decode(manifest)
            let isBridge = URL(fileURLWithPath: CommandLine.arguments[1]).lastPathComponent == "macOS-arm64.json"
            precondition(isBridge ? release.build == 1100 : release.build > 2000)
            try MacUpdateFeed.verify(URL(fileURLWithPath: CommandLine.arguments[2]), release: release)
            print("Verified \(release.project) \(release.version) \(release.build) \(release.commit)")
            return
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--live"]) {
            let release = try await MacUpdateFeed.fetch()
            print("Verified latest release \(release.project) \(release.version) \(release.build) \(release.commit)")
            return
        }
        let key = Curve25519.Signing.PrivateKey()
        let pub = key.publicKey.rawRepresentation.base64EncodedString()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let content = Data("example".utf8)
        try content.write(to: file)
        func envelope(project: String, id: String, tamper: Bool = false) throws -> Data {
            let fields = MacUpdateFeed.Release(project: project, bundleID: id, version: "1.1.1",
                commit: String(repeating: "a", count: 40),
                sha256: SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined(),
                build: 2001, bytes: content.count)
            var bytes = try JSONEncoder().encode(fields)
            let signature = try key.signature(for: bytes)
            if tamper { bytes[0] ^= 1 }
            return try JSONEncoder().encode(["payload": bytes, "signature": signature])
        }
        let id = MacUpdateFeed.bundleID, project = MacUpdateFeed.project
        let valid = try envelope(project: project, id: id)
        let release = try MacUpdateFeed.decode(valid, key: pub)
        precondition(release.build == 2001 && release.download.absoluteString == "https://github.com/\(project)/releases/download/mac-2001/\(MacUpdateFeed.archiveName)")
        precondition(MacUpdateFeed.latest.absoluteString == "https://github.com/\(project)/releases/latest/download/macOS-signed-arm64.json")
        try MacUpdateFeed.verify(file, release: release)
        reject { try MacUpdateFeed.decode(valid) }
        reject { try MacUpdateFeed.decode(envelope(project: "other", id: id), key: pub) }
        reject { try MacUpdateFeed.decode(envelope(project: project, id: "other"), key: pub) }
        reject { try MacUpdateFeed.decode(envelope(project: project, id: id, tamper: true), key: pub) }
        reject { try MacUpdateFeed.decode(Data(repeating: 0, count: 16385), key: pub) }
        try Data("changed".utf8).write(to: file)
        reject { try MacUpdateFeed.verify(file, release: release) }
        try Data("short".utf8).write(to: file)
        reject { try MacUpdateFeed.verify(file, release: release) }
        print("PASS signed update, URL, identity, tamper and archive checks")
    }
}
