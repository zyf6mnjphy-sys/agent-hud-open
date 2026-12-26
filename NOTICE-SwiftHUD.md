# SwiftHUD

SwiftHUD is a native macOS adaptation of Agent HUD. This distribution adds a SwiftUI interface, quota integration and a signed macOS release feed. The Rust engine and original sources retain their [Apache-2.0 license](LICENSE) and [third-party notices](docs/third-party.md). The native app uses the nine provider icons identified by its packaging script. The Clawd animation atlas is not bundled with the native application.

The macOS workflow builds and publishes the native SwiftUI client and Rust engine. Upstream Tauri workspace checks remain available on relevant pull requests and by manual dispatch. The separate upstream Windows NSIS package can be built manually or on dedicated Windows branches. It is not the native SwiftHUD application.
