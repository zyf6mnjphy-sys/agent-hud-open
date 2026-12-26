#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
[[ "$(uname -s)" == Darwin ]] || { echo "Build on a Mac." >&2; exit 2; }
export CARGO_TARGET_DIR="$PWD/target"
if ! command -v bun >/dev/null; then
  export BUN_EXECUTABLE="$PWD/target/personal/build-tools/node_modules/bun/bin/bun.exe"
  [[ -x "$BUN_EXECUTABLE" ]] || { echo 'Install Bun for the upstream MCP resource build.' >&2; exit 2; }
fi
# Reuse the locked installation instead of downloading a package-manager binary
# during a rebuild. Keep the upstream resource and Vite build steps intact.
(
  cd src/apps/desktop
  ./node_modules/.bin/tauri build --config src-tauri/tauri.personal.conf.json \
    --config '{"build":{"beforeBuildCommand":"node ../../tooling/package-resources.mjs && ./node_modules/.bin/vite build"}}' \
    --bundles app -- --locked
)
stage="$(mktemp -d "$CARGO_TARGET_DIR/personal/live.XXXXXX")"
app="$stage/Agent HUD Personal.app"
ditto "$CARGO_TARGET_DIR/release/bundle/macos/Agent HUD Personal.app" "$app"
bin="$app/Contents/MacOS"
mv "$bin/Agent HUD Personal" "$bin/agent-hud-personal-native"
cat > "$bin/Agent HUD Personal" <<'LAUNCH'
#!/bin/bash
set -euo pipefail
# Use normal upstream collection with a separate personal data directory.
# Demo remains an optional upstream CLI argument, never injected here.
export AGENTHUD_DATA_DIR="$HOME/Library/Application Support/local.personal.agentquota"
exec "$(dirname "$0")/agent-hud-personal-native" "$@"
LAUNCH
chmod 755 "$bin/Agent HUD Personal"
bash ./sign-mac-app.sh "$app" "/Applications/Agent HUD Personal.app" --deep
plutil -lint "$app/Contents/Info.plist"
echo "Full upstream UI, live personal build: $app"

archive="$CARGO_TARGET_DIR/personal/Agent-HUD-Personal.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$archive"
echo "$archive"
