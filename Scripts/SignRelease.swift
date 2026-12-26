import CryptoKit
import Foundation

let env = ProcessInfo.processInfo.environment
guard CommandLine.arguments.count == 2,
      let keyText = env["MACOS_UPDATE_KEY"], let secret = Data(base64Encoded: keyText),
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: secret),
      key.publicKey.rawRepresentation.base64EncodedString() == "bEYsV4lJYxI9vyWm91Zr4BBTBU8l//3JoumiElcVVWU=",
      env["GITHUB_REPOSITORY"] == "zyf6mnjphy-sys/agent-hud-open",
      let buildText = env["BUILD"], let build = Int(buildText),
      let version = env["VERSION"], let commit = env["GITHUB_SHA"] else {
    FileHandle.standardError.write(Data("Missing or mismatched release configuration.\n".utf8))
    exit(1)
}
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
guard build == 1100 || build > 2000 else { exit(1) }
let suffix = build == 1100 ? "macOS-arm64" : "macOS-signed-arm64"
let zip = try Data(contentsOf: root.appendingPathComponent("SwiftHUD-\(suffix).zip"), options: .mappedIfSafe)
let sha256 = SHA256.hash(data: zip).map { String(format: "%02x", $0) }.joined()
let fields: [String: Any] = [
    "project": "zyf6mnjphy-sys/agent-hud-open", "bundleID": "local.personal.agentquota", "version": version,
    "commit": commit, "build": build, "bytes": zip.count, "sha256": sha256
]
let payload = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
let signature = try key.signature(for: payload)
let signed = ["payload": payload.base64EncodedString(), "signature": signature.base64EncodedString()]
try JSONEncoder().encode(signed).write(to: root.appendingPathComponent("\(suffix).json"), options: .atomic)
