#!/bin/bash
# Stage only source files and the verified application. Do not include history,
# development settings from xcuserdata, local credentials or previous archives.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
APP="$ROOT/build/Build/Products/Release/Trading Agent.app"
if [[ ! -d "$APP" ]]; then
  echo "Сначала выполните ./scripts/run.sh --build" >&2
  exit 1
fi
codesign --verify --strict "$APP"
mkdir -p dist
STAGE="$(mktemp -d "$ROOT/build/package.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
src="$STAGE/TradingAgentDesktop"
mkdir -p "$src"
export COPYFILE_DISABLE=1
tar -cf - \
  --exclude xcuserdata --exclude '*.xcuserstate' --exclude .DS_Store \
  --exclude '*.store*' --exclude 'Package.StoreAssociation.xml' --exclude '*.msix*' --exclude '*.appx*' --exclude '.env*' --exclude '*.pem' --exclude '*.key' \
  --exclude node_modules --exclude .vs --exclude '*.user' --exclude '*.pfx' --exclude '*.p12' \
  --exclude '*.p8' --exclude '*.cer' --exclude '*.csr' --exclude '*.certSigningRequest' \
  --exclude '*.keychain*' --exclude '*.provisionprofile' --exclude '*.mobileprovision' \
  --exclude 'Packaging/Windows/MarketRoute' --exclude 'MarketRoute.json' --exclude '*.dat' --exclude '*.log' --exclude 'secrets.*' \
  TradingAgent TradingAgent.xcodeproj TradingAgentTests Checks Fixtures script scripts Packaging Windows \
  LICENSE THIRD_PARTY_NOTICES.md PRIVACY.md CODE_SIGNING.md README.md INSTALL.md HANDOFF.md project.yml .gitignore .gitattributes .github/ISSUE_TEMPLATE .github/workflows/windows-release.yml docs \
  | tar -xf - -C "$src"
(cd "$STAGE" && zip -Xqry TradingAgent-source.zip TradingAgentDesktop)
(cd "$(dirname "$APP")" && zip -Xqry "$STAGE/TradingAgent-macOS.zip" "Trading Agent.app")
mv "$STAGE"/TradingAgent-*.zip "$ROOT/dist/"
(
  cd dist
  files=(TradingAgent-source.zip TradingAgent-macOS.zip)
  for installer in TradingAgent-0.4.4-macOS-arm64.pkg TradingAgent-0.4.6-Windows11-x64-Setup.exe; do
    if [[ -f "$installer" ]]; then files+=("$installer"); fi
  done
  shasum -a 256 "${files[@]}" > SHA256SUMS
  shasum -a 256 -c SHA256SUMS
)
