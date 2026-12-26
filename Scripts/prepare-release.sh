#!/bin/bash
# Verify the untrusted build on an isolated runner before any private keys are available.
set -euo pipefail
cd "$RUNNER_TEMP"
python3 - "$APP" "input/build.zip" <<'PY'
import os, re, stat, sys, zipfile
name, path = sys.argv[1:]
seen = set()
with zipfile.ZipFile(path) as archive:
    entries = archive.infolist()
    if not 0 < len(entries) < 4096 or sum(i.file_size for i in entries) >= 256000000:
        sys.exit("Invalid archive size")
    for item in entries:
        path = item.filename.removesuffix("/")
        parts = path.split("/")
        mode = item.external_attr >> 16
        if (not re.fullmatch(r"[a-zA-Z0-9._/-]+", path)
            or parts[0] != name + ".app" or len(parts) > 32
            or any(p in ("", ".", "..") for p in parts)
            or mode & 0o6000 or item.file_size > 128000000
            or not (stat.S_ISDIR(mode) if item.is_dir() else stat.S_ISREG(mode))
            or path.lower() in seen):
            sys.exit("Invalid archive entry")
        seen.add(path.lower())
PY
app="release/$APP.app"
ditto -x -k input/build.zip release
codesign --verify --deep --strict "$app"
info="$app/Contents/Info.plist"
[[ "$(plutil -extract CFBundleIdentifier raw "$info")" == "$BUNDLE_ID" ]]
[[ "$(plutil -extract CFBundleExecutable raw "$info")" == "$APP" ]]
[[ "$(lipo -archs "$app/Contents/MacOS/$APP")" == arm64 ]]
for target in "$app" "$app/Contents/MacOS/agent-hud-engine"; do
    codesign -dv "$target" 2>&1 | grep -Fx 'Signature=adhoc' >/dev/null
done
plutil -insert MacUpdateCommit -string "$GITHUB_SHA" "$info"
plutil -insert MacUpdateBuild -integer 1100 "$info"
plutil -replace CFBundleVersion -string 1100 "$info"
plutil -replace CFBundleShortVersionString -string '2.2.0' "$info"
if [[ "$NEED_BRIDGE" == true ]]; then
    # The original updater accepts only ad hoc archives. This tag is created exactly once.
    codesign --force --sign - --timestamp=none "$app"
    codesign --verify --deep --strict "$app"
    ditto -c -k --norsrc --keepParent "$app" "$APP-macOS-arm64.zip"
fi
plutil -replace MacUpdateBuild -integer "$BUILD" "$info"
plutil -replace CFBundleVersion -string "$BUILD" "$info"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$info"
