#!/bin/zsh
# Jednopříkazový release: bumpne verzi, sestaví appku + CLI, zabalí zip
# a (pokud je dostupné `gh` a je nastavený remote) vytvoří GitHub release.
# Vzor: Lumichat publish-release.sh — bez Sparkle (rozhodnutí uživatele,
# viz DECISIONS §17 zadání; příprava appcastu až po jeho rozhodnutí).
#
# Použití:
#   ./publish-release.sh [X.Y.Z]          ostrý release (vyžaduje čistý strom)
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

CURRENT=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
if [[ -z "$VERSION" ]]; then
  VERSION=$(echo "$CURRENT" | awk -F. '{$3++; print $1 "." $2 "." $3}')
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
  echo "==> Posouvám verzi v Info.plist na $VERSION…"
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" Resources/Info.plist
  BUILDNUM=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" Resources/Info.plist)
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $((BUILDNUM + 1))" Resources/Info.plist
fi

echo "==> Build…"
./build.sh

mkdir -p build/releases
ZIP="build/releases/LocalNest-$VERSION.zip"
rm -f "$ZIP"
echo "==> Balím $ZIP…"
ditto -c -k --keepParent build/LocalNest.app build/releases/_stage.app
mkdir -p build/releases/_stage
mv build/releases/_stage.app build/releases/_stage/LocalNest.app
cp build/localnest build/releases/_stage/localnest
(cd build/releases/_stage && zip -qr "../LocalNest-$VERSION.zip" LocalNest.app localnest)
rm -rf build/releases/_stage

echo "    Hotovo: $ZIP"
if [[ "$DRY_RUN" == "1" ]]; then
  echo "    (dry-run — nic nebylo publikováno ani commitnuto; ostrý běh: ./publish-release.sh $VERSION)"
  exit 0
fi

if command -v gh >/dev/null 2>&1 && git remote get-url origin >/dev/null 2>&1; then
  if gh release view "v$VERSION" >/dev/null 2>&1; then
    echo "==> GitHub release v$VERSION už existuje – zip nepřepisuji."
  else
    echo "==> Vytvářím GitHub release v$VERSION…"
    gh release create "v$VERSION" "$ZIP" --title "LocalNest $VERSION" --notes ""
  fi
else
  echo "    (bez GitHub remote/gh — zip je připravený k ručnímu publikování)"
fi

git add Resources/Info.plist
git commit -q -m "Release $VERSION" || true
echo "==> Hotovo: LocalNest $VERSION je zabalený v $ZIP."
