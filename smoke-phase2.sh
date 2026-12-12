#!/bin/zsh
# Smoke test Fáze 2: současný běh PHP 5.6 + 8.3, shimy, exec, composer, přepnutí verze bez restartu.
set -uo pipefail
cd "$(dirname "$0")"

CLI="./build/localnest"
[ -x "$CLI" ] || { echo "Nejdřív ./build.sh"; exit 1; }
fail() { echo "CHYBA: $1"; $CLI stop >/dev/null 2>&1 || true; exit 1; }

echo "==> Startuji stack…"
$CLI start --json 2>build/smoke2-start.log | tee build/smoke2-status.json >/dev/null || fail "start"
PORT=$(python3 -c "import json;d=json.load(open('build/smoke2-status.json'));print(d['httpPort'])")
python3 - <<'PY' || fail "neběží oba FPM pooly současně"
import json,sys
d=json.load(open("build/smoke2-status.json"))
names={s["name"]:s["running"] for s in d["services"]}
if not (names.get("php-fpm-5.6") and names.get("php-fpm-8.3")):
    print("CHYBA pooly:", names, file=sys.stderr); sys.exit(1)
PY

echo "==> Přiřazuji fixture projekty na 5.6 a 8.3 (současně)…"
$CLI site set-php hello56-php 5.6 --yes --json >/dev/null || fail "set-php hello56"
$CLI site set-php hello-php 8.3 --yes --json >/dev/null || fail "set-php hello"

V83=$(curl -s --max-time 15 -H "Host: hello-php.localnest" "http://127.0.0.1:$PORT/index.php")
V56=$(curl -s --max-time 15 -H "Host: hello56-php.localnest" "http://127.0.0.1:$PORT/index.php")
echo "$V83"; echo "$V56"
case "$V83" in *"PHP 8.3"*) ;; *) fail "hello-php nehlásí 8.3";; esac
case "$V56" in *"PHP 5.6"*) ;; *) fail "hello56-php nehlásí 5.6";; esac
echo "OK současný běh 5.6 + 8.3"

echo "==> Shim php v projektové složce…"
SHIMBIN="$HOME/Library/Application Support/LocalNest/bin"
OUT56=$(cd Fixtures/hello56-php && PATH="$SHIMBIN:$PATH" php -v | head -1)
echo "$OUT56"
case "$OUT56" in *"PHP 5.6"*) ;; *) fail "shim php v hello56 neukazuje 5.6";; esac

echo "==> localnest exec (php + composer pod správnou verzí)…"
$CLI exec hello56-php -- php -v | head -1 | grep -q "PHP 5.6" || fail "exec php 5.6"
$CLI exec hello56-php -- composer --version | grep -q "Composer version 2.2" || fail "composer pod 5.6"
$CLI exec hello-php -- composer --version | grep -q "Composer version 2.2" || fail "composer pod 8.3"
$CLI exec hello56-php -- php -r 'exit(extension_loaded("pdo_mysql") && extension_loaded("mcrypt") ? 0 : 1);' || fail "PHP 5.6 nemá pdo_mysql/mcrypt"
echo "OK exec + composer"

echo "==> Přepnutí verze bez restartu stacku (hello-php 8.3 -> 5.6 -> 8.3)…"
$CLI site set-php hello-php 5.6 --yes --json >/dev/null || fail "set-php switch 5.6"
SW=""
for i in 1 2 3 4 5; do
  SW=$(curl -s --max-time 15 -H "Host: hello-php.localnest" "http://127.0.0.1:$PORT/index.php")
  case "$SW" in *"PHP 5.6"*) break;; esac
  sleep 1
done
case "$SW" in *"PHP 5.6"*) ;; *) fail "po přepnutí nehlásí 5.6 ($SW)";; esac
$CLI site set-php hello-php 8.3 --yes --json >/dev/null || fail "set-php switch zpet"
SW2=""
for i in 1 2 3 4 5; do
  SW2=$(curl -s --max-time 15 -H "Host: hello-php.localnest" "http://127.0.0.1:$PORT/index.php")
  case "$SW2" in *"PHP 8.3"*) break;; esac
  sleep 1
done
case "$SW2" in *"PHP 8.3"*) ;; *) fail "po přepnutí zpět nehlásí 8.3 ($SW2)";; esac
echo "OK přepnutí bez restartu"

echo "==> Zastavuji a kontroluji sirotky…"
$CLI stop --json >/dev/null
sleep 1
ORPHANS=$(pgrep -f "Application Support/LocalNest/(runtimes|run)" | wc -l | tr -d ' ')
[ "$ORPHANS" = "0" ] || fail "po stopu zůstaly procesy ($ORPHANS)"
echo "SMOKE FAZE 2 OK"
