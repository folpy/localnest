#!/bin/zsh
# Sestavení .app bez Xcode: přímý swiftc (Command Line Tools) + CLI `localdev`.
# Vzor: Lumichat build.sh.
set -euo pipefail
cd "$(dirname "$0")"

SDK="$(xcrun --show-sdk-path)"
OUT_DIR="build"
APP_BUNDLE="$OUT_DIR/LocalDev.app"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

echo "==> Kompiluji aplikaci LocalDev (swiftc, macOS 14+, arm64)…"
swiftc -swift-version 5 -parse-as-library \
  -target arm64-apple-macosx14.0 \
  -sdk "$SDK" \
  -O \
  -framework AppKit \
  -o "$APP_BUNDLE/Contents/MacOS/LocalDev" \
  Sources/LocalDevCore/*.swift Sources/LocalDev/*.swift

cp Resources/Info.plist "$APP_BUNDLE/Contents/Info.plist"
cp Scripts/manifest.json "$APP_BUNDLE/Contents/Resources/manifest.json"
xattr -cr "$APP_BUNDLE" 2>/dev/null || true
codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true

echo "==> Kompiluji CLI localdev…"
swiftc -swift-version 5 \
  -target arm64-apple-macosx14.0 \
  -sdk "$SDK" \
  -O \
  -o "$OUT_DIR/localdev" \
  Sources/LocalDevCore/*.swift Sources/LocalDevCLI/main.swift
cp Scripts/manifest.json "$OUT_DIR/manifest.json"

echo "Hotovo: $APP_BUNDLE a $OUT_DIR/localdev"
echo "Spustit: open $APP_BUNDLE"
