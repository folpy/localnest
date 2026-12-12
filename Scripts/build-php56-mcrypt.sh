#!/bin/bash
# Vlastní build PHP 5.6.40 s rozšířením mcrypt (rozhodnutí uživatele po bráně Fáze 2:
# bezvatriko volá mcrypt přímo a shivam lahev ho nemá — viz DECISIONS.md).
#
# Vychází ze zdrojů shivammathur/php-src-backports (stejný tarball jako lahev)
# a z configure argumentů jeho formule php@5.6, rozšířených o --with-mcrypt.
# Závislosti (hlavičky i knihovny pro linkování) se stahují jako lahve z manifestu
# (Scripts/manifest.json) do dočasného adresáře — globální Homebrew se nemění.
# libmcrypt se kompiluje staticky, takže výsledné PHP nemá novou runtime závislost.
#
# Požadavky na tomto stroji: autoconf, re2c, bison (build nástroje, ne runtime).
# Použití: build-php56-mcrypt.sh <výstupní-adresář>
#   Cíl je strom v uspořádání lahve (<out>/bin/php, <out>/sbin/php-fpm, <out>/lib/…)
#   — instalátor z něj udělá standardní runtime strom (přebalení závislostí).
set -euo pipefail

OUT="${1:?Chybí cílový adresář}"
case "$OUT" in
  /*) ;;
  *) OUT="$(pwd)/$OUT" ;;
esac
mkdir -p "$OUT"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
MANIFEST="${LOCALNEST_MANIFEST:-}"
if [ -z "$MANIFEST" ]; then
  if [ -f "$SCRIPT_DIR/../Scripts/manifest.json" ]; then
    MANIFEST="$SCRIPT_DIR/../Scripts/manifest.json"
  elif [ -f "$SCRIPT_DIR/manifest.json" ]; then
    MANIFEST="$SCRIPT_DIR/manifest.json"
  else
    echo "Chybí manifest.json (Scripts/manifest.json)" >&2; exit 1
  fi
fi
TAG="${LOCALNEST_BOTTLE_TAG:-arm64_golden_gate}"

for tool in autoconf re2c bison python3 curl; do
  command -v "$tool" >/dev/null 2>&1 || { echo "Chybí build nástroj: $tool" >&2; exit 1; }
done
# Homebrew bison je keg-only a PHP buildconf vyžaduje bison >= 3.0
# (systémový /usr/bin/bison 2.3 configure odmítne) — preferuj keg verzi, když existuje.
if [ -x /opt/homebrew/opt/bison/bin/bison ]; then
  export PATH="/opt/homebrew/opt/bison/bin:$PATH"
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/localnest-php56-build.XXXXXX")"
cleanup() { [ "${KEEP_WORK:-0}" = "1" ] || rm -rf "$WORK"; }
trap cleanup EXIT
echo "==> Pracovní adresář: $WORK"
echo "==> Cíl buildu:      $OUT"

SDK="$(xcrun --show-sdk-path)"
HEADERS="$SDK/usr"

# ---------------------------------------------------------------- závislosti z lahví
echo "==> Stahuji závislosti z lahví manifestu…"
python3 - "$MANIFEST" "$TAG" "$WORK" <<'PY'
import hashlib, json, os, re, sys, tarfile, urllib.parse, urllib.request

manifest_path, tag, work = sys.argv[1], sys.argv[2], sys.argv[3]
manifest = json.load(open(manifest_path))
by_id = {b["id"]: b for b in manifest["bottles"]}
php56 = by_id["php@5.6"]
ids = list(php56.get("deps") or [])
for extra in ["libx11", "libxcb", "libxau", "libxdmcp", "xorgproto", "fontconfig"]:
    if extra not in ids and extra in by_id:
        ids.append(extra)

tokens = {}
def download(entry):
    bt = entry["bottles"].get(tag) or next(iter(entry["bottles"].values()))
    scope = bt["tokenScope"]
    if scope not in tokens:
        url = "https://ghcr.io/token?service=ghcr.io&scope=" + urllib.parse.quote(scope)
        with urllib.request.urlopen(url, timeout=30) as r:
            tokens[scope] = json.load(r)["token"]
    dest = os.path.join(work, "dl", entry["id"] + "-" + entry["version"] + ".tar.gz")
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    req = urllib.request.Request(bt["url"], headers={"Authorization": "Bearer " + tokens[scope]})
    with urllib.request.urlopen(req, timeout=300) as r, open(dest, "wb") as f:
        while True:
            chunk = r.read(1 << 20)
            if not chunk: break
            f.write(chunk)
    digest = hashlib.sha256(open(dest, "rb").read()).hexdigest()
    assert digest == bt["sha256"], f"SHA256 nesouhlasí pro {entry['id']}"
    return dest

env_lines = []
for dep_id in ids:
    entry = by_id.get(dep_id)
    if entry is None:
        print(f"  přeskočeno (není v manifestu): {dep_id}", file=sys.stderr)
        continue
    tar_path = download(entry)
    dest = os.path.join(work, "deps", dep_id)
    os.makedirs(dest, exist_ok=True)
    with tarfile.open(tar_path) as tf:
        tf.extractall(dest)
    # verze v archivu může mít příponu revize (např. 2.3.3_6) — najdi skutečný adresář
    formula_dir = os.path.join(dest, dep_id)
    subdirs = [d for d in os.listdir(formula_dir) if os.path.isdir(os.path.join(formula_dir, d))]
    assert len(subdirs) == 1, f"neočekávaná struktura lahve {dep_id}: {subdirs}"
    version_dir = os.path.join(formula_dir, subdirs[0])
    var = "PREFIX_" + re.sub(r"[^A-Za-z0-9]", "_", dep_id.upper())
    env_lines.append(f'{var}="{version_dir}"')
    print(f"  {dep_id} {entry['version']}")
with open(os.path.join(work, "deps.env"), "w") as f:
    f.write("\n".join(env_lines) + "\n")
PY
# shellcheck disable=SC1090
. "$WORK/deps.env"

# Přepis zástupných cest @@HOMEBREW_*@@ ve stažených lahvích na skutečné cesty
# tohoto pracovního adresáře — jinak by binárky závislostí (a později i PHP)
# za běhu buildu hledaly knihovny v neexistujícím /opt/homebrew layoutu.
echo "==> Přepisuji cesty závislostí…"
python3 - "$WORK" <<'PY'
import os, subprocess, sys
work = sys.argv[1]
deps_root = os.path.join(work, "deps")
prefixes = {}
for dep_id in sorted(os.listdir(deps_root)):
    formula_dir = os.path.join(deps_root, dep_id, dep_id)
    if not os.path.isdir(formula_dir):
        continue
    subs = [d for d in os.listdir(formula_dir) if os.path.isdir(os.path.join(formula_dir, d))]
    if len(subs) == 1:
        prefixes[dep_id] = os.path.join(formula_dir, subs[0])

def is_macho(p):
    try:
        with open(p, "rb") as f:
            return f.read(4) in (b'\xcf\xfa\xed\xfe', b'\xfe\xed\xfa\xcf', b'\xca\xfe\xba\xbe')
    except Exception:
        return False

def owner_prefix(dep, own_id):
    parts = dep.split("/")
    for i, part in enumerate(parts):
        if part == "opt" and i + 1 < len(parts) and parts[i + 1] in prefixes:
            return prefixes[parts[i + 1]]
        if part.startswith("@@HOMEBREW_CELLAR@@") and i + 1 < len(parts) and parts[i + 1] in prefixes:
            return prefixes[parts[i + 1]]
    return prefixes.get(own_id)

for dep_id, prefix in prefixes.items():
    own_lib = os.path.join(prefix, "lib")
    for sub in ["bin", "lib", "sbin"]:
        d = os.path.join(prefix, sub)
        if not os.path.isdir(d):
            continue
        for name in os.listdir(d):
            path = os.path.join(d, name)
            if not os.path.isfile(path) or not is_macho(path):
                continue
            os.chmod(path, 0o755)
            out = subprocess.run(["otool", "-L", path], capture_output=True, text=True).stdout
            for line in out.splitlines()[1:]:
                dep = line.strip().split(" (")[0]
                if not dep.startswith("@@HOMEBREW_"):
                    continue
                base = os.path.basename(dep)
                owner = owner_prefix(dep, dep_id)
                if owner is None:
                    continue
                target = os.path.join(owner, "lib", base)
                if os.path.exists(target):
                    subprocess.run(["install_name_tool", "-change", dep, target, path], capture_output=True)
            if ".dylib" in name:
                outd = subprocess.run(["otool", "-D", path], capture_output=True, text=True).stdout.splitlines()
                if len(outd) > 1 and outd[1].strip().startswith("@@HOMEBREW_"):
                    subprocess.run(["install_name_tool", "-id", os.path.join(own_lib, name), path], capture_output=True)
            if os.path.isdir(own_lib):
                subprocess.run(["install_name_tool", "-add_rpath", own_lib, path], capture_output=True)
            subprocess.run(["codesign", "--force", "--sign", "-", path], capture_output=True)
print("fixup hotový")
PY
# icu-config má prefix natvrdo jako @@HOMEBREW_PREFIX@@ — nahradit skutečnou cestou
if [ -f "$PREFIX_ICU4C_79/bin/icu-config" ]; then
  sed -i '' "s|@@HOMEBREW_PREFIX@@/opt/icu4c@79|$PREFIX_ICU4C_79|g" "$PREFIX_ICU4C_79/bin/icu-config"
fi

# Falešný systémový prefix: jen symlinky na SDK stub knihovny, které PHP potřebuje.
# Díky tomu -L na SDK nepřichází před lahvové knihovny (jinak by např. systémová
# libsqlite3 bez load_extension stínila lahvovou) a configure najde libiconv.dylib.
SYSROOT="$WORK/sysroot-prefix"
mkdir -p "$SYSROOT/lib"
ln -sfn "$SDK/usr/include" "$SYSROOT/include"
for l in z bz2 iconv xml2 xslt exslt edit krb5 gssapi_krb5 sasl2 charset; do
  tgt="$(ls "$SDK/usr/lib/lib$l.tbd" 2>/dev/null || ls "$SDK/usr/lib/lib$l".*.tbd 2>/dev/null | head -1)"
  [ -n "$tgt" ] && ln -sf "$tgt" "$SYSROOT/lib/lib$l.dylib"
done

# LDFLAGS/PKG_CONFIG_PATH ze všech stažených závislostí
LDFLAGS=""
PKG_CONFIG_PATH=""
LIBRARY_PATH=""
for d in "$WORK"/deps/*/*/*/; do
  [ -d "$d/lib" ] && LDFLAGS="$LDFLAGS -L$d/lib"
  [ -d "$d/lib" ] && LIBRARY_PATH="$LIBRARY_PATH$d/lib:"
  [ -d "$d/lib/pkgconfig" ] && PKG_CONFIG_PATH="$PKG_CONFIG_PATH$d/lib/pkgconfig:"
done
export LDFLAGS PKG_CONFIG_PATH LIBRARY_PATH
CPPFLAGS="-DU_USING_ICU_NAMESPACE=1 -DSQLITE_OMIT_LOAD_EXTENSION=1"
for p in "$WORK"/deps/*/*/*/; do
  [ -d "$p/include" ] && CPPFLAGS="$CPPFLAGS -I$p/include" || true
done
CPPFLAGS="$CPPFLAGS -I$PREFIX_FREETYPE/include/freetype2"
export CPPFLAGS

# ---------------------------------------------------------------- libmcrypt staticky
echo "==> Buduji libmcrypt staticky…"
LIBMCRYPT_SHA256="e4eb6c074bbab168ac47b947c195ff8cef9d51a211cdd18ca9c9ef34d27a373e"
curl -fsSL --retry 3 -o "$WORK/libmcrypt.tar.gz" \
  "https://sourceforge.net/projects/mcrypt/files/Libmcrypt/2.5.8/libmcrypt-2.5.8.tar.gz/download"
echo "$LIBMCRYPT_SHA256  $WORK/libmcrypt.tar.gz" | shasum -a 256 -c - >/dev/null
tar -xzf "$WORK/libmcrypt.tar.gz" -C "$WORK"
(cd "$WORK/libmcrypt-2.5.8" \
  && ./configure --prefix="$WORK/mcrypt" --disable-shared --build=arm-apple-darwin24.0 \
       CFLAGS="-O2 -fPIC -std=gnu89 -Wno-implicit-function-declaration -Wno-implicit-int" >/dev/null \
  && make -j"$(sysctl -n hw.ncpu)" >/dev/null \
  && make install >/dev/null)

# ---------------------------------------------------------------- PHP 5.6 zdroje
echo "==> Stahuji zdroje PHP 5.6 (shivam backports)…"
PHP56_SHA256="779061ac26e633a1fd52317531a8473bf89872408540ee708d8e3fa285a89538"
curl -fsSL --retry 3 -o "$WORK/php56.tar.gz" \
  "https://github.com/shivammathur/php-src-backports/archive/25fce28ca29c7bea677695e50c5ed52139122d20.tar.gz"
echo "$PHP56_SHA256  $WORK/php56.tar.gz" | shasum -a 256 -c - >/dev/null
tar -xzf "$WORK/php56.tar.gz" -C "$WORK"
SRC="$WORK/php-src-backports-25fce28ca29c7bea677695e50c5ed52139122d20"
cd "$SRC"

# tidy-html5 >=5.0 přejmenoval hlavičku (stejná oprava jako ve formuli shivama)
grep -q "buffio.h" ext/tidy/tidy.c && sed -i '' 's/buffio\.h/tidybuffio.h/' ext/tidy/tidy.c || true

export CFLAGS="-O2 -Wno-implicit-function-declaration -Wno-incompatible-function-pointer-types -Wno-implicit-int -Wno-int-conversion -std=gnu99 -DU_DEFINE_FALSE_AND_TRUE=1"
export CXXFLAGS="-O2 -DU_DEFINE_FALSE_AND_TRUE=1 -std=c++17"
export lt_cv_path_SED=sed

echo "==> buildconf…"
./buildconf --force >/dev/null 2>&1 || ./buildconf --force

echo "==> configure…"
./configure \
  --prefix="$OUT" \
  --localstatedir="$OUT/var" \
  --sysconfdir="$OUT/etc/php" \
  --with-config-file-path="$OUT/etc/php" \
  --with-config-file-scan-dir="$OUT/etc/php/conf.d" \
  --with-pear="$OUT/share/php/pear" \
  --enable-bcmath \
  --enable-calendar \
  --enable-dba \
  --enable-exif \
  --enable-fpm \
  --enable-intl \
  --enable-mbregex \
  --enable-mbstring \
  --enable-mysqlnd \
  --enable-opcache \
  --enable-pcntl \
  --enable-phpdbg \
  --enable-shmop \
  --enable-soap \
  --enable-sockets \
  --enable-sysvmsg \
  --enable-sysvsem \
  --enable-sysvshm \
  --enable-wddx \
  --enable-zip \
  --with-fpm-user="$USER" \
  --with-fpm-group="$(id -gn)" \
  --with-curl="$PREFIX_CURL" \
  --with-freetype-dir="$PREFIX_FREETYPE" \
  --with-gd="$PREFIX_GD" \
  --with-gettext="$PREFIX_GETTEXT" \
  --with-gmp="$PREFIX_GMP" \
  --with-iconv="$SYSROOT" \
  --with-icu-dir="$PREFIX_ICU4C_79" \
  --with-jpeg-dir="$PREFIX_JPEG_TURBO" \
  --with-kerberos="$SYSROOT" \
  --with-layout=GNU \
  --with-ldap="$PREFIX_OPENLDAP" \
  --with-ldap-sasl="$SYSROOT" \
  --with-libzip="$PREFIX_LIBZIP" \
  --with-mcrypt="$WORK/mcrypt" \
  --with-mysql-sock="$OUT/run/mysql.sock" \
  --with-mysqli=mysqlnd \
  --with-mysql=mysqlnd \
  --with-pdo-mysql=mysqlnd \
  --with-openssl="$PREFIX_OPENSSL_4" \
  --with-pdo-dblib="$PREFIX_FREETDS" \
  --with-pdo-odbc="unixODBC,$PREFIX_UNIXODBC" \
  --with-pdo-pgsql="$PREFIX_LIBPQ" \
  --with-pdo-sqlite="$PREFIX_SQLITE" \
  --with-pgsql="$PREFIX_LIBPQ" \
  --with-pic \
  --with-png-dir="$PREFIX_LIBPNG" \
  --with-pspell="$PREFIX_ASPELL" \
  --with-sqlite3="$PREFIX_SQLITE" \
  --with-tidy="$PREFIX_TIDY_HTML5" \
  --with-unixODBC="$PREFIX_UNIXODBC" \
  --with-xmlrpc \
  --with-xpm-dir="$PREFIX_LIBXPM" \
  --with-bz2="$SYSROOT" \
  --with-libedit="$SYSROOT" \
  --with-libxml-dir="$SYSROOT" \
  --with-xsl="$SYSROOT" \
  --with-zlib="$SYSROOT" \
  >"$WORK/configure.log" 2>&1 || { echo "configure selhalo — viz $WORK/configure.log (KEEP_WORK=1 pro zachování)"; cp "$WORK/configure.log" /tmp/localnest-php56-configure.log 2>/dev/null || true; cp config.log /tmp/localnest-php56-config.log 2>/dev/null || true; exit 1; }

echo "==> make (může trvat několik minut)…"
make -j"$(sysctl -n hw.ncpu)" >"$WORK/make.log" 2>&1 || { echo "make selhalo — viz $WORK/make.log"; cp "$WORK/make.log" /tmp/localnest-php56-make.log 2>/dev/null || true; exit 1; }
make install >"$WORK/install.log" 2>&1 || { echo "make install selhalo — viz $WORK/install.log"; cp "$WORK/install.log" /tmp/localnest-php56-install.log 2>/dev/null || true; exit 1; }

echo "==> Hotovo: $OUT"
"$OUT/bin/php" -v 2>&1 | head -2 || true
"$OUT/bin/php" -m 2>/dev/null | grep -x mcrypt && echo "mcrypt: přítomen" || echo "mcrypt: CHYBÍ"
