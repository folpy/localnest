# LocalDev — rozhodnutí a audit (Fáze 0)

> Živý dokument podle §18 zadání. Zapisuje se sem každé zásadní rozhodnutí a jeho důvod.
> Fáze 0 proběhla 12. 12. 2026. Nic nebylo nainstalováno „naostro“ (jen `brew fetch` lahví
> do dočasné cache ve `spikes/work/`, která byla po spikech smazána), MAMP ani projekty
> v `~/Sites/dev/` nebyly měněny ani zastavovány.

---

## 1. Audit stroje

| Položka | Hodnota |
|---|---|
| macOS | 27.2.1 (build 26B131) |
| Architektura | arm64, Apple M1 Pro, 10 jader, 16 GB RAM |
| Disk | 460 GiB celkem, **volných jen 83 GiB** (82 % obsazeno) — pozor při migracích velkých DB |
| Swift | 6.4.2, jen Command Line Tools (`/Library/Developer/CommandLineTools`), Xcode.app není — build přes `swiftc` jako Lumichat je jediná cesta |
| Homebrew | 7.0.20 v `/opt/homebrew`; tapy: anomalyco, homebrew/services, oven-sh/bun, shopify, stripe-cli, symfony-cli |
| Homebrew balíčky (php/mariadb/nginx) | **žádné nejsou nainstalované**; v Cellar jsou jen starší knihovny (openssl@3/@4, pcre2 starší, icu4c@77/@78) |
| Porty v době auditu | 8888 (MAMP Apache), **8080 obsazen** běžící aplikací (`php artisan reverb:start --port=8080`, Laravel), 8443/80/443/13306/18080 volné |

Důsledek starších knihoven v Homebrewu: aktuální lahve po prostém rozbalení na tomto stroji
**neběží** (dyld: chybí symbol `_pcre2_code_free_8`, chybí ICU 79 symboly). Lahev se musí
přepřepsat na soukromé závislosti (viz spike níže) — to je potvrzená součást instalátoru.

## 2. Inventář MAMPu (jen čtení, nic se neměnilo)

- **MAMP PRO 6.8.1** (MAMP 6.8), aktivní servery: Apache + MySQL. Konfigurace:
  `/Library/Application Support/appsolute/MAMP PRO/conf/`, preference
  `~/Library/Preferences/de.appsolute.mamppro.plist`.
- **Apache 8888** (SSL 8890 v konfiguraci), **MySQL 5.7.39 port 8889**,
  socket `/Applications/MAMP/tmp/mysql/mysql.sock`,
  datadir `/Library/Application Support/appsolute/MAMP PRO/db/mysql57` — **52 GB, ~85 databází**.
  Nginx je nakonfigurován (7888), ale neběží.
- **DocumentRoot `/Users/michal/Sites/dev`** (109 složek) — jeden společný kořen pro vše.
- **Per-projekt PHP verze v MAMPU neexistuje.** Je jen 6 globálních hostů podle verze
  (v `httpd.conf` + spravovaný blok v `/etc/hosts`):
  `localhost` → PHP 8.3.0, `php56.local` → 5.6.40, `php70.local` → 7.0.33,
  `php72.local` → 7.2.34, `php73.local` → **7.4.33** (název neodpovídá!), `php82.local` → 8.2.0.
  URL pak vypadá `php56.local:8888/<projekt>/`. LocalDev per-projekt přepínač je tedy nová
  schopnost, ne kopie; migrace musí tyto hosty umět převést (viz §11 zadání).
- Nainstalované PHP: 5.4.45, 5.6.40, 7.0.33, 7.1.20, 7.1.33, 7.2.34, 7.3.33, 7.4.33,
  8.0.28, 8.1.13, 8.2.0, 8.3.0 (66–96 MB / verze). Všechny jsou **arm64 nativní** a běží
  (`php -v` ověřeno) — používá se ale jen `php-cgi` přes FastCGI wrapper, **`php-fpm`
  v MAMPU není**. OPcache: `zend_extension` je v ini zakomentovaný (u 7.4.33 aktivní).

## 3. Projekty a navržení zástupci

- 109 složek v `~/Sites/dev/`; s markerem webu (index.php / wp-config / artisan /
  config/autoload.php / composer.json) je jich ~57, zbytek jsou zálohy, worktrees, archivy.
- Generace ověřené jen čtením: `ps8` = PrestaShop 8.2.1, `kaufbauer-ps92` = PS 9.2.0,
  `dpfpraha` = WordPress 5.5.15, Laravel projekty hlásí `composer.json: php ^8.3`.
  U starého PS (`ps16`, `bezvatriko`) verze z `defines.inc.php` nejde — `_PS_VERSION_`
  se bere z prostředí; detekce generace musí ve Fázi 2 použít jiné zdroje (komentáře
  hlaviček, AppKernel, struktura `app/`).
- **Navržení zástupci pro baseline a migraci (ke schválení uživatelem):**
  `ps16` (starý PS / PHP 5.6), `kaufbauer-ps92` (moderní PS 9 / PHP 8.x),
  `4fold` (WordPress). Plus `bezvatriko` jako povinný smoke (na výchozím PHP 8.3
  vrací 500, jede až přes `php56.local` — typický důvod per-projekt verze).

## 4. Baseline MAMPu (teplá, 12. 12. 2026, 5 běhů, medián TTFB)

| Projekt (host) | HTTP kód | TTFB medián | Poznámka |
|---|---|---|---|
| ps16 (php56.local:8888) | 302 | 39 ms | přesměrování |
| bezvatriko (php56.local:8888) | 301 | 51 ms | celá homepage po follow: 964 ms, 200 |
| ps8 (localhost:8888) | 302 | 55 ms | přesměrování |
| kaufbauer-ps92 (localhost) | 301 | 67 ms | přesměrování |
| 4fold WP (localhost) | 200 | 1029 ms | první běh 1629 ms, pak ~950–1030 ms |

**Studený start MAMPU nebyl měřen** — vyžadoval by zastavení služeb, což bylo v tomto
úkolu výslovně zakázané. Doplní se v dohodnutém okně před Fází 5 (amortizovaný
porovnávací bod). Čísla výše jsou „warm\" strop, vůči kterému se LocalDev nesmí propadnout.

## 5. Výsledky spikeů (Fáze 0 / úkoly 3–7)

Metoda: lahve stažené `brew fetch` do `spikes/work/brew-cache` (nikdy `brew install`),
rozbalené mimo Cellar, závislosti přebalené přepisem `install_name_tool` na `@rpath`
+ ad-hoc podpis. Přepisovač zůstal jako `spikes/rewrite_bottle.py` (návrh pro `Scripts/`
ve Fázi 1). Potvrzené problémy bez přepisu: lahve mají v cestách `@@HOMEBREW_PREFIX@@`,
`@@HOMEBREW_CELLAR@@` nebo `@loader_path/.../opt/...` a na systémové starší knihovny
nesahají správné symboly.

### PHP — zdroj rozhodnut: lahve `shivammathur/php` (pro všechny verze)

- Testováno během: **5.6.40_20, 7.4.33_18, 8.3.37** (arm64_golden_gate = macOS 27 zde).
  Po přebalení běží `php -v` i `php-fpm -v`, velikost lahve 17,5 / 21,3 / 24,7 MB.
- Moduly: celý povinný profil §10.5 přítomen (curl, gd, mbstring, mysqli, pdo_mysql,
  zip, soap, xsl, bcmath, exif, pcntl, fileinfo). `intl` je u 7.4/8.3 sdílené `intl.so`
  (zapnout v generované `php.ini` — ověřeno načtením), u 5.6 vestavěné. OPcache všude
  jako `opcache.so` (u 5.6 se zapíná přes `zend_extension` — ověřeno).
- **mcrypt: shivam 5.6 ho nemá** (MAMP 5.6 ano). Riziko pro nejstarší PS — ověřit na
  fixture `ps16` ve Fázi 2; pokud by chyběl kriticky, bude potřeba výjimka (vlastní build).
- End-to-end spike: přepřepsaný Nginx 1.31.11 + toto PHP 5.6 FPM na `127.0.0.1:18080`
  obsloužily hello-projekt („PHP 5.6.40 intl=1 mysqli=1“), TTFB 0,9 ms; čisté ukončení
  bez sirotků (nginx quit, FPM QUIT).
- Zamítnuto jako hlavní zdroj: předkompilované „common“ buildy static-php-cli
  (8.0.30–8.5.8, arm64, cli+fpm): běží, ale v konfiguraci **chybí intl, mysqli, xsl**
  (a u 8.3 i OPcache) — pro PS/WP profil §10.5 nestačí.

### Support matrix PHP (vše nativní arm64, Rosetta nikde není potřeba)

| Verze | Zdroj lahve (arm64_golden_gate) | Stav ověření |
|---|---|---|
| 5.6.40 | shivammathur/php `php@5.6` | **běží vč. FPM + e2e s Nginxem** |
| 7.0.33 / 7.1.33 / 7.2.34 / 7.3.33 | shivam `php@7.0`…`php@7.3` | lahev existuje (sha v manifestu), běh nezkoušen |
| 7.4.33 | shivam `php@7.4` | **běží `-v`/`-m`/FPM** |
| 8.0.30 / 8.1.34 / 8.2.x | shivam `php@8.0`…`php@8.2` | lahev existuje, běh nezkoušen |
| 8.3.37 | shivam `php@8.3` | **běží `-v`/`-m`/FPM** |
| 8.4 / 8.5 | shivam `php@8.4`, `php@8.5` | lahev existuje, běh nezkoušen |
| 8.6.0 (aktuální stabilní core) | homebrew/core `php` | lahev stažena; potřeba stejný @rpath přebalovací postup (ověřit ve Fázi 1) |

Klíčová změna proti předpokladu v §6/3 zadání: **Rosetta není potřeba nikde** —
všechny verze mají arm64 lahev přímo pro toto macOS. Lahve jsou ale vázané na major
verzi macOS (zde `arm64_golden_gate`), manifest proto musí mapovat verzi OS → bottle tag
(další tag je `arm64_tahoe`).

### MariaDB — zdroj: lahve homebrew/core (oficiální macOS tarball pro 11.4 neexistuje)

- Ověřeno: `archive.mariadb.org` pro 11.4/MariaDB už macOS balíčky nenabízí (jen
  Linux/Windows/source) → jiný zdroj než Homebrew lahev pro macOS arm64 není.
- **11.4.14**: po přebalení inicializace prázdného datadiru, start na `127.0.0.1:13306`,
  `CREATE DATABASE/USER`, připojení klientem i administrátorské shutdown OK.
- **10.11.20**: stejný postup, `mariadbd --version` OK (init neopakován, stejný strom).
- **PHP 5.6 i 8.3 se přes mysqli/TCP k MariaDB 11.4 připojí** (uživatel s
  `mysql_native_password`) — obava z §10.6 se nepotvrdila pro tento způsob účtů.
- Vědomé vynechání ve spikech: plugin `ha_mroonga` (závislost groonga) — pro PS/WP/
  Laravel není potřeba; případné dovendorizování je samostatná malá položka Fáze 1.

### Nginx — zdroj: lahev homebrew/core 1.31.11 (1,6 MB), po přebalení běží

(MAMP nginx 1.19.2 je historický a nepoužitelný jako základ.) Výchozí prefixy lahve
sice míří do `/opt/homebrew/...`, ale LocalDev vždy předává vlastní `-c/-p/-g`.

### Velikosti po přebalení (ostříhané uzavření závislostí, odhad pro manifest)

- PHP 5.6: 53 knihoven / 62 MB. PHP 7.4/8.3: ~25 MB bez `intl.so` uzavření (+ICU ~30 MB)
  → reálně **50–90 MB na verzi**, sdílený pool závislostí mezi verzemi velikost drží dole.
  Neostříhaný strom (všechny stažené deps) měl 284 MB — Fáze 1 musí počítat uzavření.
- MariaDB: závislosti ~6 MB, vlastní (neostříhaný) strom ~230 MB; po odstranění
  `include/` a testů výrazně méně (spike to neřešil).

### Porty / DNS (spike úkol 6)

- MVP směr potvrzen: HTTP na vysokém portu + `Host` hlavička + `server_name` per projekt
  funguje bez rootu (ověřeno e2e spikeem). 80/443 jsou volné, ale vyžadují root.
- **8080 je na tomto stroji momentálně obsazený** (Laravel Reverb, viz audit) → výchozí
  port nesmí být natvrdo 8080. LocalDev při startu detekuje obsazení a nabídne volný
  port ze seznamu předvoleb (GUI jen výběr, §10.7).
- Privilegovaný helper pro 80/443 + `*.test`: odhad **střední složitost** (malý
  LaunchDaemon/helper přes admin autorizaci + spravovaný blok v `/etc/hosts` se zálohou).
  Rozhodnutí až Fáze 4; MVP to nepotřebuje.

## 6. Rozhodnutí §6 — potvrzeno / změněno

| # | Rozhodnutí | Stav po Fázi 0 |
|---|---|---|
| 1 Technologie | SwiftUI + `swiftc` bez Xcode, macOS 14+ | **potvrzeno** (na tomto stroji běží jen CLT, Xcode není) |
| 2 Sandbox | vypnutý | potvrzeno |
| 3 Zdroj PHP | spike rozhodne | **změněno:** primárně lahve shivammathur/php pro 5.6–8.5 a homebrew/core pro 8.6/MariaDB/Nginx; instalátor je stahuje sám z GHCR (URL+SHA256 v manifestu v repozitáři), ověřuje checksum a přepisuje na soukromý @rpath strom. Globální Homebrew není podmínkou běhu. Rosetta: **není potřeba**. Vlastní kompilace jen jako fallback (např. mcrypt). |
| 4 Rozsah PHP | 5.6 → aktuální stabilní | potvrzeno; dnes 8.6. Instalace na požádání; EOL verze mají v UI štítek |
| 5 PHP-FPM | jako aktuální uživatel, pool/verze | potvrzeno; `pm` režim rozhodne benchmark ve Fázi 1 (spike běžel na `dynamic`) |
| 6 Nginx | vlastní binárka pod aplikací | potvrzeno (core lahev 1.31.11 + přebalení) |
| 7 Porty/URL | MVP 8080/8443 | **změněno:** 8080 může být obsazený → předvolby portů + detekce volných, výběr v GUI ze seznamu. HTTPS předvolba 8443. |
| 8 DNS/hosts | MVP jedna doména + Host | potvrzeno; „hezký režim“ až Fáze 4 (viz spike) |
| 9 MariaDB | 11.4 výchozí, 10.11 izolovaná | potvrzeno věrzně; **zdroj jsou brew lahve** (oficiální macOS tarball není) |
| 10 Konfigurace projektu | centrální registr + `.php-version` | potvrzeno |
| 11 TLS | Fáze 4 | beze změny |
| 12 Web DB admin | Adminer ve Fázi 4 | beze změny |
| 13 Aktualizace | Sparkle až F5 | beze změny |
| 14 Název/ikona | pracovně LocalDev | otevřené (§17 zadání) |
| 15 Nastavení jen výběrem | — | potvrzeno; inventář níže (§8 tohoto dokumentu) |
| 16 Kontrola UX/UI | screenshoty + checklist od Fáze 3 | potvrzeno |

## 7. Runtime cesta (závazná pro Fázi 1)

1. `Scripts/` drží **manifest**: pro každou verzi URL lahve na GHCR + SHA256 + bottle tag
   podle macOS major + seznam dílcích závislostí (reálný seznam, ne odhad).
2. Instalátor (`LocalDevCore`) stahuje lahve přímo (žádné volání uživatelského `brew`),
   ověřuje SHA256 proti manifestu, rozbaluje do
   `~/Library/Application Support/LocalDev/runtimes/…`, provede @rpath přebalení
   (automatizovaná verze `spikes/rewrite_bottle.py`) a ad-hoc podpis; výsledek musí
   projít `php -v` / `mariadbd --version` / `nginx -v` smoke checkem, jinak instalace
   selže a nahlásí chybu (atomický swap vedle běžící verze, §12 zadání).
3. Závislosti PHP verzí se ukládají do **sdíleného poolu** (`runtimes/deps/…`, plochý
   seznam `@rpath` knihoven s rozlišením verzí v názvech, např. `libicudata.79.dylib`),
   aby se mezi verzemi nedublovaly. Fáze 1 musí spočítat a otestovat uzavření závislostí
   per verze (spike počítal 48–53 knihoven na verzi).
4. Změna verze runtime = nový řádek v manifestu + záznam sem (§18 zadání).

## 8. Inventář nastavení pro GUI — jen výběr, žádné psaní (§10.7)

Každé nastavení má uzavřenou množinu hodnot. **Nenalezena žádná hodnota, která by
vyžadovala textové pole** — jediná povolená výjimka zůstává vyhledávání v seznamu
projektů. Plná tabulka z §10.7 zadání platí beze změny; doplnění z auditu/spikeů:

| Nastavení | Prvek v GUI | Povolené hodnoty |
|---|---|---|
| PHP verze projektu | dropdown nainstalovaných + tlačítko „Nainstalovat…“ | 5.6, 7.0–7.4, 8.0–8.6 (dle matrix výše) |
| Framework / docroot / MariaDB instance projektu | pickery | PS/WP/Laravel/Obecný/Neznámý; kořen/`public/`; 11.4 výchozí, 10.11 izolovaná |
| Porty HTTP/HTTPS/MariaDB | dropdown předvoleb + detekované volné porty | předvolby dle stavu stroje (8080 obsazen → nabídne se další volný; nikdy se nepíše číslo) |
| FPM režim poolu | segmentovaná volba | ondemand / dynamic / static |
| OPcache | přepínač | zap/vyp per verze (generuje `zend_extension`) |
| Limity PHP/Nginxu | dropdown profilů | předvolby (např. 256M/512M/1G, upload 64M/256M/1G) |
| Extensiony | zaškrtávací seznam z reálného seznamu verze | vč. `intl` (u 7.4+) |
| sql_mode profil MariaDB | dropdown | „Kompatibilní se starými projekty“ / „Výchozí MariaDB 11.4“ |
| HTTPS, redirect, auto-start, start při přihlášení | přepínače | zap/vyp |
| Kořenové složky, umístění dat, editor/terminál, importní SQL, certifikát | systémové dialogy / picker detekovaných aplikací | výběr souboru/složky/aplikace |
| Název DB, uživatel, heslo, URL/host | jen čtení + tlačítko „Kopírovat“ | generuje aplikace |
| Režim URL | picker | s portem (`*.localdev:PORT`) / bez portu (`*.test`, až Fáze 4) |

## 9. Rizika a nálezy před Fází 1

- **mcrypt u 5.6** (viz spike) — ověřit s reálným starým PS ve Fázi 2.
- **Disk:** 83 GiB volných; MAMP databáze 52 GB. Migrace velkých projektů musí být
  po jednom, s mazáním mezikopií (dump se po importu podle volby smaže).
- **Lahve vázané na macOS major** — mimo tento stroj by instalátor potřeboval jiný
  bottle tag; v1 cílí na tento Mac (macOS 27), manifest mapování připraví.
- **Ad-hoc podpis přebalených binárek** — Gatekeeper může při prvním spuštění chtít
  potvrzení; dokumentace to popíše (jako u Lumichatu).

## 10. Stav po Fázi 0 a další krok

- Hotovo: audit stroje i MAMPU, baseline (warm), spike PHP 5.6/7.4/8.3 + e2e stack,
  spike MariaDB 11.4 (běží, vč. připojení z PHP 5.6) a 10.11 (běží `-version`),
  spike Nginx, spike portů/DNS, support matrix, inventář nastavení §10.7.
- Dočasný stav stroje po spikech: `brew tap shivammathur/php` byl přidán a zase odebrán
  (`brew untap` + `untrust`), `spikes/work/` (4,3 GB) smazán; zůstal jen
  `spikes/rewrite_bottle.py`. MAMP běží dál beze změny, žádné projekty nebyly dotčeny.
- **Další krok až po schválení uživatele: Fáze 1** — jádro bez GUI, jeden stack
  (vzorek PHP 8.3 přes shivam lahev + @rpath instalátor podle §7 výše), CLI v1,
  `build.sh`/`run_tests.sh` podle vzoru Lumichatu.
- Otevřené otázky pro uživatele (neblokující, §17 zadání + nové z auditu):
  zástupní projekty pro migraci (navrženi v §3), zda vyhovují předvolby portů
  s detekcí obsazení (§6/7 změna), konečný název/ikona před Fází 3.

---

## 11. Fáze 1 — dokončeno 12. 12. 2026 (po schválení Fáze 0)

Uživatel schválil zástupce `ps16`, `kaufbauer-ps92`, `4fold` (+ povinná kontrola
`bezvatriko`) a řešení obsazeného portu (aplikace si sama najde volný a nabídne ho).

**Vzniklo:** `LocalDevCore` (registry/discovery/config generátor/ProcessManager/
RuntimeInstaller/DatabaseManager/PortPicker, enumy hodnot pro GUI), CLI v1
(`status`, `start|stop|restart`, `site list`, `logs`, `--json` všude),
minimální GUI (stav služeb, Start/Stop/Restart, přehled projektů — už teď bez
jediného textového pole, plné obrazovky a kontrola §10.8 přijdou ve Fázi 3),
`Scripts/generate-manifest.py` + `Scripts/manifest.json` (50 lahví pinovaných
SHA256+GHCR token scope, celkem 350 MB stažení), `build.sh`, `run_tests.sh`,
`smoke.sh`, fixture projekty v `Fixtures/`.

**Ověřeno na tomto Macu:** `run_tests.sh` 33/33; `./smoke.sh` OK (fixture +
`PHP 8.3.37 … intl=1 mysqli=1 opcache=1`, MariaDB dotaz, data přežila restart,
po stopu žádné sirotky); opakovaný start stacku 3,5 s; porty HTTP **8081**
(8080 obsazen Laravel Reverb → picker správně přeskočil), MariaDB **13306**;
registrováno 61 projektů z `~/Sites/dev`, pro každý vytvořena DB+uživatel
(výchozí instance 11.4, hesla v `secrets.json` 0600). Runtime v Application
Support zabírá **761 MB** (MariaDB strom 434 MB vč. include/testů — případné
prořezání až podle potřeby disku). MAMP ani cizí projekty nedotčeny (ověřeno;
žádné `.php-version` se zatím nepíše — to je Fáze 2).

**Nálezy z realizace (doplňují §7 runtime cesty):**

- GHCR stahování: token scope se odvozuje z cesty blob URL; pro shivam PHP je
  cesta jiná než u core (`/v2/shivammathur/php/php/<major.minor>/blobs/…`,
  scope `repository:shivammathur/php/php:pull`) — manifest to nese per záznam.
- Po přebalení se musí podepsat **všechny** Mach-O soubory, nejen změněné —
  nepodepsané `opcache.so` macOS při načtení zabije (exit 137).
- Prořezávání uzavření závislostí musí sledovat i `@loader_path` závislosti
  (ICU knihovny se odkazují na sourozence), jinak zmizí např. `libicudata`.
  **libtool není build-only** — `libltdl` je runtime závislost `libodbc`; z fixu
  v generátoru manifestu.
- Cesty s mezerou („Application Support“): v nginx configu se všechny cesty
  uvádějí v uvozovkách (vč. `fastcgi_pass "unix:…"`); `mariadb-install-db`
  mezery nezvládá, proto se mu cesty předávají přes dočasné symlinky bez mezer.
- Identita PHP-FPM procesu se přes `ps` ověřuje i podle cesty ke konfiguračnímu
  souboru — FPM si přepisuje titulky procesu a cesta k binárce v nich není.
- Instalátor má rychlou cestu: když stromy projdou smoke testem, závislosti
  se znovu nestahují; po instalaci se pool stažených knihoven maže.
- `Sources/localdev/` přejmenováno na `Sources/LocalDevCLI/` — na case-insensitive
  APFS se `localdev` a `LocalDev` (GUI) kolidují.

**Další krok: Fáze 2** — všechny PHP verze vč. 5.6, per-projekt přiřazení,
shimy. **mcrypt u 5.6 ověřit na `ps16`/`bezvatriko`**; pokud by chybějící mcrypt
některý projekt zablokoval, nejdřív hlásit uživateli, teprve pak řešit náhradu.

---

## 12. Fáze 2 — dokončeno 12. 12. 2026 (mcrypt brána + multi-PHP)

### Brána mcrypt (první krok Fáze 2, podle pokynu uživatele)

- Staticky: `ps16` má v `Rijndael` OpenSSL cestu před mcrypt (funguje i bez mcrypt,
  ověřeno roundtripem). **`bezvatriko` volá `mcrypt_encrypt()` přímo, bez náhrady**
  → pod lahví PHP 5.6 prokazatelný `Fatal error: Call to undefined function
  mcrypt_encrypt()`. Podle pokynu jsme se zastavili a hlásili; uživatel zvolil
  **vlastní PHP 5.6 s mcrypt**.
- **Vlastní build** (`Scripts/build-php56-mcrypt.sh`, instaluje se přes
  `localdev php install 5.6` i automaticky při startu s projekty na 5.6):
  zdroje shivam backports 5.6.40 + configure dle jeho formule + `--with-mcrypt`;
  libmcrypt 2.5.8 se kompiluje **staticky** (žádná nová runtime závislost);
  závislosti se berou jako lahve z manifestu a jejich `@@HOMEBREW_*@@` cesty se
  přepisují na skutečný pracovní adresář (jinak by build PHP za běhu nenašel
  knihovny). Systémové knihovny (iconv, zlib, bz2, xml2, xslt, edit, krb5, sasl)
  se configure předávají přes falešný „sysroot“ prefix jen se symlinky na SDK
  stuby — jinak SDK `-L` stíní lahvové knihovny (konkrétně systémová libsqlite3
  bez `load_extension`); pro ext/sqlite3 se proto definuje
  `SQLITE_OMIT_LOAD_EXTENSION` (loadExtension nikdo z projektů nepotřebuje).
  Build nástroje na tomto stroji: do Homebrewu se doinstalovaly `autoconf`,
  `re2c`, `bison` (keg-only) — jen pro kompilaci, runtime na nich nezávisí.
- **OPcache nález:** optimalizátor OPcache vlastního buildu padá SIGBUS při
  zápisu do sdílené paměti (`zend_block_optimization`, crash report). V generované
  `php.ini` má proto PHP 5.6 trvale `opcache.optimization_level=0` (cache běží,
  jen bez optimalizačních průchodů).
- **Ověření na schválených projektech:** oběma (`ps16`, `bezvatriko`) byla vědomě
  přiřazena verze 5.6 (registr + `.php-version`). Úvodní stránky obou e-shopů
  odpověděly pod LocalDev PHP 5.6 s **HTTP 200**, v error logu žádná mcrypt chyba.
  (Pro test byla DB dočasně směrovaná na MAMP socket — projekty mají v nastavení
  údaje MAMPu; generované ini to už neobsahuje, napojení na LocalDev MariaDB je
  součástí migrace ve Fázi 4.)

### Multi-PHP a ovládání

- Manifest pokrývá **5.6, 7.0–7.4, 8.0–8.5 (shivam lahve) a 8.6 (core)**; každá
  verze nese vlastní uzavření závislostí. Instalace je na vyžádání
  (`localdev php install <verze>`, v GUI pickerem s následnou instalací);
  fyzicky nainstalovené jsou 5.6 (vlastní build, ~150 MB) a 8.3 (~160 MB).
- Pool na verzi, per-projekt přiřazení přes registr + `.php-version`,
  přepnutí = přegenerování + reload Nginxu + start poolu (ověřeno přepnutím
  fixture 8.3→5.6→8.3 bez restartu). Shimy `php`/`composer`/`php-fpm` v
  `Application Support/LocalDev/bin` (hledají `.php-version` nahoru od cwd);
  `localdev exec <projekt> -- …` a `localdev env <projekt>` pro agenty;
  Composer **2.2.25 LTS** (funguje na 5.6 i 8.3) jako nástroj aplikace.
- Doporučení verze (`VersionAdvisor`): konkrétní PS verze → composer constraint
  → PS 1.6 heuristika → WP odhad; výsledek je v `site list --json` jako nabídka
  s důvodem, nikdy se nenastavuje samo.
- GUI: PHP verze projektu je dropdown všech podporovaných verzí (chybějící se
  po výběru nainstaluje) — dál jen výběr, žádné psaní.

**Ověření:** `run_tests.sh` 55/55; `smoke.sh` (Fáze 1) OK; nový `smoke-phase2.sh`
OK (současný běh 5.6+8.3 s odlišnými `phpversion()`, shim v projektové složce,
exec+composer pod oběma verzemi, přepnutí bez restartu, po stopu bez sirotků).
Stack i aplikace po dokončení běží (HTTP 8081, MariaDB 13306).

**Další krok: Fáze 3** — plné GUI obrazovky (detail projektu, nastavení jen
výběrem) + povinná kontrola UX/UI podle §10.8 od prvního prototypu.

---

## 13. Přejmenování LocalDev → LocalNest — hotovo 12. 12. 2026

Podle `PREJMENOVANI-NA-LOCALNEST.md`. Od tohoto data aplikace běží pod názvem
**LocalNest** (bundle `LocalNest.app`, bundle ID `dev.localnest.app`, CLI
`localnest`, moduly `LocalNestCore/LocalNest/LocalNestCLI`, datová složka
`Application Support/LocalNest`, URL projektů `*.localnest`, nové DB
`localnest_<slug>`, env `LOCALNEST_*`). Složka repozitáře
`~/Sites/dev/localdev/` zůstává beze změny. Doména `localnest.dev` se
nekupovala (jen rezerva pro web/aktualizace).

**Migrace dat (ověřeno naostro):** starý stack zastaven → nová aplikace při
prvním startu **přesunula** `Application Support/LocalDev` na `LocalNest`
(zápis v `migration.log`) a migrovala hosty všech 62 projektů
`*.localdev → *.localnest`. Jména existujících databází (`localdev_*`) i účty
zůstaly beze změny — nové projekty už dostávají `localnest_*`. Po migraci:
PHP 5.6 (vlastní build s mcrypt) i 8.3 běží z nové složky, připojení přes ně
k MariaDB (TCP, původní účty) ověřeno, `hello-php.localnest` vrací PHP 8.3.37,
přepnutí verze bez restartu funguje dál (smoke-phase2).

**Zpětná kompatibilita:** `build/localdev` i `bin/localdev` v datové složce jsou
aliasy na `localnest` (stejné argumenty i návratové kódy; odstranění aliasu je
Fáze 5). Shimy čtou přednostně `LOCALNEST_PHP_VERSION`, jinak staré
`LOCALDEV_PHP_VERSION` (otevřené terminály), pak `.php-version`. Manifest a
cesty k datům přijímají i staré `LOCALDEV_*` proměnné prostředí. V projektech
se zatím žádný adresář `.localdev/` nevyskytuje; případnou nabídku jeho
přesunu na `.localnest/` řeší až GUI ve Fázi 3 (tlačítkem, ne tiše).

**Git:** přejmenování je samostatný commit před Fází 3. Historické záznamy
výše se nepřepisují. `ZADANI.md` má názvy aktualizované (kromě cesty
repozitáře `~/Sites/dev/localdev/`, která zůstává).

**Poznámka k UX kontrole:** screenshoty v tomto prostředí nejdou pořídit
(screencapture nemá oprávnění k nahrávání obrazovky v agentí session) —
ověření okna proto proběhlo přes běžící proces a bundle metadata. Pro
§10.8 kontrolu ve Fázi 3 bude potřeba oprávnění uživatele, nebo screenshoty
pořídí uživatel.

**Další krok až po schválení uživatele: Fáze 3.**

---

## 14. Fáze 3 — GUI hotové v kódu, vizuální kontrola čeká na oprávnění (12. 12. 2026)

Po schválení přejmenování vzniklo plné GUI (SwiftUI, vzor Lumichat, bez
`@State` maker, české texty):

- **Hlavní okno:** záhlaví se skutečným stavem služeb (periodická kontrola podle
  PID/identity procesu, ne „předstíraný“ stav), Start/Stop/Restart, seznam
  projektů (62) s vyhledáváním (jediné povolené textové pole v aplikaci),
  PHP verze jako dropdown přímo v řádku, framework a stav DB (připravena/chybí
  podle skutečného dotazu do MariaDB).
- **Detail projektu:** PHP verze, framework a docroot pickery (docroot kandidáti
  + výběr jiné složky dialogem), DB údaje jen pro čtení s kopírováním (heslo
  zakryté, tlačítko Zobrazit), instance picker (izolovaná 10.11 zatím disabled —
  přijde ve Fázi 4), logy s živým náhledem (2 s), otevírání složky a výběr
  editoru/terminálu z detekovaných aplikací v `/Applications`.
- **Nastavení:** kořenové složky (dialog „Přidat složku…“ + Odebrat), porty
  HTTP/MariaDB (dropdown předvoleb + detekované volné; změna MariaDB portu
  restartuje instanci), start při přihlášení (SMAppService; plně funkční pro
  aplikaci v `/Applications`), auto-start služeb přepínačem, režim FPM poolů,
  limity PHP (paměť/upload/čas — dropdowny předvoleb), správa PHP verzí
  (instalovat/odebrat včetně velikosti a potvrzovacího dialogu), zaškrtávací
  seznam sdílených rozšíření per verze, umístění dat (standardní/jiná složka
  dialogem; přesun dat proběhne při restartu aplikace).
- **Menu bar:** skutečný stav služeb + Start/Stop/Restart, otevření okna a nastavení.

Kódové ověření: `run_tests.sh` 60/60 (nové testy: legacy settings.json, limity
v php.ini, migrace hostů), oba smoke testy zelené, `grep TextField` v GUI =
pouze vyhledávání projektů (pravidlo §10.7 drženo i v detailu a nastavení).

**Oprava k §12 (pdo_mysql):** u vlastního buildu PHP 5.6 se při Fázi 3 zjistilo,
že chybí `pdo_mysql` (v build skriptu chyběl flag `--with-pdo-mysql=mysqlnd`).
Skript opraven, PHP 5.6 přebuilděno a smokeTest nyní pro 5.6 hlídá kromě mcrypt
i pdo_mysql. `ps16`/`bezvatriko` přes pdo_mysql nešly (používají mysqli), proto
to při jejich ověření nebylo vidět — profil §10.5 ale pdo_mysql vyžaduje.

**Vizuální kontrola dokončena integrovaným ověřovacím režimem** (na pokyn
uživatele bez pomocné aplikace a bez Přístupnosti): po udělení Screen Recording
pro iTerm (session agenta) nejprve nešlo automatizovat kliky/klávesy —
pomocný nástroj Uiprobe (založený jen pro tento účel) byl na pokyn uživatele
zrušen. Místo něj má aplikace vestavěný režim `LOCALNEST_VERIFY=1`, který sám
nastaví okna/stavy/vzhled, pořídí snímky vlastních oken a zapíše
`docs/ux-checks/verification-report.json` (21/24; zbývající FAIL jsou limitace
prostředí: prázdné zachycení okna Nastavení → použité vykreslení jeho sekcí,
a nedoručitelný syntetický Tab bez Accessibility důvěry). Nález z kontroly:
hlavička detailu končila pod toolbarou — opraveno pevnou hlavičkou s horním
odsazením. Rozpis v `docs/UX-KONTROLA.md`.

**Úpravy Fáze 3 před schválením (12. 12. 2026):** uživatel zatím Fázi 3
neschválil a požádal o (1) viditelné tlačítko „Přidat projekt“ v hlavním okně
(dialog + drag&drop složky na okno + návod v prázdném seznamu; registrace
okamžitě v registru i seznamu, DB vznikne podle nové předpony `localnest_`),
(2) modernější vzhled (dvouřadá hlavička, karty řádků i sekcí detailu, velké
akce „Otevřít web / Otevřít složku / Zobrazit logy“, tyrkysová brand barva,
zaoblené rohy v obou režimech) a (3) ikonu aplikace (hnízdo s vejci,
`Resources/AppIcon-1024.png` + `AppIcon.icns`, generátor
`Scripts/make-icon.swift`). Ověření znovu přes integrovaný režim
(21/24; limitace viz výše). **Fáze 3 schválena uživatelem 12. 12. 2026**
(včetně dodatečných Laravel vývojových procesů — sekce v detailu + CLI
`dev start|stop|status`, commit `0f7d0d1`).

---

## 15. Fáze 4 — migrace z MAMP, pravidla frameworků, HTTPS, hosts (12. 12. 2026)

Pokračování bez dalšího schvalování dle pokynu uživatele; ověření na
schválených projektech ps16, bezvatriko, kaufbauer-ps92 a 4fold. MAMP se
po celou dobu nezastavil; projekty se měnily jen přes aplikaci/CLI
(přepínače HTTPS u 4fold při testu, poté zpět vypnuty) — konfigurační
soubory projektů zůstaly beze změny.

**Inventář a migrace (`Migration.swift`):** zdrojové DB údaje se čtou
parsováním konfigu projektu — PS 1.6 `config/settings.inc.php` (`_DB_*`),
PS 1.7+ `app/config/parameters.php`/`parameters.yml` (`database_*`),
WordPress `wp-config.php` (`DB_*`), Laravel `.env` (`DB_*` vč. portu).
Export = MAMP `mysqldump` přes jeho socket (`--single-transaction --quick`,
heslo z konfigu projektu přes `MYSQL_PWD`), dump do datové složky aplikace.
Import = klient MariaDB LocalNest přes socket do **registrové** databáze
projektu (`localdev_<slug>` z éry registru; nové projekty `localnest_*`),
podporuje i `.gz`. Aplikace konfigurační soubory projektů **needituje**
(dle zadání §9) — průvodce v detailu ukáže, co po importu zkontrolovat;
postup je v `docs/MIGRATION-Z-MAMP.md`. GUI: tlačítko „Migrace z MAMP…“
v hlavním okně (průvodce se zaškrtávátky, stav dumpu/tabulek) + sekce
v detailu projektu (export/import dialogem). CLI: `migrate inventory|export|import`,
`db info`, `site set-https[-redirect]`, `hosts status|install|remove`.

**Pravidla frameworků (`ConfigGenerator`):** zákaz PHP v upload cestách
(WP `wp-content/uploads`, PS `img|upload`, PS 1.7+ navíc `var/cache`) je
umístěný **před** obecným `location ~ \.php$` — nginx u regex lokací bere
první shodu, takže pořadí je funkční podmínka (ověřeno živě: 404).
Generace PrestaShopu se odvozuje z `src/Core/Version.php` / `app/AppKernel.php`.
Dále: dotfiles (`.git/.svn/.env`) 404, statika `expires 1h`, globální gzip,
volitelný projektový include `.localnest/nginx.conf`, limity 256 MB sladěné
v Nginx i PHP profilu (stock z předchozích fází).

**HTTPS:** per-projekt přepínače v registru (`httpsEnabled`, `httpsRedirect`;
legacy registr bez polí se načte s výchozími hodnotami). Certifikát je
**vlastní self-signed přes OpenSSL** (vygenerován při prvním zapnutí do
`certs/<id>.crt/.key`, SAN = host projektu + localhost + 127.0.0.1), protože
`mkcert` na tomto Macu není nainstalovaný (ověřeno `which mkcert`).
Port HTTPS se volí v Nastavení pickerem předvoleb (výchozí 8443).
Ověřeno živě na 4fold: 301 HTTP→HTTPS, `curl --cacert` proti certifikátu OK
(odpověď PHP-FPM; WP vrací svoji DB-error stránku, protože `wp-config.php`
stále míří na MAMP — viz sladění níže), poté HTTPS zase vypnuto.

**Hosts:** spravovaný blok `# --- LocalNest ---` v `/etc/hosts` se generuje
z registru (jen řádky aplikace, cizí obsah se zachovává, blok se při opakování
nahradí — unit testy). Zápis probíhá přes systémový admin prompt
(`osascript … with administrator privileges`) z GUI i CLI, vždy po záloze
`/etc/hosts` do datové složky (`migration/hosts-backup-<čas>`).
Na tomto Macu blok zatím **není zapsaný** — obsah ověřen v testech
i verifikačním režimu; samotný zápis vyžaduje kliknutí uživatele
(Nastavení → Domény (hosts)).

**Živé ověření migrace (12. 12. 2026):** export+import na všech čtyřech
schválených projektech, počty tabulek zdroj = cíl (ps16 285, bezvatriko 624,
kaufbauer-ps92 470, 4fold 36) a kontrolní součty řádků (produkty/příspěvky)
identické. Framework zákazy živě 404 (`/wp-content/uploads/*.php`, PS
`/img/*.php`, `/var/cache/*.php`, `.env`). Testy 82/82, oba smoke testy
zelené, integrovaná vizuální kontrola 30/34 (zbylé FAIL = limitace prostředí
u okna Nastavení/snippetu a syntetického Tabu, viz `docs/UX-KONTROLA.md`).

**Zbývá vědomě na uživateli (mimo aplikaci, dle zadání):** po importu sladit
DB údaje v konfiguracích projektů na cílové hodnoty LocalNest (postup
a hodnoty v `docs/MIGRATION-Z-MAMP.md`); teprve potom se weby připojí na
naimportované databáze místo MAMP. Izolovaná MariaDB 10.11 na projekt
zůstává odložená (picker v detailu je disabled) — není podmínkou Fáze 4.

**Fáze 4 schválena uživatelem 12. 12. 2026; pokračování Fází 5.**

---

## 16. Fáze 5 — doctor, výkon, release, docs, odinstalace, závěrečná kontrola (12. 12. 2026)

**Doctor (`Doctor.swift`, CLI `localnest doctor`, GUI Nastavení → Diagnostika):**
12 kontrol — porty HTTP/HTTPS/MariaDB (volný, nebo drží naše služba; jinak
chyba s odkazem na picker v Nastavení), stav služeb, ping MariaDB, povinné
extensiony profilu per verze z `php -m` (s vygenerovanou `php.ini` verze),
soubory `.php-version` vůči registru, existence docrootů, zastaralé PID
soubory, certifikáty zapnutých HTTPS projektů, velikosti runtime/dat
a volné místo, hosts blok. Opravy tlačítky: Start služeb, doplnění
`.php-version` (standardní app chování §8), generování certifikátů.
Živý běh 12. 12. 2026: **11 OK, 1 varování** — 41 projektů nemá
`.php-version` (nikdy jim nebyla verze přiřazena přes aplikaci). Opravu
jsem **nekliknul** — hromadný zápis do cizích projektů jen na vědomou akci
uživatele v GUI. Exit kód CLI doctoru je 1 při chybách, jinak 0.

**Výkon (měřeno, viz `docs/VYKON.md`):** studený start stacku 3,5 s
(cíl < 10 s), hello-php TTFB medián 0,6 ms (cíl < 20 ms), přepnutí verze
~1 s, idle CPU 0,0 %, import 353 MB dumpu ~44 s. Do Nginx přibyly
`sendfile`/`tcp_nopush` (Fáze 5), FPM zůstává `dynamic` dle spike Fáze 0.
**Poctivě:** plné TTFB srovnání zástupných projektů s MAMP baseline
(Fáze 0: bezvatriko celá homepage 964 ms, 4fold ~1029 ms) zatím není
jablko-vs-jablko — projekty přes LocalNest do sladění DB configu vrací
DB-chybové odpovědi (~1 ms). Sladění je ruční krok uživatele
(`MIGRATION-Z-MAMP.md`); projekty se bez schválení uživatele nemění,
takže srovnání plných stránek patří až po něm. Stackové metriky cíle
zadání (§12) splňují hluboko.

**Release:** vytvořen `publish-release.sh` (vzor Lumichat): testy → bump
verze v `Info.plist` → build → zip `build/releases/LocalNest-<verze>.zip`
(appka + CLI) → GitHub release přes `gh`, pokud je k dispozici remote
(v tomto repou remote není, takže ostrý běh bez něj zip jen připraví).
Ověřeno `--dry-run`: zip 2,6 MB vznikl, nic se nepublikuje ani nebumpuje.
**Sparkle a notarizace odloženy** — jsou podmíněné rozhodnutím uživatele
(§17/5 zadání, případný placený Developer Program agent nezakládá);
skript appcast záměrně netvoří.

**Odinstalace runtime dat:** engine `uninstallRuntimeData()` zastaví služby
i vývojové procesy a smaže jen `runtimes/` (stažené binárky, ~0,75 GB).
Projekty, registr, databáze, nastavení a certifikáty zůstávají; runtime se
stáhne znovu při startu. GUI: Nastavení → Odinstalace s inline potvrzením.
CLI: `localnest uninstall-data --yes` (bez `--yes` odmítne). Ověřeno unit
testem na dočasném enginu. Po aplikaci zůstávají `.php-version` v projektech
a případný hosts blok (odebratelný v Nastavení).

**Dokumentace:** nové `docs/CLI.md` (kompletní kontrakt vč. JSON schémat
a exit kódů), `docs/TROUBLESHOOTING.md`, `docs/ARCHITECTURE.md`,
`docs/VYKON.md`; navazuje na `MIGRATION-Z-MAMP.md` z Fáze 4.

**Velikost na disku (12. 12. 2026):** datová složka aplikace celkem ~14 GB —
data MariaDB 9,3 GB (vč. naimportovaných databází 4 schválených projektů),
migrační dumpy 4,2 GB (z toho bezvatriko 3,8 GB; po sladění configů lze
smazat), stažené runtime binárky 756 MB, logy/configy zbytek (~0,2 GB).
Samotná appka má 4,9 MB, CLI ~1 MB. Volných 61,7 GB.

**Akceptační checklist (§16 zadání) — poctivý stav:**
- Čerstvý start z GUI i CLI bez terminálu: ano (mnohonásobně ověřeno).
  Homepage zástupných projektů přes LocalNest běží; **admin/login až po
  sladění DB configu** (ruční krok uživatele, viz výše) — tohle je jediná
  vědomě neuzavřená položka a je to rozhodnutí zadání (app configy projektů
  needituje), ne technická neschopnost stacku.
- 5.6 + 8.x současně, přepnutí bez restartu: ano (smoke testy + živě).
- Shim i `exec` se správnou verzí: ano. MariaDB import vč. velkého dumpu,
  připojení 5.6 i 8.x, restart zachová data, žádní sirotci: ano (smoke).
- Agent scénář jen terminálem: ano, zdokumentováno v `docs/CLI.md`.
- Výkon: stackové metriky ano; plné TTFB projektů po sladění DB configu.
- Migrace vedle MAMPU podle dokumentu: ano (Fáze 4, 4 projekty);
  rollback = MAMP configy nedotčeny + stop/start smoke testy.
- Nastavení jen výběrem (§10.7): ano — vč. doctoru a odinstalace
  (potvrzení tlačítky, žádné pole).
- UX/UI kontrola: ano — závěrečný průchod v `docs/UX-KONTROLA.md`,
  screenshoty odpovídají buildu z 12. 12. 2026 (31/35; FAIL = limitace
  prostředí popsané u Fáze 3).
- Testy: `run_tests.sh` 90/90, `smoke.sh` + `smoke-phase2.sh` zelené.

**Odložené vědomě:** Adminer (`/dbadmin`, §17/4 — volitelné, není podmínkou
hotovo kritérií; přidání vyžaduje stažený soubor s checksumem do manifestu),
izolovaná MariaDB 10.11 na projekt, Sparkle/notarizace (rozhodnutí uživatele),
plné TTFB srovnání projektů (po sladění DB configů uživatelem).

**Fáze 5 hotová dle zadání; žádné další fáze už nejsou.**

---

## 17. Redesign (po zadání) — varianta A „Světlá klidná“ + nová ikona (12. 12. 2026)

Na žádost uživatele vznikly tři odlišné návrhy vzhledu (hlavní okno,
detail, nastavení, ikona) uložené v `docs/design-variants/`:
A Světlá klidná (nativní světlé skupiny), B Tmavá profesionální
(grafitový nástrojový styl), C Brandová výrazná (gradientní hlavička).
Uživatel vybral **variantu A**; nasazena jen ve GUI vrstvě
(`MainView`, `ProjectDetailView`, `SettingsView`, `MigrationWizardView`) —
žádná změna funkčnosti, bindingů, jádra, CLI ani testů (90/90,
smoke testy zelené). Všechny ovládací prvky a pravidla „jen výběr“
zůstávají; vzhled používá adaptivní systémové barvy (v tmavém režimu
přirozeně tmavne, návrh A je světlá podoba).

Ikona aplikace regenerována ve stylu A (`Scripts/make-icon.swift` +
`iconutil`): světlé mátové pozadí, tmavě tyrkysové hnízdo, bílá vejce;
`.icns` obsahuje 16–1024 px (vč. retina 2×) pro Dock, Finder i okno.
Pozor (nález 12. 12. 2026): velikosti zmenšené přes `sips` ztratily
pozadí — proto ikona v Docku chyběla; správná cesta je zmenšení přes
PIL + ověření pixelů po extrakci z `.icns`, pak `lsregister` a restart
Docku. Záznam kontroly a nové snímky: `docs/UX-KONTROLA.md`.
Na zpětnou vazbu uživatele (13. 12. 2026) prošel vzhled ještě moderním
doladěním v rámci varianty A: kulatá ikonková tlačítka služeb
(play/stop/restart/refresh s tooltipy), barevné štítky frameworků
v seznamu projektů a kruhový prázdný stav detailu — pouze vzhled,
stejné akce a disabled stavy. Vzápětí uživatel zvolil z nových návrhů
(`docs/design-variants-2/`) **variantu D „Teplá světlá“ s indigo
paletou**: jednotná nástrojová lišta (hledání přesunuto do lišty,
v úzkém okně se skládá do dvou řádků přes ViewThatFits), detail
dvousloupcově v širokém okně, **tlačítko Migrace z MAMP odstraněno
z hlavního okna a přesunuto do Nastavení** (sekce Migrace z MAMP
otvírá stejného průvodce). Následná kontrola HTTPS v ověření selhává
kvůli portu 8081 obsazenému uživatelovým Laravel dev serverem, který
při startu LocalNest Nginx zastavil — nejedná se o regresi kódu.
Na žádost uživatele byl 13. 12. 2026 otestován projekt bezvatriko
v běhu: jeho DB nastavení (se zálohou mimo projekt) míří na
naimportovanou databázi LocalNest; PHP 5.6 vrací kanonické 301
a DB dotaz vrací 39 482 produktů. Akcent varianty D byl mezitím
ztlumen (tlumené indigo) a zvýraznění vybraného řádku i barvy
stavových ikon v seznamu doladěny na základě snímku uživatele.
Na další zpětnou vazbu byl sidebar předělán do kompaktní
minimalistické podoby (vybraný řádek tmavý s bílým textem, hledání
nad seznamem, systémová titulková lišta průhledná bez duplicit),
scrollování zrychleno (Menu místo popupů v řádcích, cache plánu
vývojových procesů, dávkový `ps`) a nasazeny adresy bez portu:
zapsaný blok v `/etc/hosts` + privilegovaná instance Nginx na
80/443 se stejnými vygenerovanými bloky (`PrettyUrls.swift`,
workeři běží jako aktuální uživatel). Aplikace se instaluje do
`/Applications`; `build.sh` nově kopíruje CLI do balíčku před
podpisem. Projekt bezvatriko byl v Chrome (MCP) otestován na
adrese bez portu — skutečná homepage obchodu, bez DB chyby.
Aktualizace aplikace jsou od 13. 12. 2026 řešené **Sparkle feedem
na GitHubu** (repo `folpy/localnest`, stejně jako Lumichat):
`publish-release.sh` bumpne verzi, sestaví, zabalí zip, vygeneruje
podepsaný `appcast.xml` (EdDSA klíč v Keychainu, účet
`dev.localnest.app`), vytvoří GitHub release a pushne appcast.
První release **v0.1.1** je publikovaný a feed živý; aplikace má
v menu „Zkontrolovat aktualizace…“ a automatickou kontrolu zapnutou.
Instalace do `/Applications` (podpis opraven pořadím kopírování
CLI/frameworku před codesignem). Výběr verze PHP v seznamu je
vlastní pilulka s popoverem (světlý seznam verzí s tmavým textem,
aktuální verze vždy viditelná v řádku) a titulková lišta okna je
standardní bez duplicitního názvu a tlačítka panelu.
