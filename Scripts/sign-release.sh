#!/bin/bash
# Called only by the release job, on a fresh machine. Never run the downloaded app.
set -euo pipefail
umask 077
: "${MACOS_CODESIGN_P12:?missing signing certificate}" "${MACOS_CODESIGN_PASSWORD:?missing signing password}"
: "${RUNNER_TEMP:?}" "${APP:?}" "${BUNDLE_ID:?}"
[[ "$APP" == "SwiftHUD" && "$BUNDLE_ID" == "local.personal.agentquota" ]]
dir="$(mktemp -d "$RUNNER_TEMP/sign.XXXXXXXX")"
kc="$dir/release.keychain-db"
trust_added=false
cleanup() {
    if [[ "$trust_added" == true ]]; then
        sudo -n /usr/bin/security remove-trusted-cert -d "$dir/leaf.cer" >/dev/null 2>&1 || true
        sudo -n /usr/bin/security delete-certificate -Z "$pin" /Library/Keychains/System.keychain >/dev/null 2>&1 || true
    fi
    security delete-keychain "$kc" >/dev/null 2>&1 || true
    rm -rf "$dir"
}
trap cleanup EXIT
printf '%s' "$MACOS_CODESIGN_P12" | /usr/bin/base64 -D > "$dir/identity.p12"
unset MACOS_CODESIGN_P12
password="$(/usr/bin/openssl rand -hex 32)"
security create-keychain -p "$password" "$kc"
security unlock-keychain -p "$password" "$kc"
security import "$dir/identity.p12" -k "$kc" -P "$MACOS_CODESIGN_PASSWORD" -T /usr/bin/codesign >/dev/null
unset MACOS_CODESIGN_PASSWORD
rm "$dir/identity.p12"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$kc" >/dev/null
unset password

# The keychain selector and the macOS DR use SHA-1. Pin the full certificate with SHA-256 separately.
selector='ecb53e4144932a91c9dac4835b6a29f5c2ef17b8'
pin='bd10386d236e0158488b0dd8936324e8aa621c0f6d856bcfc72e5374a61e2e15'
# Only an isolated GitHub VM may change its search list or use the scoped trust fallback.
hosted=false
if [[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]; then
    hosted=true
    security list-keychains -d user -s "$kc"
fi
identity="$(printf '%s' "$selector" | tr '[:lower:]' '[:upper:]')"
security find-identity -p codesigning "$kc" | grep -F "$identity" >/dev/null || {
    echo 'The expected signing identity is missing from the temporary keychain.' >&2
    exit 1
}
sign_target() {
    local target="$1" identifier="$2" dr leaf
    dr="identifier \"$identifier\" and certificate leaf = H\"$selector\""
    local args=(--force --sign "$identity" --identifier "$identifier" --timestamp=none
                --requirements "=designated => $dr" "$target")
    echo "Signing $identifier"
    if ! codesign --keychain "$kc" "${args[@]}"; then
        # Some macOS releases filter self-signed identities out of codesign's
        # lookup. Only retry with the pinned public leaf, for code signing
        # on this disposable hosted VM. Nothing is installed on client Macs.
        [[ "$hosted" == true && "$trust_added" == false ]] || exit 1
        security find-certificate -p "$kc" | /usr/bin/openssl x509 -outform DER -out "$dir/leaf.cer"
        [[ "$(shasum -a 256 "$dir/leaf.cer" | cut -d' ' -f1)" == "$pin" ]] || exit 1
        echo 'Retrying with a temporary code-signing trust setting for this leaf'
        trust_added=true
        sudo -n /usr/bin/security add-trusted-cert -d -r trustRoot -p codeSign \
            -k /Library/Keychains/System.keychain "$dir/leaf.cer"
        codesign "${args[@]}"
    fi
    codesign --verify --strict "-R=$dr" "$target"
    codesign -d --extract-certificates="$dir/leaf" "$target"
    leaf="$(shasum -a 256 "$dir/leaf0" | cut -d' ' -f1)"
    [[ "$leaf" == "$pin" ]] || { echo 'Unexpected release certificate' >&2; exit 1; }
    rm "$dir/leaf0"
    codesign -d -r- "$target" 2>&1 | grep -Fx "designated => $dr" >/dev/null
}
app="$RUNNER_TEMP/release/$APP.app"
sign_target "$app/Contents/MacOS/agent-hud-engine" "agent-hud-engine"
sign_target "$app" "$BUNDLE_ID"
codesign --verify --deep --strict "$app"
