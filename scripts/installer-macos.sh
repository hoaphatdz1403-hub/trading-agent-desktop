#!/bin/bash
# Default: package the local Release. --signed: re-sign the exact public v0.4.4 app.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
PKG=TradingAgent-0.4.4-macOS-arm64.pkg
ZIP=TradingAgent-macOS.zip
PUBLISHED="$ROOT/release/$ZIP"
SIGNED="$ROOT/build/signed-macos"

fail() { echo "$*" >&2; exit 1; }
usage() { fail "Usage: $0 [--check-input | --signed (set MACOS_TEAM_ID and NOTARY_PROFILE)]"; }
[[ $# -le 1 ]] || usage
mode="${1:-local}"
case "$mode" in local|--check-input|--signed) ;; *) usage ;; esac

mkdir -p "$ROOT/build"
stage=$(mktemp -d "$ROOT/build/pkg.XXXXXX")
trap 'rm -rf "$stage"' EXIT

# This archive contains one Mach-O and no nested code. Don't apply its entitlements
# to arbitrary binaries or sign a changed archive on behalf of the publisher.
verify_entitlements() {
    codesign -d --xml --entitlements - "$1" > "$stage/actual.plist"
    python3 - "$stage/actual.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    ent = plistlib.load(f)
if (len(ent) != 2 or ent.get("com.apple.security.app-sandbox") is not False
        or ent.get("com.apple.security.network.client") is not True):
    raise SystemExit("Unexpected Trading Agent entitlements")
PY
}

# Reject ambiguous identities before contacting Apple. Never use '-' as a fallback.
identity() {
    security find-identity -v -p "$2" | awk -F '"' -v kind="$1" -v team="$MACOS_TEAM_ID" '
        index($2, "Developer ID " kind ": ") == 1 && $2 ~ "[(]" team "[)]$" { name=$2; n++ }
        END { if (n == 1) print name; else exit 1 }' ||
        fail "Expected exactly one valid Developer ID $1 identity for this team"
}

notarize() {
    local report="$stage/$2.plist"
    xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" \
        --wait --timeout 60m --no-progress --output-format plist > "$report" ||
        fail "Apple submission for $2 failed or timed out. Check notarytool history before retrying."
    echo "$2 submission ID: $(plutil -extract id raw "$report")"
    [[ "$(plutil -extract status raw "$report")" == Accepted ]] ||
        fail "Apple did not accept $2. Inspect the submission with notarytool log."
}

verify_app() {
    codesign --verify --deep --strict "$1"
    codesign -dvv "$1" 2> "$stage/app-signature"
    grep -Fxq "Authority=$app_identity" "$stage/app-signature" || fail "Unexpected app signer"
    grep -Fxq "TeamIdentifier=$MACOS_TEAM_ID" "$stage/app-signature" || fail "Team ID mismatch"
    grep -Eq '^CodeDirectory .*flags=.*runtime' "$stage/app-signature" || fail "Missing hardened runtime"
    grep -q '^Timestamp=' "$stage/app-signature" || fail "Missing timestamp"
    verify_entitlements "$1"
}

assess_app() {
    verify_app "$1"
    xcrun stapler validate "$1"
    spctl --assess --type execute "$1"
}

if [[ "$mode" == local ]]; then
    APP="$ROOT/build/Build/Products/Release/Trading Agent.app"
else
    expected=393efb8b706269dfc0ef6ed83fe4aeb3dc140c14f03bcc0aa95ac01acdcce848
    cp "$PUBLISHED" "$stage/input.zip"
    echo "$expected  $stage/input.zip" | shasum -a 256 -c -
    ditto -x -k "$stage/input.zip" "$stage/input"
    APP="$stage/input/Trading Agent.app"
fi
codesign --verify --strict "$APP"
test "$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")" = 0.4.4
lipo -verify_arch arm64 "$APP/Contents/MacOS/Trading Agent"

if [[ "$mode" != local ]]; then
    verify_entitlements "$APP"
    if [[ "$mode" == --check-input ]]; then
        echo "Verified original v0.4.4 archive, app integrity, arm64 and entitlements (offline)."
        exit 0
    fi
    [[ ! -e "$SIGNED" && ! -L "$SIGNED" ]] || fail "Move the existing build/signed-macos directory first"
    [[ "${MACOS_TEAM_ID:-}" =~ ^[A-Z0-9]{10}$ ]] || fail "Set MACOS_TEAM_ID to the Apple Developer Team ID"
    [[ -n "${NOTARY_PROFILE:-}" ]] || fail "Set NOTARY_PROFILE to the notarytool Keychain profile name"
    app_identity=$(identity Application codesigning)
    pkg_identity=$(identity Installer basic)
    xcrun --find stapler >/dev/null
    xcrun --find notarytool >/dev/null
    mv "$stage/actual.plist" "$stage/entitlements.plist"
    codesign --force --sign "$app_identity" --options runtime --timestamp \
        --entitlements "$stage/entitlements.plist" "$APP"
    verify_app "$APP"
    ditto -c -k --keepParent "$APP" "$stage/app.zip"
    notarize "$stage/app.zip" app
    xcrun stapler staple "$APP"
    assess_app "$APP"
    mkdir "$stage/output"
    ditto -c -k --keepParent "$APP" "$stage/output/$ZIP"
    ditto -x -k "$stage/output/$ZIP" "$stage/check-zip"
    assess_app "$stage/check-zip/Trading Agent.app"
fi

mkdir -p "$stage/root" "$stage/resources"
ditto --norsrc --noextattr --noacl "$APP" "$stage/root/Trading Agent.app"
cp Packaging/macOS/*.html "$stage/resources/"
pkgbuild --analyze --root "$stage/root" "$stage/comps.plist"
plutil -replace 0.BundleIsRelocatable -bool NO "$stage/comps.plist"
plutil -replace 0.BundleOverwriteAction -string upgrade "$stage/comps.plist"
pkgbuild --root "$stage/root" --component-plist "$stage/comps.plist" --install-location /Applications \
    --identifier local.tradingagent.mac.pkg --version 0.4.4 --ownership recommended "$stage/TradingAgent-core.pkg"
options=(--distribution Packaging/macOS/Distribution.xml --resources "$stage/resources" --package-path "$stage")
if [[ "$mode" == --signed ]]; then
    options+=(--sign "$pkg_identity" --timestamp)
fi
productbuild "${options[@]}" "$stage/result.pkg"
if [[ "$mode" == --signed ]]; then
    pkgutil --check-signature "$stage/result.pkg" | grep -F "$pkg_identity" >/dev/null
    notarize "$stage/result.pkg" installer
    xcrun stapler staple "$stage/result.pkg"
    xcrun stapler validate "$stage/result.pkg"
    pkgutil --check-signature "$stage/result.pkg" | grep -F "$pkg_identity" >/dev/null
    spctl --assess --type install "$stage/result.pkg"
fi
pkgutil --expand-full "$stage/result.pkg" "$stage/extracted"
check="$stage/extracted/TradingAgent-core.pkg/Payload/Trading Agent.app"
codesign --verify --strict "$check"
diff -rq "$APP" "$check"
installer -dominfo -pkg "$stage/result.pkg" | grep CurrentUserHomeDirectory
if [[ "$mode" == --signed ]]; then
    assess_app "$check"
    mv "$stage/result.pkg" "$stage/output/$PKG"
    (cd "$stage/output" && shasum -a 256 "$PKG" "$ZIP" > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
    mv "$stage/output" "$SIGNED"
    echo "$SIGNED"
else
    mkdir -p "$ROOT/dist"
    mv "$stage/result.pkg" "$ROOT/dist/$PKG"
    echo "$ROOT/dist/$PKG"
fi
