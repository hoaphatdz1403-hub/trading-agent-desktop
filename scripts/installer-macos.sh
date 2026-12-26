#!/bin/bash
# Package an already verified Release without touching the installed application.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
APP="$ROOT/build/Build/Products/Release/Trading Agent.app"
OUT="$ROOT/dist/TradingAgent-0.4.4-macOS-arm64.pkg"
mkdir -p "$ROOT/dist"
codesign --verify --strict "$APP"
test "$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")" = 0.4.4
lipo -verify_arch arm64 "$APP/Contents/MacOS/Trading Agent"
stage=$(mktemp -d "$ROOT/build/pkg.XXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/root" "$stage/resources"
ditto --norsrc --noextattr --noacl "$APP" "$stage/root/Trading Agent.app"
cp Packaging/macOS/*.html "$stage/resources/"
pkgbuild --analyze --root "$stage/root" "$stage/comps.plist"
plutil -replace 0.BundleIsRelocatable -bool NO "$stage/comps.plist"
plutil -replace 0.BundleOverwriteAction -string upgrade "$stage/comps.plist"
pkgbuild --root "$stage/root" --component-plist "$stage/comps.plist" --install-location /Applications \
    --identifier local.tradingagent.mac.pkg --version 0.4.4 --ownership recommended "$stage/TradingAgent-core.pkg"
productbuild --distribution Packaging/macOS/Distribution.xml --resources "$stage/resources" --package-path "$stage" "$stage/result.pkg"
pkgutil --expand-full "$stage/result.pkg" "$stage/extracted"
check="$stage/extracted/TradingAgent-core.pkg/Payload/Trading Agent.app"
codesign --verify --strict "$check"
diff -rq "$APP" "$check"
installer -dominfo -pkg "$stage/result.pkg" | grep CurrentUserHomeDirectory
mv "$stage/result.pkg" "$OUT"
echo "$OUT"
