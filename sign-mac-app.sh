#!/bin/bash
# Usage: bash sign-mac-app.sh staged.app installed.app [--helper filename] [codesign options...]
# Each repository ships its own copy so it can be built without ToolHub.
set -euo pipefail
app="${1:?Missing staged app}"
installed="${2:?Missing install path}"
shift 2
fail() { echo "Signing stopped: $*" >&2; exit 1; }
[[ -d "$app" && ! -L "$app" ]] || fail "Invalid staging directory."
helper=""
if [[ "${1:-}" == --helper ]]; then
    helper="${2:?Missing bundled executable name}"
    [[ "$helper" =~ ^[a-zA-Z0-9_-]+$ && ! -L "$app/Contents/MacOS/$helper" ]] || fail "Invalid bundled executable."
    shift 2
fi
scratch="$(mktemp -d "${TMPDIR:-/tmp}/mac-tools-sign.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT

fingerprint() { shasum -a 1 "$1" | awk '{print toupper($1)}'; }
pin="${MAC_TOOLS_SIGN_IDENTITY:-}"
if [[ -z "$pin" ]]; then
    pin="$(defaults read com.personal.toolhub SigningIdentitySHA1 2>/dev/null || true)"
fi
pin="$(printf '%s' "$pin" | tr '[:lower:]' '[:upper:]')"
[[ -z "$pin" || "$pin" =~ ^[0-9A-F]{40}$ ]] || fail "Set MAC_TOOLS_SIGN_IDENTITY to a full SHA-1 fingerprint."

old=""
if [[ -e "$installed" || -L "$installed" ]]; then
    [[ -d "$installed" && ! -L "$installed" && ! "$installed" -ef "$app" ]] || fail "Invalid installation path."
    bundle_id="$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")"
    [[ -n "$bundle_id" && "$bundle_id" == "$(plutil -extract CFBundleIdentifier raw "$installed/Contents/Info.plist")" ]] ||
        fail "Existing bundle ID differs."
    details="$(codesign -dv --extract-certificates="$scratch/old" "$installed" 2>&1)" ||
        fail "Cannot inspect installed signature."
    if [[ -s "$scratch/old0" ]]; then
        old="$(fingerprint "$scratch/old0")"
    elif grep -q '^Signature size=' <<< "$details"; then
        # A revoked signer can suppress certificate extraction despite a successful display.
        [[ -n "$pin" ]] || fail "Installed certificate unavailable. Explicitly pin a replacement."
        old=unavailable
    elif ! grep -q '^Signature=adhoc$' <<< "$details"; then
        fail "Unknown installed signing identity."
    fi
fi

if [[ -n "$pin" ]]; then
    identity="$pin"
    # Explicit local certificates may be untrusted. Never accept revoked or expired entries.
    security find-identity -p codesigning | awk -v id="$pin" '
        toupper($2)==id && /"( \(CSSMERR_TP_NOT_TRUSTED\))?[[:space:]]*$/ { found=1 }
        END { exit !found }' || fail "Pinned signing identity unavailable, expired or revoked."
    if [[ -n "$old" && "$old" != "$pin" ]]; then
        echo "Signing certificate changed. macOS may require new privacy approvals." >&2
    fi
elif [[ "${MAC_TOOLS_ADHOC:-0}" == 1 ]]; then
    [[ -z "$old" ]] || fail "Cannot replace a certificate signature with an ad hoc signature."
    echo "Explicit ad hoc build. macOS may require new privacy approvals." >&2
    identity=-
else
    # Some security versions include revoked identities even with -v. Reject annotated lines.
    identity="$(security find-identity -v -p codesigning | awk -v old="$old" '
        /"(Apple Development|Developer ID Application): [^"]+"[[:space:]]*$/ &&
        length($2)==40 && $2 ~ /^[[:xdigit:]]+$/ && (old=="" || old==toupper($2)) { print toupper($2) }
    ' | sort -u)"
    [[ "$identity" =~ ^[0-9A-F]{40}$ ]] ||
        fail "No unique matching Apple identity. Set MAC_TOOLS_SIGN_IDENTITY to a valid SHA-1 fingerprint."
fi

# Sign bundled executables before the containing app. No retry with a different identity.
if [[ -n "$helper" ]]; then
    codesign --force --sign "$identity" "$@" "$app/Contents/MacOS/$helper"
fi
codesign --force --sign "$identity" "$@" "$app"
codesign --verify --deep --strict "$app"
[[ "$identity" != - ]] || exit 0
codesign -d --extract-certificates="$scratch/new" "$app" 2>/dev/null
leaf="$scratch/new0"
[[ -s "$leaf" && "$(fingerprint "$leaf")" == "$identity" ]] || fail "Unexpected signer."
if codesign --verify -R='anchor apple generic' "$app" 2>/dev/null; then
    security verify-cert -q -p codeSign -R ocsp -c "$leaf" >/dev/null 2>&1 ||
        fail "Apple certificate verification failed."
else
    [[ -n "$pin" ]] || fail "Non-Apple identities require explicit pinning."
    # Verify a local self-signature without installing any trust settings.
    openssl x509 -in "$leaf" -inform DER -out "$scratch/self.pem"
    openssl verify -check_ss_sig -CAfile "$scratch/self.pem" "$scratch/self.pem" >/dev/null 2>&1 ||
        fail "Expected a valid, explicitly pinned self-signed certificate."
fi
