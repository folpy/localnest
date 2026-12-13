#!/bin/zsh
# Sestavení .app bez Xcode: přímý swiftc (Command Line Tools) + CLI `localnest`.
# Vzor: Lumichat build.sh.
set -euo pipefail
cd "$(dirname "$0")"

SDK="$(xcrun --show-sdk-path)"
OUT_DIR="build"
APP_BUNDLE="$OUT_DIR/LocalNest.app"
# úklid artefaktů z éry LocalDev (přejmenování — jméno adresáře repozitáře zůstává)
rm -rf "$OUT_DIR/LocalDev.app"
rm -f "$OUT_DIR/localdev"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

echo "==> Kompiluji aplikaci LocalNest (swiftc, macOS 14+, arm64)…"
swiftc -swift-version 5 -parse-as-library \
  -target arm64-apple-macosx14.0 \
  -sdk "$SDK" \
  -O \
  -framework AppKit -framework ServiceManagement \
  -o "$APP_BUNDLE/Contents/MacOS/LocalNest" \
  Sources/LocalNestCore/*.swift Sources/LocalNest/*.swift

cp Resources/Info.plist "$APP_BUNDLE/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp Scripts/manifest.json "$APP_BUNDLE/Contents/Resources/manifest.json"
cp Scripts/build-php56-mcrypt.sh "$APP_BUNDLE/Contents/Resources/build-php56-mcrypt.sh"

echo "==> Kompiluji CLI localnest…"
swiftc -swift-version 5 \
  -target arm64-apple-macosx14.0 \
  -sdk "$SDK" \
  -O \
  -o "$OUT_DIR/localnest" \
  Sources/LocalNestCore/*.swift Sources/LocalNestCLI/main.swift
cp Scripts/manifest.json "$OUT_DIR/manifest.json"
cp Scripts/build-php56-mcrypt.sh "$OUT_DIR/build-php56-mcrypt.sh"
# CLI uvnitř aplikace (zdroj pro aliasy v bin/ po prvním spuštění z GUI) —
# musí být v balíčku před podpisem, jinak pečeť podpisu nesedí
cp "$OUT_DIR/localnest" "$APP_BUNDLE/Contents/Resources/localnest"
xattr -cr "$APP_BUNDLE" 2>/dev/null || true
codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true
# dočasný alias starého jména příkazu (odstranení ve Fázi 5, PREJMENOVANI §3)
printf '#!/bin/sh\nexec "$(dirname "$0")/localnest" "$@"\n' > "$OUT_DIR/localdev"
chmod +x "$OUT_DIR/localdev"

echo "Hotovo: $APP_BUNDLE a $OUT_DIR/localnest (alias: $OUT_DIR/localdev)"
echo "Spustit: open $APP_BUNDLE"
