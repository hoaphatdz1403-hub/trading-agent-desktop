#!/bin/bash
# Build on Apple silicon with either Xcode or the standalone Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-run}"
case "$mode" in
  run|--build|--verify|--logs|--debug) ;;
  *) echo "usage: $0 [run|--build|--verify|--logs|--debug]" >&2; exit 2 ;;
esac
name="Trading Agent"
products="$PWD/build/Build/Products/Release"
app="$products/$name.app"
binary="$app/Contents/MacOS/$name"
mkdir -p "$products"
if xcrun --find xcodebuild >/dev/null 2>&1 && [[ -d TradingAgent.xcodeproj ]]; then
  xcodebuild -quiet -project TradingAgent.xcodeproj -scheme TradingAgent -configuration Release \
    -destination 'platform=macOS' -derivedDataPath "$PWD/build" build
else
  tmp=$(mktemp -d "$products/.bundle.XXXXXX")
  trap 'rm -rf "$tmp"' EXIT
  contents="$tmp/$name.app/Contents"
  mkdir -p "$contents/MacOS" "$contents/Resources"
  cp LICENSE THIRD_PARTY_NOTICES.md PRIVACY.md TradingAgent/TradingAgent.icns TradingAgent/MoexRoot.crt "$contents/Resources/"
  xcrun swiftc -I TradingAgent/ISSConnection -parse-as-library -swift-version 5 -module-name TradingAgent \
    -target arm64-apple-macosx14.0 -O -whole-module-optimization \
    TradingAgent/*/*.swift -o "$contents/MacOS/$name"
  cp TradingAgent/Info.plist "$contents/Info.plist"
  plutil -replace CFBundleExecutable -string "$name" "$contents/Info.plist"
  plutil -replace CFBundleIdentifier -string local.tradingagent.mac "$contents/Info.plist"
  plutil -replace LSMinimumSystemVersion -string 14.0 "$contents/Info.plist"
  codesign --force --sign - --entitlements TradingAgent/TradingAgent.entitlements "$tmp/$name.app"
  codesign --verify --strict "$tmp/$name.app"
  if [[ -e "$app" ]]; then mv "$app" "$tmp/previous.app"; fi
  mv "$tmp/$name.app" "$app"
fi
test -x "$binary"
codesign --verify --strict "$app"
echo "Собрано: $app"
[[ "$mode" == --build ]] && exit 0
# Only restart this checkout's copy. Do not stop an installed app.
app_pid() {
  ps -axo pid=,comm= | awk -v path="$binary" '{ pid=$1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/,""); if ($0 == path) print pid }'
}
for pid in $(app_pid); do kill -TERM "$pid"; done
if [[ "$mode" == --debug ]]; then exec xcrun lldb -- "$binary"; fi
/usr/bin/open -n "$app"
case "$mode" in
  --verify)
    sleep 2
    [[ -n "$(app_pid)" ]] || { echo "Не удалось запустить приложение" >&2; exit 1; }
    echo "Запуск подтверждён, PID $(app_pid)" ;;
  --logs) /usr/bin/log stream --info --style compact --predicate 'process == "Trading Agent"' ;;
esac
