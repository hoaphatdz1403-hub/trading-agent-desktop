#!/bin/bash
# Local preflight only. No uploads, Developer ID certificate or notary credentials.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 0 ]] || { echo "Usage: $0" >&2; exit 2; }
source_app="$PWD/build/Build/Products/Release/Trading Agent.app"
[[ -d "$source_app" ]] || { echo "Run ./scripts/run.sh --build first" >&2; exit 1; }
codesign --verify --strict --deep "$source_app"
stage="$(mktemp -d "$PWD/build/eclipse.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/Trading Agent.app"
bin="$app/Contents/MacOS/Trading Agent"
dest="$PWD/build/eclipse-review"
bundle="$stage/TradingAgent-CBI-input-arm64.zip"
# Only use a copy. Never replace an existing publisher signature.
codesign -dv "$source_app" 2>&1 | grep -Fxq 'Signature=adhoc' || {
  echo 'Expected a local ad hoc development build.' >&2
  exit 1
}
ditto "$source_app" "$app"
plutil -lint TradingAgent/TradingAgent.entitlements
test "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = local.tradingagent.mac
test "$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")" = 'Trading Agent'
test "$(lipo -archs "$bin")" = arm64
for f in LICENSE THIRD_PARTY_NOTICES.md PRIVACY.md; do cmp "$f" "$app/Contents/Resources/$f"; done
cmp TradingAgent/MoexRoot.crt "$app/Contents/Resources/MoexRoot.crt"
otool -L "$bin" | awk 'NR>1 && $1 !~ /^\/(usr\/lib|System\/Library)\// {print "Unexpected linked library"; exit 1}'
cp TradingAgent/TradingAgent.entitlements "$stage/TradingAgent.entitlements"
codesign --force --sign - --options runtime --entitlements "$stage/TradingAgent.entitlements" "$app"
codesign --verify --deep --strict "$app"
codesign -dvv "$app" 2> "$stage/check"
grep -Eq '^CodeDirectory .*flags=.*runtime' "$stage/check"
grep -Fxq 'Signature=adhoc' "$stage/check"
codesign -d --xml --entitlements - "$app" > "$stage/actual.plist" 2>/dev/null
python3 - "$stage" <<'PY'
from pathlib import Path
import sys, plistlib
stage = Path(sys.argv[1])
expected = {'com.apple.security.app-sandbox': False, 'com.apple.security.network.client': True}
for name in ['actual.plist', 'TradingAgent.entitlements']:
    if plistlib.loads((stage / name).read_bytes()) != expected:
        raise SystemExit('Unexpected entitlements')
root = stage / 'Trading Agent.app' / 'Contents'
allowed = {'MacOS/Trading Agent', 'Info.plist', '_CodeSignature/CodeResources',
           'Resources/LICENSE', 'Resources/THIRD_PARTY_NOTICES.md', 'Resources/PRIVACY.md',
           'Resources/MoexRoot.crt', 'Resources/TradingAgent.icns', 'PkgInfo'}
for p in (stage / 'Trading Agent.app').rglob('*'):
    if p.is_symlink() or (not p.is_dir() and str(p.relative_to(root)) not in allowed):
        raise SystemExit('Unexpected file in app bundle')
PY
(cd "$stage" && zip -Xqyr "$bundle" "Trading Agent.app")
mkdir "$stage/check-zip"
ditto -x -k "$bundle" "$stage/check-zip"
codesign --verify --deep --strict "$stage/check-zip/Trading Agent.app"
cmp "$bin" "$stage/check-zip/Trading Agent.app/Contents/MacOS/Trading Agent"
mkdir -p "$dest"
cp "$bundle" "$stage/TradingAgent.entitlements" "$dest/"
(
  cd "$dest"
  shasum -a 256 TradingAgent-CBI-input-arm64.zip TradingAgent.entitlements > SHA256SUMS
  shasum -a 256 -c SHA256SUMS
)
echo "Local review only in build/eclipse-review. Ad hoc, no notarization. Nothing uploaded."
