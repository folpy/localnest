#!/bin/zsh
# Lokální testy bez Xcode/SwiftPM: zkompiluje jádro + testovací runner přes swiftc a spustí jej.
# Musí projít před každým commitem (vzor Lumichat).
set -euo pipefail
cd "$(dirname "$0")"

SDK="$(xcrun --show-sdk-path)"
mkdir -p build
echo "==> Kompiluji testovací runner…"
swiftc -swift-version 5 -parse-as-library \
  -target arm64-apple-macosx14.0 \
  -sdk "$SDK" \
  -o build/run_tests \
  Sources/LocalNestCore/*.swift \
  Tests/LocalNestTests/TestCases.swift \
  Tests/Runner/main.swift

echo "==> Spouštím testy…"
./build/run_tests "$@"
