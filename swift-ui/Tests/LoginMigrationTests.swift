// swiftc -D TESTING -parse-as-library swift-ui/Scripts/Install.swift swift-ui/Tests/LoginMigrationTests.swift -o /tmp/HUDLoginTests
import Foundation

@main
struct LoginMigrationTests {
    static func main() throws {
        let marker = "<!-- Agent HUD autostart -->"
        let job: [String: Any] = [
            "Label": "local.personal.agentquota",
            "ProgramArguments": ["/usr/bin/open", "-g", "-a", "/Applications/Agent HUD Personal.app", "--args", "--background"],
            "LimitLoadToSessionType": "Aqua",
            "RunAtLoad": true
        ]
        func encode(_ changes: [String: Any] = [:], marked: Bool = true) throws -> Data {
            let plist = job.merging(changes) { _, changed in changed }
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            guard marked else { return data }
            return Data(String(decoding: data, as: UTF8.self)
                .replacingOccurrences(of: "<plist ", with: marker + "\n<plist ").utf8)
        }
        let original = try encode()
        let expected = try encode(["ProgramArguments": ["/usr/bin/open", "-g", "-a", "/Applications/SwiftHUD.app", "--args", "--background"]])
        precondition(HUDInstall.migratedJob(original) == expected)
        for input in [expected, Data(), try encode(marked: false), try encode(["Label": "com.example.unrelated"]),
                      try encode(["RunAtLoad": false]), try encode(["ProgramArguments": ["/usr/bin/true"]]),
                      try encode(["KeepAlive": true])] {
            precondition(HUDInstall.migratedJob(input) == nil)
        }
        print("SwiftHUD login migration tests passed.")
    }
}
