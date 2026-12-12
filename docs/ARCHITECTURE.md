# Architektura LocalNest

Native macOS aplikace (SwiftUI, bez Xcode, build přes `swiftc` jako Lumichat)
nahrazující MAMP: **jeden Nginx + MariaDB 11.4 + PHP-FPM pooly per verze
(5.6–8.6)**, každý projekt má vlastní PHP verzi a databázi. Ovládání GUI,
CLI (`localnest`) i integrovaný ověřovací režim sdílejí jedno jádro.

```
LocalNest.app (SwiftUI; hlavní okno + menu bar + nastavení)
  └─ LocalNestCore (bez GUI; testovatelná knihovna)
       Discovery · ConfigGenerator · ProcessManager · RuntimeInstaller
       DatabaseManager · VersionAdvisor · DevProcesses · Migration · Doctor
  ├─ spouští/hlídá přes PID soubory a identitu procesů:
  │    nginx (1×) · php-fpm (1 pool/verze) · mariadbd (1 výchozí instance)
  └─ localnest (CLI, stejné jádro)
```

## Data a runtime

Vše běží pod aktuálním uživatelem (nikdy root), jen na 127.0.0.1:

```
~/Library/Application Support/LocalNest/
  runtimes/   php/<verze>/…, mariadb/11.4/…, nginx/…, tools/ (Composer)
  mariadb-data/default-11.4/   datové soubory instance
  run/        vygenerované configy (nginx.conf, sites/<projekt>.conf,
              php<ver>-fpm.conf/.ini, mariadb.cnf), sockety, PID soubory
  logs/       per-projekt access/error, logy služeb a vývojových procesů
  certs/      self-signed certifikáty HTTPS per projekt
  migration/  dumpy z migrace + zálohy /etc/hosts
  bin/        shimy php/composer/php-fpm + aliasy CLI pro PATH agentů
  projects.json / settings.json / secrets.json (0600)
```

V repozitáři projektu aplikace zapisuje jen `.php-version` (a volitelně
čte `.localnest/nginx.conf` jako escape hatch). **Konfigurační soubory
projektů nikdy needituje** — migrace jen ukazuje, co má uživatel zkontrolovat.

## Runtime binárky

Stahují se za běhu podle `Scripts/manifest.json` (URL + SHA256 per verze
z Homebrew lahví shivammathur/php a homebrew/core; PHP 5.6 je vlastní build
s mcryptem, `Scripts/build-php56-mcrypt.sh`). Lahve se přepisují na soukromé
`@rpath` stromy v datové složce — běh nezávisí na Homebrewu uživatele.
Všechny verze jsou nativní arm64 (Rosetta není potřeba).

## Generování a reload konfigurací

`ConfigGenerator` (čisté textové buildery) generuje hlavní `nginx.conf`,
jeden server blok na projekt (`run/sites/<slug>.conf`, vč. framework pravidel
a volitelného HTTPS bloku) a FPM/php.ini per verze. Před reloadem se config
ověří (`nginx -t`); při chybě zůstává poslední platný config. Změna PHP verze
projektu = přegenerování + reload Nginx (řádově 1 s), bez restartu stacku.

## Procesy

`ProcessManager` startuje/zastavuje služby a před zásahem ověřuje identitu
procesu (PID soubor + cesta k binárce v příkazu) — cizí procesy (MAMP apod.)
se nikdy nezabíjejí. MariaDB se zastavuje graceful admin shutdownem.
`doctor` hlásí zastřelé PID soubory a další nesrovnalosti.

## GUI a ověřování

SwiftUI vrstva je tenký klient jádra (`MainViewModel`, `@Observable`, bez
State maker). Veškeré nastavení je **jen výběrem** (pickery, přepínače,
zaškrtávátka, systémové dialogy) — jediný textový vstup je vyhledávání
projektů. Vestavěný režim `LOCALNEST_VERIFY=1` pořídí screenshoty vlastních
oken a strojový report do `docs/ux-checks/` (zadání §10.8).

## Testy a release

`./run_tests.sh` (unit testy jádra, golden files configů), `./smoke.sh`
a `./smoke-phase2.sh` (živý stack). `./publish-release.sh` bumpne verzi,
sestaví appku+CLI a zabalí zip do `build/releases/` (s `gh` i GitHub release,
když je k dispozici remote; Sparkle je odložené rozhodnutí uživatele).
