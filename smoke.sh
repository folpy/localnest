#!/bin/zsh
# Smoke test živého stacku (Fáze 1): start -> fixture PHP -> databáze -> restart -> stop.
# Předpokládá ./build.sh. Runtime se instaluje do Application Support/LocalNest.
set -uo pipefail
cd "$(dirname "$0")"

CLI="./build/localnest"
[ -x "$CLI" ] || { echo "Nejdřív ./build.sh"; exit 1; }

echo "==> Zastavuji případně běžící stack…"
$CLI stop >/dev/null 2>&1 || true

echo "==> Startuji stack (případně instaluji runtime)…"
$CLI start --json 2>build/smoke-start.log | tee build/smoke-status.json >/dev/null
python3 - <<'PY'
import json,sys
d=json.load(open("build/smoke-status.json"))
if not d.get("httpPort"): print("CHYBA: chybí httpPort", file=sys.stderr); sys.exit(1)
bad=[s for s in d["services"] if not s["running"]]
if bad: print("CHYBA: služby neběží:", bad, file=sys.stderr); sys.exit(1)
print("OK porty:", d["httpPort"], d["mariadbPort"])
PY
PORT=$(python3 -c "import json;print(json.load(open('build/smoke-status.json'))['httpPort'])")
SOCK=$(python3 -c "import json;print(json.load(open('build/smoke-status.json'))['mariadbSocket'])")

echo "==> Testuji fixture projekt (Host: hello-php.localnest)…"
# zajistit známý stav (předchozí přerušený běh mohl hello-php nechat na 5.6) + retry po reloadu
$CLI site set-php hello-php 8.3 --yes --json >/dev/null 2>&1 || true
OUT=""
for i in 1 2 3 4 5; do
  OUT=$(curl -s --max-time 15 -H "Host: hello-php.localnest" "http://127.0.0.1:$PORT/index.php")
  case "$OUT" in *"PHP 8.3"*) break;; esac
  sleep 1
done
echo "$OUT"
case "$OUT" in
  *"LocalNest fixture PHP 8.3"*"intl=1"*"mysqli=1"*"opcache=1"*) ;;
  *) echo "CHYBA: neočekávaná odpověď fixture"; $CLI stop >/dev/null 2>&1 || true; exit 1 ;;
esac

echo "==> Testuji MariaDB přes socket…"
MARIA=$(ls ~/Library/Application\ Support/LocalNest/runtimes/mariadb/*/*/bin/mariadb 2>/dev/null | head -1)
# DB projektu hello-php vznikla ještě v éře LocalDev — jména existujících DB se nepřejmenovávají (PREJMENOVANI §2.3)
"$MARIA" -S "$SOCK" -u root -N -e "SELECT VERSION(); SHOW DATABASES LIKE 'localdev_hello_php';"
"$MARIA" -S "$SOCK" -u root -e "CREATE TABLE IF NOT EXISTS localdev_hello_php.smoke_persist (id INT PRIMARY KEY, note VARCHAR(50)); INSERT INTO localdev_hello_php.smoke_persist VALUES (1,'ok') ON DUPLICATE KEY UPDATE note='ok';"

echo "==> Restartuji stack a ověřuji persistenci dat…"
$CLI restart --json >/dev/null 2>build/smoke-restart.log || { echo "CHYBA: restart"; exit 1; }
GOT=$("$MARIA" -S "$SOCK" -u root -N -e "SELECT note FROM localdev_hello_php.smoke_persist WHERE id=1;")
[ "$GOT" = "ok" ] || { echo "CHYBA: data po restartu chybí (got=$GOT)"; exit 1; }
echo "OK data přežila restart"

echo "==> Zastavuji stack a kontroluji sirotky…"
$CLI stop --json >/dev/null
sleep 1
ORPHANS=$(pgrep -f "Application Support/LocalNest/(runtimes|run)" | wc -l | tr -d ' ')
if [ "$ORPHANS" != "0" ]; then
  echo "CHYBA: po stopu zůstaly procesy stacku ($ORPHANS)"
  pgrep -fl "Application Support/LocalNest/(runtimes|run)" || true
  exit 1
fi
echo "SMOKE OK"
