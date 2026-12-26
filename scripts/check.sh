#!/bin/bash
# Isolated offline checks, no Xcode, live credentials or API calls needed.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
xcrun swiftc -I TradingAgent/ISSConnection -swift-version 5 -warnings-as-errors -parse-as-library -target arm64-apple-macosx14.0 \
    TradingAgent/{Data,Engine,Models,Storage}/*.swift TradingAgent/App/AppModel.swift Checks/*.swift \
    -o build/TradingAgentChecks
build/TradingAgentChecks
