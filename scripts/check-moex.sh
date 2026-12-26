#!/bin/bash
# Optional public quotes only. No model API calls.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 0 ]]; then echo "usage: $0" >&2; exit 2; fi
mkdir -p build
testdir=$(mktemp -d "$PWD/build/moex-check.XXXXXX")
trap 'rm -rf "$testdir"' EXIT
cp TradingAgent/MoexRoot.crt "$testdir/"
xcrun swiftc -I TradingAgent/ISSConnection -swift-version 5 -warnings-as-errors -parse-as-library -target arm64-apple-macosx14.0 \
    TradingAgent/{Data,Engine,Models,Storage}/*.swift TradingAgent/App/AppModel.swift Checks/Live/MoexSmoke.swift \
    -o "$testdir/MoexSmoke"
"$testdir/MoexSmoke"
