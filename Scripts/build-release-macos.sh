#!/bin/bash
# Run from a full checkout on an arm64 macOS runner. Stage only, never install.
set -euo pipefail

fail() { echo "SwiftHUD build failed: $*" >&2; exit 1; }
[[ $# == 1 && "$1" == /*.app ]] || fail "Pass one absolute .app output path"
[[ ! -e "$1" && ! -L "$1" ]] || fail "Output already exists"
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] || fail "Requires an Apple Silicon Mac"
[[ -f Cargo.lock && -f swift-ui/Resources/Info.plist ]] || fail "Run from the repository root"

output="$1"
mkdir -p "$(dirname "$output")"
scratch=$(mktemp -d "$(dirname "$output")/.swifthud.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
app="$scratch/SwiftHUD.app"
bin="$app/Contents/MacOS"
res="$app/Contents/Resources"
assets=src/packages/hud/src/assets
mkdir -p "$bin" "$res/VendorIcons" "$scratch/home"
export MACOSX_DEPLOYMENT_TARGET=14.0
target=arm64-apple-macosx14.0
triple=aarch64-apple-darwin
build="${CARGO_TARGET_DIR:-"$PWD/target"}"
export CARGO_PROFILE_RELEASE_STRIP=symbols
# Rust embeds dependency paths in panic locations, even in stripped builds.
export CARGO_ENCODED_RUSTFLAGS="--remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=/cargo"$'\x1f'"--remap-path-prefix=$PWD=."

echo "Building the locked SwiftHUD engine"
cargo build --locked --release --package agent-hud-engine --target "$triple" \
    --target-dir "$build" --message-format=json-render-diagnostics > "$scratch/artifacts.jsonl"
install -m 755 "$build/$triple/release/agent-hud-engine" "$bin/agent-hud-engine"

echo "Testing the SwiftUI data model and login migration"
swiftc -swift-version 5 -target "$target" -parse-as-library \
    swift-ui/Sources/{Models,QuotaChartModel}.swift swift-ui/Tests/QuotaChartTests.swift -o "$scratch/quota-test"
"$scratch/quota-test"
swiftc -swift-version 5 -target "$target" -parse-as-library -D TESTING \
    swift-ui/Scripts/Install.swift swift-ui/Tests/LoginMigrationTests.swift -o "$scratch/login-test"
"$scratch/login-test"

echo "Building SwiftHUD and its resources"
swiftc -swift-version 5 -O -file-prefix-map "$PWD=." -target "$target" \
    -framework AppKit -framework SwiftUI -framework Charts -framework Foundation \
    swift-ui/Sources/*.swift -o "$bin/SwiftHUD"
cp swift-ui/Resources/Info.plist "$app/Contents/Info.plist"
[[ $(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist") == local.personal.agentquota ]] || fail "Unexpected bundle ID"
[[ $(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist") == SwiftHUD ]] || fail "Unexpected executable"
swift swift-ui/Scripts/generate_icon.swift "$scratch/AppIcon.iconset"
iconutil -c icns "$scratch/AppIcon.iconset" -o "$res/AppIcon.icns"
# Only package artwork used by the native UI. Other assets have separate terms.
for vendor in claude chatgpt antigravity cursor deepseek grok copilot qwen kimi; do
    cp "$assets/$vendor.png" "$res/VendorIcons/"
done
cp LICENSE "$assets/THIRD_PARTY_NOTICES.txt" "$assets/LobeIcons-LICENSE.txt" "$res/"

# Collect notices only from the crates Cargo actually built, never from unrelated caches.
python3 - "$scratch/artifacts.jsonl" "$res/Rust-Notices.txt" <<'PY'
import json, pathlib, sys
crates = {}
for line in pathlib.Path(sys.argv[1]).read_text().splitlines():
    event = json.loads(line)
    if event["reason"] == "compiler-artifact" and event["package_id"].startswith("registry+"):
        root = pathlib.Path(event["manifest_path"]).parent
        crates[root.name] = root
if not crates:
    sys.exit("Missing Cargo dependency metadata")
with open(sys.argv[2], "w", encoding="utf-8") as notices:
    for name, root in sorted(crates.items()):
        print(name, file=notices)
        # objc2 crates refer to the upstream MIT terms without shipping a license file.
        if name.startswith("objc2-"):
            print("MIT. See https://github.com/madsmtm/objc2/blob/8852b424193ca41602281b3d7540d7c8ed51e49a/LICENSE.md", file=notices)
        for path in sorted(root.rglob("*")):
            if path.name.upper().startswith(("LICENSE", "LICENCE", "COPYING", "COPYRIGHT", "NOTICE")):
                if path.is_file() and not path.is_symlink():
                    print(path.relative_to(root), file=notices)
                    print(path.read_text(encoding="utf-8", errors="replace"), file=notices)
        print(file=notices)
PY

echo "Checking arm64 binaries and ad hoc signatures"
for executable in "$bin/agent-hud-engine" "$bin/SwiftHUD"; do
    [[ $(lipo -archs "$executable") == arm64 ]] || fail "Unexpected architecture"
done
codesign --force --timestamp=none --sign - "$bin/agent-hud-engine"
codesign --force --timestamp=none --sign - "$app"
codesign --verify --strict --deep "$app"
for signed in "$bin/agent-hud-engine" "$app"; do
    codesign -dv "$signed" 2>&1 | grep -Fx 'Signature=adhoc' >/dev/null || fail "Expected an ad hoc signature"
done

# The demo engine has no account readers and never claims the live collector.
python3 - "$bin/agent-hud-engine" "$scratch/home" <<'PY'
import json, subprocess, sys
home = sys.argv[2]
demo = subprocess.run([sys.argv[1], "--demo"], cwd=home, text=True, timeout=60, check=True,
    env={"HOME": home, "CFFIXED_USER_HOME": home, "TMPDIR": home, "PATH": "/usr/bin:/bin"},
    input='{"id":1,"method":"snapshot"}\n', stdout=subprocess.PIPE)
snapshot = json.loads(demo.stdout)["result"]
if snapshot.get("mode") != "demo" or not snapshot.get("quotas"):
    sys.exit("SwiftHUD demo snapshot failed")
PY

mv "$app" "$output"
echo "Staged $output"
