#!/bin/zsh
# Jednopříkazový release: bumpne verzi, sestaví appku, zabalí zip pro Sparkle,
# vygeneruje podepsaný appcast.xml, vytvoří GitHub release, commitne appcast
# a pushne. Vzor: Lumichat publish-release.sh + release.sh.
# EdDSA klíč: privátní je v Keychainu pod účtem dev.localnest.app
# (generate_keys), veřejný je SUPublicEDKey v Info.plistu.
#
# Použití:
#   ./publish-release.sh [X.Y.Z]            ostrý release (vyžaduje čistý strom)
#   ./publish-release.sh [X.Y.Z] --dry-run  jen testy + build + zip, bez bumpnutí a publikování
set -euo pipefail
cd "$(dirname "$0")"

DRY_RUN=0
VERSION=""
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    *) VERSION="$arg" ;;
  esac
done

PLIST="Resources/Info.plist"
CURRENT=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")
if [[ -z "$VERSION" ]]; then
  VERSION=$(echo "$CURRENT" | awk -F. '{$3++; print $1 "." $2 "." $3}')
fi
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Verze musí být ve tvaru X.Y.Z (např. 0.1.1)." >&2
  exit 1
fi

echo "==> Release $VERSION (aktuální: $CURRENT, dry-run: $DRY_RUN)"

if [[ "$(git status --porcelain)" != "" && "$DRY_RUN" == "0" ]]; then
  echo "Pracovní strom není čistý – nejdřív commitni změny (release se dělá z committnutého kódu)." >&2
  git status --short >&2
  exit 1
fi

echo "==> Testy…"
./run_tests.sh

if [[ "$DRY_RUN" == "0" ]]; then
  OLD_BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST")
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $((OLD_BUILD + 1))" "$PLIST"
  echo "==> Verze $VERSION (build $((OLD_BUILD + 1)))"
fi

echo "==> Build…"
./build.sh

RELEASES_DIR="build/releases"
mkdir -p "$RELEASES_DIR"
ZIP_NAME="LocalNest-$VERSION.zip"
STAGING="$RELEASES_DIR/staging"
rm -rf "$STAGING"
mkdir -p "$STAGING"
cp -R build/LocalNest.app "$STAGING/LocalNest.app"
# Sparkle zip: jen .app v kořeni archivu (ditto zachová metadety balíčku)
ditto -c -k --keepParent "$STAGING/LocalNest.app" "$RELEASES_DIR/$ZIP_NAME"
rm -rf "$STAGING"
echo "    Hotovo: $RELEASES_DIR/$ZIP_NAME"

if [[ "$DRY_RUN" == "1" ]]; then
  echo "    (dry-run — nic nebylo publikováno ani commitnuto; ostrý běh: ./publish-release.sh $VERSION)"
  exit 0
fi

SPARKLE_DIR="build/Sparkle-2.10.1"
GENERATE_APPCAST="$SPARKLE_DIR/bin/generate_appcast"
DOWNLOAD_PREFIX="https://github.com/folpy/localnest/releases/download/v$VERSION/"

# Feed necháváme obsahovat jen nejnovější verzi (jinak by generate_appcast
# přepsal adresy starších zipů na novou release URL).
find "$RELEASES_DIR" -maxdepth 1 -type f ! -name "$ZIP_NAME" -delete
rm -rf "$RELEASES_DIR/old_updates" "$RELEASES_DIR/appcast.xml"

echo "==> Generuji appcast (podepisuji EdDSA klíčem)…"
"$GENERATE_APPCAST" --account dev.localnest.app \
    --download-url-prefix "$DOWNLOAD_PREFIX" "$RELEASES_DIR"

ZIP="build/releases/$ZIP_NAME"
if command -v gh >/dev/null 2>&1 && git remote get-url origin >/dev/null 2>&1; then
  if gh release view "v$VERSION" >/dev/null 2>&1; then
    echo "==> GitHub release v$VERSION už existuje – zip nepřepisuji."
  else
    echo "==> Vytvářím GitHub release v$VERSION…"
    gh release create "v$VERSION" "$ZIP" --title "LocalNest $VERSION" --notes ""
  fi
else
  echo "    (bez GitHub remote/gh — zip je připravený k ručnímu publikování jako release v$VERSION)"
fi

cp "$RELEASES_DIR/appcast.xml" appcast.xml
git add "$PLIST" appcast.xml
git commit -q -m "Release $VERSION"
git push origin main

echo "==> Ověřuji živý feed…"
FEED="https://raw.githubusercontent.com/folpy/localnest/main/appcast.xml"
for attempt in 1 2 3 4 5 6 7 8 9 10; do
  if curl -s "$FEED" | grep -q "<title>$VERSION</title>"; then
    echo "Hotovo: LocalNest $VERSION je zveřejněný – v aplikaci se nabídne přes „Zkontrolovat aktualizace…“."
    exit 0
  fi
  sleep 2
done
echo "Upozornění: feed zatím $VERSION neobsahuje (zkontrolujte push a GitHub Pages/raw dostupnost)." >&2
