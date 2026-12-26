#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
SWIFT_DIR="$ROOT_DIR/swift-ui"
BUILD_DIR="$ROOT_DIR/target/personal/swift-hud"
APP_BUNDLE="$BUILD_DIR/SwiftHUD.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
INSTALL_PATH="/Applications/SwiftHUD.app"
PREVIOUS_PATH="$INSTALL_PATH"
LEGACY_PATH="/Applications/Agent HUD Personal.app"
if [[ ! -e "$INSTALL_PATH" && -d "$LEGACY_PATH" ]]; then
    PREVIOUS_PATH="$LEGACY_PATH"
fi
if [[ -L "$INSTALL_PATH" || -L "$PREVIOUS_PATH" ]]; then
    echo "Refusing to replace a symlink." >&2
    exit 1
fi
if [[ -e "$PREVIOUS_PATH" ]]; then
    test "$(plutil -extract CFBundleIdentifier raw "$PREVIOUS_PATH/Contents/Info.plist")" = local.personal.agentquota
fi

if [[ -z "${DEVELOPER_DIR:-}" && -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi
export PATH="$HOME/.cargo/bin:$PATH"

ENGINE_BIN="$ROOT_DIR/target/release/agent-hud-engine"
if [[ "${SKIP_RUST_BUILD:-0}" == "1" && -x "$PREVIOUS_PATH/Contents/MacOS/agent-hud-engine" ]]; then
    echo "==> Reusing existing agent-hud-engine binary (SKIP_RUST_BUILD=1)..."
    ENGINE_BIN="$PREVIOUS_PATH/Contents/MacOS/agent-hud-engine"
elif command -v cargo >/dev/null 2>&1; then
    echo "==> Building headless Rust engine (agent-hud-engine)..."
    cargo build --release --locked -p agent-hud-engine --manifest-path "$ROOT_DIR/Cargo.toml"
elif [[ -x "$PREVIOUS_PATH/Contents/MacOS/agent-hud-engine" ]]; then
    echo "==> cargo not found; reusing existing installed agent-hud-engine..."
    ENGINE_BIN="$PREVIOUS_PATH/Contents/MacOS/agent-hud-engine"
else
    echo "Error: cargo not found and no existing agent-hud-engine at $PREVIOUS_PATH" >&2
    exit 1
fi

echo "==> Preparing SwiftUI app bundle..."
rm -rf "$BUILD_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$SWIFT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
cp "$ENGINE_BIN" "$MACOS_DIR/agent-hud-engine"
chmod 755 "$MACOS_DIR/agent-hud-engine"

echo "==> Generating SwiftHUD app icon..."
swift "$SWIFT_DIR/Scripts/generate_icon.swift" "$BUILD_DIR/AppIcon.iconset"
iconutil -c icns "$BUILD_DIR/AppIcon.iconset" -o "$RESOURCES_DIR/AppIcon.icns"

# Bundle crisp vendor icons for menu bar modules
mkdir -p "$RESOURCES_DIR/VendorIcons"
for icon in claude.png chatgpt.png antigravity.png cursor.png deepseek.png grok.png copilot.png qwen.png kimi.png; do
    if [[ -f "$ROOT_DIR/src/packages/hud/src/assets/$icon" ]]; then
        cp "$ROOT_DIR/src/packages/hud/src/assets/$icon" "$RESOURCES_DIR/VendorIcons/$icon"
    fi
done

echo "==> Compiling native SwiftUI frontend..."
swiftc \
    -swift-version 5 \
    -O \
    -target arm64-apple-macosx14.0 \
    -framework AppKit \
    -framework SwiftUI \
    -framework Charts \
    -framework Foundation \
    "$SWIFT_DIR"/Sources/*.swift \
    -o "$MACOS_DIR/SwiftHUD"

bash "$ROOT_DIR/sign-mac-app.sh" "$APP_BUNDLE" "$PREVIOUS_PATH" --helper agent-hud-engine
if [[ "${BUILD_ONLY:-0}" == 1 ]]; then
    echo "==> Built: $APP_BUNDLE"
    exit 0
fi

echo "==> Installing SwiftHUD..."
swiftc -swift-version 5 -parse-as-library "$SWIFT_DIR/Scripts/Install.swift" -o "$BUILD_DIR/install"
"$BUILD_DIR/install" "$APP_BUNDLE" "$PREVIOUS_PATH" "$INSTALL_PATH"
echo "==> Done: $INSTALL_PATH"
