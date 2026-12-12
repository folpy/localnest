# LocalNest — kompletní zadání pro další agenty

> **Účel dokumentu:** Jedno zadání, podle kterého navazující agenti samostatně navrhnou, postaví a otestují novou nativní macOS aplikaci **LocalNest** — lehkou náhradu MAMP/MAMP PRO na tomto Macu.
>
> **Umístění projektu:** `~/Sites/dev/localdev/` (v době vzniku zadání prázdná složka)
> **Vzor:** aplikace Lumichat v `~/Sites/dev/lumichat/` — stejné principy stavby (SwiftUI bez Xcode přes `swiftc`, jádro oddělené od GUI, testy před commitem, české texty/komentáře), ale jinak úplně nový projekt.
> **Jazyk UI a dokumentace:** čeština (vzorově `README.cs.md`).
> **Stav:** návrh k realizaci. Fáze 0 (audit + ověřovací „spiky“) musí předcházet psaní hlavní aplikace.

---

## 1. Zadání jednou větou

Postav rychlou, nativní macOS aplikaci, která jedním kliknutím (a stejně dobře z terminálu / pro AI agenty) spustí **Nginx + MariaDB + libovolné další PHP z řady 5.6 → nejnovější**, kde **každý projekt ve `~/Sites/dev/` může mít vlastní PHP verzi**, a která plynule nahradí MAMP bez ztráty dat a bez změn v projektech.

Proč: MAMP je na tomto stroji pomalý a zasekává se. Nová aplikace má být malá, předvídatelná a ovladatelná i bez klikání (agenti).

---

## 2. Co už víme o prostředí (ověřit ve Fázi 0, nebrat slepě)

- Kořen projektů je `~/Sites/dev/` — desítky až přes sto složek. Jsou mezi nimi např. PrestaShop projekty různých generací (cca PS 1.6 / 1.7 / 8 / 9), WordPress, Laravel i čisté PHP projekty, plus zálohy, worktrees a testovací složky, které **nejsou** spustitelné weby.
- Aplikace Lumichat (`~/Sites/dev/lumichat/`) běží na macOS 14+, Apple Silicon, staví se `swiftc` bez Xcode. LocalNest má stejné základy převzít (viz §18).
- Stávající běhové prostředí projektů je MAMP. Projekty samy jsou v pořádku — aplikace je má jen začít obsluhovat.
- **První úkol Fáze 0 je skutečný audit tohoto Macu:** architektura (`uname -m` — arm64 vs. Intel), verze macOS (`sw_vers`), volné místo na disku, zda je nainstalovaný Homebrew a co v něm je, jakou verzi PHP/MariaDB/Nginxu aktuálně používá MAMP a kde má data (porty, socket, datové složky). Výstup auditu jde do `DECISIONS.md` (viz §19). Žádné rozhodnutí níže nesmí být založeno na domněnkách, když jde ověřit příkazem.

---

## 3. Cíle a ne-cíle

### Cíle (musí platit)

1. **Nahradit MAMP 1:1 v denní praxi:** aplikace, Nginx, PHP, MariaDB, lokální weby, databáze, logy.
2. **PHP 5.6 až po nejnovější stabilní** (v době psaní 8.4, později 8.5…), všechny verze instalovatelné vedle sebe, každá použitelná v jiném projektu **současně**.
3. **Každý projekt má vlastní PHP verzi** nastavenou v aplikaci; změna verze je otázka sekund a nevyžaduje restart celého prostředí ani úpravu projektu.
4. **Rychlost:** start služeb v řádech sekund, nulová zátěž CPU v klidu, odezva webu stejná nebo lepší než u MAMP na stejném projektu (měříme, nepláčeme — viz §12).
5. **Ovládání pro agenty:** plnohodnotný CLI nástroj vedle GUI. Agent, který neumí klikat, musí umět: zjistit stav strojově (`--json`), spustit/zastavit služby, zjistit URL a přihlašovací údaje k DB projektu, spustit správné `php`/`composer` pro daný projekt a přečíst logy. Bez interaktivních dotazů v `--json` režimu.
6. **Migrace bez ztráty dat:** databáze a weby z MAMP převeditelné jedním průvodcem a dokumentem; po dobu migrace může MAMP i LocalNest běžet vedle sebe (jiné porty).
7. **Žádný zásah do projektů ve velkém:** hromadně se needitují stovky složek. Konfiguraci projektu drží primárně aplikace; projekt dostane nejvýš drobný soubor (`.php-version`), a to až při jeho prvním přiřazení.
8. **Veškeré nastavení v GUI pouze výběrem z možností (selecty, pickery, přepínače, zaškrtávátka, dialogy pro výběr souboru/složky/aplikace) — nikdy psaním.** Uživatel v aplikaci nic nevyplňuje do textových polí (výjimky viz §10.7). To platí pro PHP verzi, framework, docroot, databázové údaje, porty, HTTPS, limity, extensiony i všechna globální nastavení. Důvod: nelze zadat neplatnou hodnotu, odpadá kontrola pravopisu/formátu, aplikace vždy nabízí jen hodnoty, které umí použít.
9. **Kontrolovaná UX/UI:** aplikace musí být vizuálně a ovládáním zkontrolována na skutečných obrazovkách (screenshoty, viz §10.8) předtím, než se příslušná fáze prohlásí za hotovou. „Na mé obrazovce to vypadá dobře“ bez důkazu nestačí.

### Ne-cíle (vědomě mimo rozsah v1)

- Docker/Kontejnery, virtuální stroje, Linux. Cíl je nátorativní běh přímo na macOS.
- Produkční hosting, vzdálené servery, FTP/SFTP klient, zálohovací systém (jen export/import DB).
- Apache. Pouze Nginx (rychlejší a generovaný config je čitelnější než `.htaccess`). `.htaccess` v projektech se **neprovádí** — jejich význam převádí vestavěná pravidla pro jednotlivé frameworky (§10.4) a dokumentace migrace.
- Ruční editace konfiguračních souborů jako hlavní cesta nastavení. GUI generuje a ověřuje vše samo; ruční soubory typu `.localnest/nginx.conf` jsou jen pokročilý únikový mechanismus mimo GUI, ne součást běžného nastavení.
- Textová pole v nastavení GUI (viz cíl 8 a §10.7). CLI příkazy pro agenty tím nejsou dotčeny — pravidlo „jen výběr“ platí pro grafické rozhraní, ne pro terminál.
- Vlastní editor kódu — aplikace jen otevírá projekt v externím editoru/terminálu.
- Notarizace v App Storu. Distribuce jako Lumichat (vlastní release + Sparkle později), Gatekeeper řeší dokumentace („otevřít i přes varování“).

---

## 4. Jak má výsledek vypadat z pohledu uživatele (scénáře)

1. Uživatel otevře LocalNest, vidí seznam projektů z `~/Sites/dev/` (název, URL, PHP verze, stav DB). Klikne **Start**. Do pár sekund běží Nginx, MariaDB a PHP-FPM pooly verzí, které projekty používají. Kliknutím na řádek projektu otevře jeho web.
2. U starého projektu (např. PS 1.6) má v tabulce PHP **5.6**, u nového **8.3**. Weby běží oba najednou. Změna verze v dropdownu okamžitě přesměruje projekt na jiný FPM socket — bez restartu Apache/Nginxu jako celku (jen reload configu).
3. Terminál: v libovolné složce projektu `php -v` ukáže verzi přiřazenou tomu projektu (shim, §10.3) a `composer install` poběží na správném PHP. Agent takhle pracuje, aniž by musel cokoli nastavovat.
4. Databáze: každý projekt má svou databázi a svého uživatele na výchozí instanci MariaDB. Uživatel/agent získá jedním příkazem/příkazem „Zkopírovat údaje DB“ host, port, socket, databázi, uživatele a heslo.
5. Když se něco pokazí, u projektu je tlačítko **Logy** a příkaz `localnest doctor`, který strojově i lidsky řekne, co je špatně (obsazený port, chybějící extension, nenastartovaná služba…).
6. **Nastavení bez jediné napsané věty:** nový projekt přidá uživatel tlačítkem „Přidat složku…“ (systémový dialog), PHP verzi, framework i databázovou instanci zvolí z dropdownu, HTTPS zapne přepínačem, port zvolí ze seznamu předvoleb — v celé aplikaci není žádné nastavení, do kterého by musel něco psát (obrazovka 6 viz §10.7).
7. **Zkontrolovaná použitelnost:** každá obrazovka projde vizuální kontrolou (§10.8) — rozumná velikost okna, světlý i tmavý režim, chybové i prázdné stavy, ovládání z klávesnice; výsledek kontroly je zaznamenaný, ne jen „ověřeno okem“.

---

## 5. Navržená architektura

```
┌─────────────────────────────────────────────────────────────┐
│ LocalNest.app  (SwiftUI, menu-bar app + hlavní okno)         │
│  LocalNestCore (knihovna bez GUI — testovatelná)             │
│  ProjectDiscovery · ConfigGenerator · ProcessManager ·      │
│  RuntimeInstaller · DatabaseManager · Doctor · ShimWriter   │
└──────────────┬──────────────────────────────────────────────┘
               │ spouští / hlídá procesy (PID soubory, logy)
   ┌───────────┼───────────────┬──────────────────┐
   ▼           ▼               ▼                  ▼
 Nginx      php-fpm        mariadbd          localnest (CLI)
 (1×)       (pool/verze)   (výchozí 1×,       + php/composer
                             volitelně více)   shimy pro agenty

Runtime (stahované binárky, NE v repozitáři projektu):
~/Library/Application Support/LocalNest/
  runtimes/php/<verze>/…        mariadb/<verze>/…
  nginx/…                       bin/  (localnest, php-shim, composer-shim)
  run/   (PID, sockety, configy)  logs/<projekt>.{access,error}.log
  mariadb-data/<instance>/…     certs/…
V repozitáři projektu (~/Sites/dev/localdev/) žije jen zdrojový kód,
skripty, šablony configů a dokumentace. Žádné běhové binárky do gitu.
```

- **Jedna instance Nginx** obsluhuje všechny projekty. Konfigurace se generuje z registru projektů do `run/nginx.conf` (+ jeden `include` soubor na projekt). Změna → validace `nginx -t` → `nginx -s reload`; při chybě se ponechá starý platný config a uživatel vidí chybu (nikdy nespadnout do nefunkčního stavu).
- **PHP-FPM pool na každou nainstalovanou verzi**, ne na projekt (rychlé, málo procesů). Projekt se na pool napojí jen volbou verze. Izolaci „jeden projekt = jeden pool“ řeší až pozdější nastavení pro zvlášť náročné případy (volitelné ve Fázi 4, není podmínka v1).
- **MariaDB:** výchozí jedna sdílená instance (doporučeno 11.4 LTS, viz §6), každému projektu automaticky databáze + uživatel. **Izolovaná instance na projekt** (vlastní port, vlastní datová složka) jako úniková možnost pro projekty s nekompatibilními požadavky (stará Maria verze, jiný `sql_mode`).
- **Sledování změn** složek projektů přes FSEvents (Swift), debounce ~500 ms, překreslení configu jen při reálné změně (hash).
- **GUI vrstva (SwiftUI) je klientem jádra:** obsahuje jen zobrazení a ovládací prvky; všechna nastavení mění výhradně stav v `LocalNestCore` přes jasné akce (vybraná hodnota ze selectu), nikdy neparsuje volný text od uživatele. Viz pravidla ovládání §10.7 a kontroly §10.8.

---

## 6. Klíčová rozhodnutí — výchozí volby a fallbacky

Každé rozhodnutí níže má **doporučený výchozí směr**, aby agenti nemuseli čekat. Fáze 0 výchozí volbu buď potvrdí, nebo vědomě změní a zdůvodní v `DECISIONS.md`.

| # | Rozhodnutí | Výchozí volba (v1) | Fallback / poznámka |
|---|---|---|---|
| 1 | Technologie aplikace | SwiftUI, macOS 14+, Apple Silicon; **žádné těžké závislosti třetích stran**; build přes `swiftc` jako Lumichat (`build.sh`), `Package.swift` pro Xcode. Žádný Electron. | — |
| 2 | Sandbox aplikace | **Vypnutý** (přístup do `~/Sites/dev`, spouštění cizích binárek, sockety). Zdokumentovat proč. Podepsat pro lokální použití; notarizace až Fáze 5, pokud bude dávat smysl. | — |
| 3 | Zdroj PHP verzí | **Spike rozhodne.** Kandidáti v pořadí: (a) předkompilované lahve z ověřeného zdroje pro arm64 (např. tap `shivammathur/php` v Homebrewu — pokrývá 5.6→8.x), (b) vlastní kompilace ze zdrojů PHP skriptem v repozitáři s patchemi pro ARM/macOS, (c) x86_64 binárky pod Rosettou 2 pro verze, které na ARM nejdou (především 5.6). | Nesmí být závislost na globálně nainstalovaném Homebrewu uživatele: aplikace si binárky stahuje sama do `Application Support/LocalNest` a ověřuje checksumy (manifest v repozitáři). Homebrew smí být vývojová pomůcka agentů, ne podmínka běhu aplikace. |
| 4 | Rozsah PHP verzí | **5.6, 7.0–7.4, 8.0–8.x až po aktuálně poslední stabilní.** Instalace na požádání (ne všechno naráz — každá verze ~150–350 MB s extensiony). | U každé verze musí existovat záznam „podporováno nativně arm64 / přes Rosettu / nepodporováno“ (support matrix v docs). Staré verze = bezpečnostní varování v UI (jen lokální provoz). |
| 5 | PHP-FPM | Služba běží jako **aktuální uživatel** (žádný root, žádné `www-data` problémy s oprávněními na souborech v projektech). Jeden pool/verzi, `pm = ondemand` nebo `dynamic` dle benchmarku Fáze 0, OPcache zapnutý i u 5.6. | — |
| 6 | Nginx | Kompilovaný/stahovaný pod aplikací, moduly: ssl, gzip, rewrite. Jeden hlavní config generovaný aplikací. | — |
| 7 | Porty a URL | MVP: **8080/8443** a adresy `http://<projekt>.localnest:8080` — funguje bez rootu, bez úprav `/etc/hosts`, agenti se dostanou přes `localhost:8080` s hlavičkou `Host:`. Fáze 4: volitelný „hezký“ režim **80/443 + `*.test`** přes malého privilegovaného pomocníka (jednorázové zadání hesla admina), pokud spike ukáže, že je to bezpečně řešitelné. | Nikdy nebýt závislí na rootu pro základní funkci. MAMP používá 8888/8889 — migrace má v docs tabulku starý→nový port, aby si uživatel nemusel přeučovat návyky najednou. V GUI se port vždy **volí ze selectu** (předvolby + detekované volné porty), nikdy se nepíše (§10.7). |
| 8 | DNS/hosts pro domény | V MVP stačí jedna doména `localhost` + výběr projektu přes `Host` hlavičku a `/etc/hosts` jen jako volitelný „one-click“ krok (spravovaný blok označený komentářem aplikace, editace přes admin prompt, nikdy přepis celého souboru). | Vlastní lokální DNS server (port 53) = privilegovaná cesta, jen pokud Fáze 4 spike řekne, že stojí za to. |
| 9 | MariaDB verze | **11.4 LTS jako výchozí sdílená**, dále 10.11 LTS jako volitelná izolovaná. Data každé instance v odborné složce instance — **nikdy automatický in-place upgrade dat** mezi verzemi. | Zda jdou lahve 10.6/10.11/11.4 pro toto macOS/architekturu, ověří spike. |
| 10 | Konfigurace projektu | Primárně **centrální registr aplikace** (`Application Support/LocalNest/projects.json`) — žádné hromadné editování ~100 složek. Při přiřazení verze aplikace zapíše do projektu `.php-version` (1 řádek, konvence známá ostatním nástrojům) — slouží shimům a agentům i bez běžící aplikace. Volitelné plné `.localnest.json` viz §8. | Soubory v projektu musí být idempotentní a smazatelné bez viny (deinstalace aplikace nenechá projekty v rozbitém stavu; jediný pozůstatek `.php-version`). |
| 11 | TLS lokálně | Fáze 4: certifikáty přes `mkcert` (pokud je dostupný) nebo vlastní jednoduchá CA aplikace; tlačítko „Zapnout HTTPS“ per projekt. | MVP běží na HTTP; projekty vynucující HTTPS musí mít přepínač „za Nginx ukončit TLS / nechat projekt na HTTP“ — zdokumentovat. Zapnutí/vypnutí je přepínač, nikdy text. |
| 12 | Web DB admin | Volitelný **Adminer** (jeden PHP soubor, funguje na všech PHP verzích) jako odkaz `/dbadmin` na localhostu. phpMyAdmin **není** podmínka v1 (těžký, verzově náročný). | — |
| 13 | Aktualizace aplikace | Struktura připravená na Sparkle jako Lumichat (Fáze 5). Runtime binárek se aktualizují odděleně přes manifest se checksumy. | Bez Sparkle v1 klidně (ruční release skripty). |
| 14 | Název/informační ikona | Pracovní název **LocalNest**. Konečný název a ikona jsou drobné rozhodnutí pro uživatele (§17) — nesmí blokovat Fáze 0–2. | — |
| 15 | **Ovládání nastavení v GUI** | **Pouze výběr z možností** — dropdowny/pickery (PHP verze, framework, MariaDB instance/verze, porty, limity), přepínače (HTTPS, start při přihlášení, auto-start služeb), zaškrtávací seznamy (extensiony, zapnuté služby), segmentované volby (režim spouštění FPM), systémové dialogy pro výběr složky/souboru/aplikace (kořenové složky projektů, editor, terminál, importní SQL soubor). **Žádné textové pole pro nastavení.** Detaily a tabulka povolentých prvků: §10.7. | Jediné povolené psaní v GUI je vyhledávací pole v seznamu projektů (§10.7). Každá výjimka musí být výslovně zapsaná v `DECISIONS.md` a zdůvodněná — bez toho se nerealizuje. |
| 16 | **Kontrola UX/UI** | Povinná vizuální a ovládací kontrola každé obrazovky před prohlášením fáze za hotovou (§10.8): skutečné screenshoty běžící aplikace, kontrola velikostí okna, světlého/tmavého režimu, klávesnice, přístupnosti, chybových a prázdných stavů; výsledek uložený v `docs/UX-KONTROLA.md`. | N without screenshot/bez vyplněného checklistu se UI změna nepovažuje za hotovou, ani kdyby testy procházely. |

---

## 7. Struktura repozitáře

Vzorově podle Lumichatu, upraveno pro jméno *LocalNest*:

```
Sites/dev/localdev/
  ZADANI.md            ← tento soubor
  AGENTS.md            ← pravidla pro agenty (vznikne ve Fázi 1, viz §18)
  DECISIONS.md         ← záznamy z Fáze 0 a pozdějších rozhodnutí
  README.cs.md         ← uživatelská dokumentace (CZ)
  Package.swift
  build.sh             ← swiftc build (bez Xcode), jako v Lumichatu
  run_tests.sh         ← unit testy jádra; musí projít před commitem
  smoke.sh             ← integrační test živých služeb (viz §13)
  release.sh / publish-release.sh   ← od Fáze 3/5, vzor Lumichat
  Sources/
    LocalNestCore/      ← veškerá logika bez GUI (discovery, config,
                         procesy, instalátor runtimů, DB, doctor, CLI logika)
    LocalNest/          ← tenká SwiftUI vrstva (okno, menu bar, nastavení);
                         nastavení jen přes výběrové prvky (§10.7)
    localnest/          ← CLI klient (samostatný executable target, viz §10.3)
  Resources/  Info.plist, šablony (nginx, php-fpm pool, php.ini profily), ikona
  Scripts/    download/build runtimů (php per verze, nginx, mariadb),
              manifest s checksumy a verzemi
  Tests/      unit testy + fixtures
  Fixtures/   testovací „projekty“: hello-php, wordpress-min, prestashop-min …
  docs/       CLI.md  MIGRATION-Z-MAMP.md  TROUBLESHOOTING.md  ARCHITECTURE.md
              UX-KONTROLA.md   ← checklist a důkazy kontrol UX/UI (§10.8)
              ux-checks/       ← screenshoty z vizuálních kontrol (dle potřeby)
```

Pravidla: žádné runtime binárky a žádné databázové datasety do gitu. Stahované věci se ověřují checksumem. Vše, co appka stahuje, jde do `~/Library/Application Support/LocalNest/`.

---

## 8. Datový model projektů a konfigurace

Aplikace si drží registr projektů. Každý projekt:

```jsonc
{
  "id": "bezvatriko",                 // slug z názvu složky
  "path": "/Users/michal/Sites/dev/bezvatriko",
  "docroot": ".",                      // nebo "public" (Laravel), auto-detekce §10.2
  "framework": "prestashop|wordpress|laravel|generic|unknown",
  "phpVersion": "7.4",                 // přiřazení uživatelem nebo auto-detekce
  "host": "bezvatriko.localnest",
  "database": { "instance": "default-11.4", "name": "localnest_bezvatriko",
                "user": "localnest_bezvatriko" },   // heslo NIKDY v projektu, viz níže
  "extraNginx": ".localnest/nginx.conf"  // volitelný soubor projektu, include do configu
}
```

- **Hesla k DB:** generovaná, ukládaná mimo projekt (registr aplikace; soubor s právy 0600, nebo Keychain dle vzoru Lumichatu — ve Fázi 1 rozhodnout a zdůvodnit). CLI je umí vypsat strojově (`--json`) pro agenty; v GUI „zkopírovat údaje“. **V GUI se heslo nikdy neopisuje ani nevymýšlí — aplikace ho vygeneruje a uživatel ho jen kopíruje.**
- **`.php-version`** v kořeni projektu (jeden řádek, např. `7.4`) zapisuje aplikace při přiřazení verze. Slouží php-shimu (§10.3). Není zdrojem pravdy (tím je registr), ale musí souhlasit; aplikace při startu registr a soubory sladí.
- **Plný `.localnest.json`** v projektu je volitelná, pokročilá cesta (php override pro CLI bez aplikace, `php.ini` override, vlastní nginx snippet). V1 stačí `.php-version` + volitelný `.localnest/nginx.conf`. Víc konfig formátů nezavádět, dokud není potřeba. **Hlavní nastavení v GUI se z těchto souborů nepíše — reprezentuje ho registr a výběrové ovládací prvky (§10.7).**
- **Slug:** normalizace názvu složky (malá písmena, bez diakritiky a mezer, povolené `[a-z0-9-]`). Kolize (stejný slug) → aplikace nabídne odlišení příponou ze selectu možných variant a nikdy tiše nepřepíše cizí projekt. Přejmenování složky = změna URL i DB jména; aplikace na to upozorní v UI (migrace DB jména je ruční krok s průvodcem, ne automatická magie).
- Všechny hodnoty v registru (`phpVersion`, `framework`, `docroot`, `database.instance`, porty, přepínače) jsou **uzavřené množiny hodnot** — přesně proto je lze v GUI nabízet jako selecty/přepínače místo textu (§10.7).

---

## 9. Fáze realizace

Každá fáze má vlastní „hotovo“. Agenti postupují po fázích, commitují po malých krocích, testy běží před commitem (vzor Lumichat §18). GUI se staví až na fungujícím jádru — nejdřív motor, pak volant. **Od chvíle, kdy vzniká GUI (Fáze 3), platí povinná kontrola UX/UI (§10.8) u každé obrazovkykné změny — funkční testy samy o sobě „hotovo“ nedělají.**

### Fáze 0 — Audit a spiky (1–4 dny, nic se ještě neinstaluje „naostro“)

Úkoly:
1. **Audit stroje:** `sw_vers`, `uname -m`, volné místo, stávající Homebrew a jeho php/mariadb/nginx lahve, MAMP verze + kde drží data, porty a používané PHP verze u hlavních projektů (číst configy MAMPu, ne hádat).
2. **Baseline výkonu MAMPu:** vybrat 2–3 reprezentativní projekty (jeden starý PS/PHP 5.6–7.x, jeden moderní, jeden WP/Laravel), změřit studený start a odezvu homepage/hello-world přes jednoduchý benchmark skript. Výsledky do `DECISIONS.md` — bez baseline nelze Fázi 5 prohlásit za „rychlejší“.
3. **Spike PHP zdroje:** pro verze **5.6, 7.4, 8.2, 8.3** (vzorek přes celé rozpětí) ověřit kandidátní zdroje z §6/3: jdou získat binárky pro tuto architekturu/OS? Běží `php -v`? Jdou potřebné extensiony (§10.5)? Jak velký je download? U 5.6 explicitně ověřit cestu přes Rosettu, pokud nativní ARM nejde.
4. **Spike MariaDB:** lahve/tarbaly 11.4 a 10.11 — běží `mariadbd` na tomto stroji, jde inicializovat prázdný datový adresář, připojit se klientem.
5. **Spike Nginx:** zdroj binárky, ověření jednoho FPM upstreamu, rewrite pro WP si počítá až Fáze 4 (stačí `try_files`).
6. **Spike portů/DNS:** potvrdit MVP plán 8080/8443 + `Host` hlavičky (§6/7). Zaznamenat, kolik by stála cesta přes privilegovaného pomocníka pro porty 80/443 a domény `*.test` (odhad složitosti, ne realizace).
7. **Rozhodnutí o runtime cestě:** jak aplikace získá binárky bez uživatelova Homebrewu (stahování + checksum, případné rozdíly per verze) a kam je uloží. Výstup: support matrix PHP verzí (nativní/Rosetta/ne) + doporučený postup stahování.
8. **Návrh inventáře nastavení pro GUI (výběrová mapa):** všechny budoucí hodnoty nastavení sepsat podle §10.7 do tabulky „nastavení → povolený ovládací prvek → povolené hodnoty“. Když pro některé nastavení nejde najít uzavřenou množinu hodnot, je to nález do `DECISIONS.md` (buď se hodnota odvodí/generuje aplikací, nebo se výjimka vědomě schválí) — nesmí se tiše zavést textové pole.

**Hotovo Fáze 0:** `DECISIONS.md` s auditem, baseline, support matrix, potvrzenými/změněnými rozhodnutími §6 a inventářem nastavení dle bodu 8; spike skripty (mimo hlavní kód, např. ve `spikes/`, po rozhodnutí smazat nebo převést do `Scripts/`); žádné změny v projektech ani v MAMPu.

### Fáze 1 — Jádro bez GUI: jeden stack (hlavní engine)

Cíl: ovladatelný engine z terminálu, ještě bez PHP přepínání a bez pěkné aplikace.

1. `LocalNestCore`: model registru projektů, discovery složek v `~/Sites/dev` (§10.2), generátor `nginx.conf` a FPM poolu, `ProcessManager` (start/stop/restart `nginx`, `php-fpm`, `mariadbd`; PID soubory; ověření identity procesu před kill — zabíjet jen procesy, jejichž cestu k binárce aplikace poznává; graceful shutdown MariaDB přes admin shutdown, ne `kill -9`).
2. Runtime instalátor (`Scripts/` + kód v jádru): podle manifestu stáhne Nginx, PHP **8.3** (vzorek), MariaDB 11.4, ověří checksum, rozbalí do `Application Support/LocalNest/runtimes/…`, idempotentně (opakovaný běh nic nestahuje znovu, pokud verze sedí).
3. Inicializace MariaDB instance (prázdná), vytvoření databáze a uživatele z registru, soubor socketu + port 3306 (ověřit volnost; konflikt s MAMP/MySQL → aplikace si vybere volný port a nahlásí ho, nikdy nesebere port cizímu procesu silou).
4. CLI v1 (§10.3): `status --json`, `start|stop|restart`, `site list --json`, `logs`. Běží bez GUI.
5. `build.sh` + `run_tests.sh` dle vzoru Lumichatu; unit testy generování configů (golden files), slugify, registru.
6. **Enumy hodnot pro budoucí selecty zavést už v jádru** (typy pro PHP verze, frameworky, režimy portů, HTTPS zap/vyp, profily limitů…), aby GUI později jen zobrazovalo výběry — žádné parsování textu.

**Hotovo Fáze 1:** Na tomto Macu: `./build.sh` sestaví appku i CLI; z terminálu jde spustit stack a `curl` na fixture projekt vrátí PHP výstup; DB se z CLI připojí; `run_tests.sh` zelené.

### Fáze 2 — Multi-PHP: srdce celého projektu

1. Instalatelné verze **5.6, 7.0–7.4, 8.0 → poslední stabilní** dle support matrix z Fáze 0. Instalace na požádání z GUI i CLI (`localnest php install 7.4`), mazání verzí, zobrazení velikosti na disku. Rosetta binárky u verzí bez ARM — označit v UI.
2. FPM pool na verzi, socket `run/php-<verze>.sock`, OPcache, `php.ini` profily (§10.5).
3. Per-projekt přiřazení: v registru, zápis `.php-version`, přepnutí = přegenerování configu + reload Nginx (ověřit, že dva projekty na 5.6 a 8.3 běží **současně** a každý hlásí svou verzi — smoke test). **V GUI se verze vždy mění výběrem z dropdownu/pickeru (§10.7); select nabízí nainstalované verze a u chybějící verze tlačítko „Nainstalovat…“ — nikdy pole, kam se verze píše.**
4. **Shimy:** `bin/php` a `bin/composer` (a `bin/php-fpm` dle potřeby), které podle `.php-version`/registru v aktuální složce projektu spustí správnou binárku. Dokumentace pro agenty: jak si shimy přidat do `PATH` (jednorázový řádek do `~/.zshrc` aplikace nabídne sama, nikdy ho nezapisuje tiše bez vědomí; v GUI formou nabídky/přepínače, ne psaním).
5. Auto-detekce doporučené verze projektu: `composer.json` (`require.php`), hlavičky PrestaShopu (`config/autoload.php` / verze v `app/AppKernel.php` dle generace), WordPress (zkusit odhad, jinak „poslední nainstalovaná“). Detekce je **nabídka**, ne magie — uživatel v UI vidí důvod („z composer.json: ^7.4“) a volí ve selectu.
6. **CLI pro PHP:** `localnest php versions|install|remove`, `localnest site set-php <projekt> <verze>`, `localnest exec <projekt> -- php -v` (přímá cesta bez shimů, pro skripty/agentů).

**Hotovo Fáze 2:** Dva fixture projekty na 5.6 a 8.x běží současně s odlišnými `phpinfo`; přepnutí verze projektu bez restartu stacku; `php -v` v project's složce přes shim ukazuje přiřazenou verzi; Composer běží pod správným PHP.

### Fáze 3 — Nativní GUI (SwiftUI) + UX/UI základ

Cíl: všechny každodenní úkoly zvládnout myší/klávesnicí **bez jediného napsaného údaje v nastavení** (§10.7) a každou obrazovku mít vizuálně zkontrolovanou (§10.8). Nejdřív jednoduchý funkční prototyp hlavních obrazovek, teprve potom dolaďování detailů.

1. Hlavní okno: seznam projektů (tabulka/řadky: název, URL s kliknutím, **PHP verze jako dropdown**, framework, stav DB), stav služeb v záhlaví (Nginx, MariaDB, běžící FPM pooly), velké tlačítko Start/Stop, Restart. Vyhledávání v seznamu smí být textové pole — je to výjimka dle §10.7, ne nastavení.
2. Menu-bar ikona s rychlým stavem a akcemi (Start/Stop, „Otevřít LocalNest“, „Zkontrolovat aktualizace“ později).
3. Detail projektu: přihlašovací údaje DB (kopírovat tlačítky, nikdy k opisování), logy (access/error, živý náhled), otevřít složku / editor / terminál (**výběr editoru/terminálu pickerem detekovaných aplikací**, složka tlačítkem/systémovým dialogem), volitelná izolovaná MariaDB instance (picker instancí).
4. **Nastavení — výhradně výběrové ovládací prvky (§10.7), konkrétně:**
   - kořenové složky projektů: tlačítko „Přidat složku…“ (systémový dialog), seznam vybraných složek s tlačítkem odebrání; žádná cesta se nepíše ručně,
   - porty HTTP/HTTPS/MariaDB: dropdown s předvolbami a detekovanými volnými porty,
   - „spouštět služby po přihlášení“ / „spouštět při startu aplikace“: přepínače,
   - umístění dat: picker nabízených umístění / dialog pro výběr složky,
   - správa nainstalovaných PHP verzí: seznam s tlačítky Instalovat/Odebrat a zobrazenou velikostí — verze se vybírá ze seznamu, nepíše,
   - limity (memory, upload, čas): dropdowny s předvolbami profilů,
   - extensiony: zaškrtávací seznam dostupných extensionů pro danou PHP verzi.
5. Start při přihlášení přes `SMAppService`/LaunchAgent (jen appka; služby startují dle nastavení přepínačem, ne za každou cenu při každém bootu).
6. Hiérarchie dle vzoru Lumichatu: UI texty a komentáře česky; stav UI přes `@Observable` view modely, žádná makra, která `swiftc` build nepodporuje (§18). **Žádný `TextField` pro nastavení** — nový textový vstup smí vzniknout jen jako výjimka dle §10.7/§18.
7. **UX/UI kontrola (první povinná várka, §10.8):** základní prototyp zobrazit na skutečných obrazovkách, screenshoty hlavní obrazovky, detailu projektu, nastavení a chybového stavu uložit; projít checklist §10.8 (velikosti okna, světlý/tmavý režim, klávesnice, prázdné/chybové stavy) a vyplnit `docs/UX-KONTROLA.md`. Nálezy z kontroly opravit a kontrolu zopakovat — teprve pak je obrazovka „hotová“.

**Hotovo Fáze 3:** Uživatel zvládne celý běh jen GUI a **všechna nastavení provede výběrem bez psaní**; menu-bar odráží skutečný stav služeb (ne „předstíraný“ při pádu procesu — hlídat PID / periodická kontrola stavu); `docs/UX-KONTROLA.md` obsahuje průchod checklistu §10.8 včetně screenshotů hlavních obrazovek.

### Fáze 4 — Migrace z MAMP, framework pravidla, HTTPS, hosts

1. **Průvodce migrací v aplikaci + `docs/MIGRATION-Z-MAMP.md`:** inventář MAMP projektů (kde to jde číst z jeho configu, jinak ruční **výběr ze seznamu navržených projektů zaškrtávátky**), export DB z MAMP (`mysqldump` skript aplikace), vytvoření DB a import (**importní soubor se vybírá dialogem**, neuvádí se cestou napsanou ručně), kontrola `wp-config`/PS parametrů (aplikace **needitaje** configy projektů — jen ukáže, co zkontrolovat), `.htaccess` → vestavěná pravidla.
2. **Nginx pravidla per framework** (§10.4): generic, WordPress, PrestaShop 1.6, PrestaShop 1.7/8/9, Laravel. Fázovat: nejdřív generic + WP + Laravel, PS pravidla proti fixture/reálnému projektu. **Framework projektu se v GUI mění pickerem**, docroot pickerem navržených kandidátů (§10.7).
3. **Domény/hosts „hezký režim“** dle spike z Fáze 0: buď privilegovaný pomocník pro porty 80/443 a správu bloků v `/etc/hosts`, nebo trvale pohodlnější varianta s portem v URL + jednorázovým vložením řádků do hosts jedním tlačítkem (vždy s admin promptem, zvýrazněný spravovaný blok, záloha před úpravou). Volba režimu je v GUI **picker přepínačů režimů**, port ve selectu.
4. **Lokální HTTPS** per projekt (mkcert / vlastní CA), redirect HTTP→HTTPS volitelně **přepínačem**, certifikát se vybírá dialogem/pickerem.
5. Velikosti uploadů/importů v Nginx/PHP sladěné (např. `client_max_body_size 256M`, `post_max_size`/`upload_max_filesize` v profilu), aby velké importy a aktualizace e-shopů nepadaly na limity, které MAMP neměl. V GUI jsou limity dropdowny předvoleb (§10.7).
6. **UX/UI kontrola průvodce migrací a nových nastavení (§10.8):** screenshoty všech kroků průvodce, chybových stavů (chybějící dump, obsazený port) a HTTPS/hosts nastavení; checklist v `docs/UX-KONTROLA.md`.

**Hotovo Fáze 4:** Tři zástupné projekty (starý PS/5.6, moderní PS/8.x, WP) běží po migraci stejně jako na MAMPu (vstupní stránky, admin, upload, cron skript přes `localnest exec`). Dokumentace migrace ověřena naostro na jednom projektu vedle MAMPu. Průvodce migrací jde projít jen výběrem a tlačítky — bez psaní cest, portů a verzí.

### Fáze 5 — Tvrdost, výkon, release + závěrečná UX/UI kontrola

1. **`localnest doctor`** naostro: volnost portů, chybějící extensiony vůči profilu, oprávnění složek, nenalezené `.php-version`, uvízlé procesy, velikost runtimů. Lidský i `--json` výstup. V GUI je doctor zobrazen jako přehled s tlačítky na opravy, **nikdy jako pole k vyplňování**.
2. Výkonnostní ladění proti baseline z Fáze 0 (§12): FPM `pm` nastavení, OPcache, Nginx `sendfile`/cache statiky, rychlost reloadu. Výsledek benchmarku do docs (srovnání MAMP vs LocalNest na stejných projektech).
3. **Release pipeline jako Lumichat:** `publish-release.sh` (testy → bump verze → build → GitHub release se zipem), Sparkle příprava (appcast) pokud se uživatel rozhodne pro auto-update; podpis/notarizace dle rozhodnutí §6/2. Runtime aktualizace přes manifest (ne přes Sparkle), odděleně, s rollbackem na předchozí verzi runtime.
4. Troubleshooting docs z nejčastějších chyb (port obsazen MAMPem, chybí `intl`, špatná docroot, PS admin vrací 404 → pravidlo), `docs/CLI.md` pro agenty kompletní.
5. Odinstalace: „Odinstalovat runtime data“ v nastavení + dokumenty, co po aplikaci zůstane (`.php-version` v projektech smazatelná, hosts blok aplikace umí odebrat).
6. **Závěrečná UX/UI kontrola (§10.8) celé aplikace:** kompletní průchod checklistu na všech obrazovkách (vč. nových z Fází 4–5), screenshoty do `docs/ux-checks/`, vyplněný `docs/UX-KONTROLA.md` s datem a verzí buildu. Bez tohoto záznamu se release neoznačí za hotový.

**Hotovo Fáze 5:** Akceptační checklist §16 prochází na tomto Macu (vč. bodů o výběrovém nastavení a UX/UI kontrole); release zip publikovatelný; dokumentace stačí novému agentovi bez dalších otázek.

---

## 10. Podrobné požadavky

### 10.1 Procesy a služby

- Každá služba: PID soubor v `run/`, logy v `logs/` (rotace dle velikosti — jednoduchá, ne syslog retry), health check po startu (Nginx odpoví, `php-fpm` socket existuje, MariaDB přijme dotaz). Start je „hotový“, až když health check projde; timeouty srozumitelně hlásí, který krok selhal.
- Graceful stop pořadí: Nginx `quit`, FPM `QUIT`, MariaDB admin shutdown. Žádní sirotci po zavření aplikace — uzavření okna **nemusí** zastavit služby (vzor Lumichat: appka běží dál), ale Quit aplikace služby korektně zastaví (nastavení „ponechat služby běžet po zavření okna“ výchozí ano, jako menu-bar utility).
- Pád služby: UI/CLI stav to pozná (periodický health check, ne jen paměť aplikace), nabídne Restart. Žádný agresivní auto-restart smyček.
- Oprávnění souborů socketů/PID v runtime složce aktuálního uživatele; služby nikdy neběží jako root (kromě případného malého pomocníka z Fáze 4, samostatně posouzeného).

### 10.2 Discovery projektů a docroot

- Výchozí hnízdo: přímé děti `~/Sites/dev/`. Hloubka skenování 1; další vnořená místa (worktrees, monorepo složky) přidává uživatel ručně „Přidat složku…“ (dialog výběru složky — nikdy psaná cesta, §10.7).
- Projekt = složka obsahující alespoň jeden marker: `index.php`, `wp-config.php`, `composer.json`, `config/autoload.php` (PS), `artisan` (Laravel). Složky bez markeru (zálohy `*_backups`, archivy `.zip`, prázdné) se do seznamu **nenabízejí jako weby**, ale UI je může ukázat v šedé zóně „ne-web“ pro přehled — nikdy je násilně nezobrazovat jako běžící weby.
- Docroot auto-detekce v pořadí: `public/` (pokud obsahuje `index.php` — Laravel), jinak kořen projektu. U PrestaShopu nechat výchozí kořen (PS 1.6/1.7/8 míří na kořen `/`), u neznámého typu kořen + **v UI picker navržených kandidátů** (žádné psaní cesty, §10.7).
- Přepis URL slugů a framework detekce dle §8; pořadí detekce frameworku: PrestaShop (soubory `controllers/front`, `config/autoload.php`, `ps_versions`/`app` dle generace) → WordPress (`wp-config.php` / `wp-includes`) → Laravel (`artisan` + `public/index.php`) → generic.

### 10.3 CLI pro agenty a uživatele (povinná součást, ne dodatek)

Executable `localnest` (přístupné po instalaci appky, případně symlink v `runtimes/bin` / cesta z aplikace). Stabilní výstup:

| Příkaz | Účel / poznámka pro agenty |
|---|---|
| `localnest status [--json]` | Stav nginx/php-fpm poolů/mariadb instancí, porty, verze. Bez GUI. |
| `localnest start|stop|restart [nginx\|php@7.4\|mariadb]` | Ovládání služeb jednotlivě i celek. Exit code ≠ 0 při chybě, chyba strojově čitelná. |
| `localnest site list [--json]` | Všechny projekty: slug, cesta, URL, php verze, framework, DB instance. |
| `localnest site open <projekt>` | Otevřít URL v prohlížeči. |
| `localnest site set-php <projekt> <verze> [--yes]` | Přiřadí verzi, zapíše `.php-version`, reload. V `--json` bez dotazů. |
| `localnest php versions [--installed] [--json]` | Seznam dostupných/nainstalovaných PHP verzí vč. původu (ARM/Rosetta). |
| `localnest php install <verze>` / `remove` | Správa runtimů (progress do stderr, výsledek JSON do stdout). |
| `localnest exec <projekt> -- <příkaz…>` | Spustí příkaz s **správným PHP projektu** v prostředí a pracovním adresáři projektu (typicky `localnest exec shop -- composer install`). |
| `localnest db info <projekt> --json` | Host, port, socket, databáze, uživatel, heslo (jen na vyžádání lokálně — je to lokální nástroj, ale výstup označit jako citlivý). |
| `localnest db shell <projekt>` | Interaktivní `mysql` klient na DB projektu. |
| `localnest db import <projekt> <soubor.sql[.gz]>` / `export` | Import/export dumpů (i z MAMPu), progress, chybové řádky z MariaDB ponechat viditelné. |
| `localnest logs <projekt> [access\|error] [--tail N] [--follow]` | Čtení logů projektu, příp. celé služby. |
| `localnest doctor [--json]` | Diagnostika (§Fáze 5). |
| `localnest env <projekt>` | Vypíše `PATH` se shimy a proměnné (`LOCALNEST_PHP`, DB údaje) pro `eval` v shellu. |

- Poslední verzi CLI poznámky: všechny příkazy musí jít použít **bez běžící GUI aplikace** (CLI si samo domluví start služeb dle potřeby, typicky `exec`/`status` je jen čte, startovací příkazy služby nastartují).
- `docs/CLI.md` je kontrakt pro agenty: příklady, JSON schémata, exit kódy. Změna JSON formátu = breaking change, verzovat.
- Pravidlo „nastavení jen výběrem“ (§10.7) platí **pro GUI**; v CLI uživatel/agent parametry uvádí příkazem — to je strojový kontrakt, ne uživatelské nastavování. GUI i CLI přitom pracují nad stejným registrem a stejnými enumy hodnot.

### 10.4 Nginx pravidla (generovaná, ale čitelná)

- Základ: `try_files`, statické soubory s agresivnější cache hlavičkou pro lokální vývoj rozumně (krátká cache — vývojář nesmí bojovat s cache prohlížeče; spíše `no-cache` pro HTML, delší pro obrázky/CSS/JS verzované v adresáři), gzip, `client_max_body_size` dle §Fáze4/5, bezpečnostní hlavičky minimálně, deny přístupu k `.git`, `.localnest`, záložním souborům (`*.bak`, `*.sql`, `*.zip`, `*.log`, `config/*.php` dle typu projektu — opatrně, PS to řeší svými pravidly, nesmí se rozbít funkčnost).
- WordPress: `try_files $uri $uri/ /index.php?$args;`, nepouštět PHP v `wp-content/uploads` (konfigurovatelné vypnutí), rychlé 404 pro statiku.
- Laravel: docroot `public/`, front controller `/index.php`, statika z `public/` bez PHP.
- PrestaShop 1.6 / 1.7–8/9: oddělená pravidla pro obě generace (veřejný obrázkový obsah, front controller, admin, `/img/` a média; zákaz přímého PHP v upload/img cestách; pro 1.7+ symfony routing přes `index.php` v kořeni vs `admin-dev` apod. — **ověřit proti skutečným instalacím v `~/Sites/dev/ps16`, `ps17`, `ps8`**, ne psát od stolu).
- Volitelný projektový include `.localnest/nginx.conf` se vkládá do server bloku projektu (escape hatch pro zvláštnosti; zdokumentovat, že špatný include rozbije validaci — aplikace znovu použije poslední platný config a ukáže chybu).
- Pořadí generation: jeden `server` blok na projekt + jeden výchozí na `localhost`. Všechny bloky do oddělených souborů `run/sites/<slug>.conf` s `include` v hlavním configu (čistý diff, snadný debug).

### 10.5 PHP profily a extensiony

- **Výchozí profil** (musí fungovat PrestaShop + WP + Laravel): `curl, fileinfo, gd, intl, mbstring, openssl, pdo_mysql, mysqli, zip, xml, simplexml, dom, tokenizer, bcmath, ctype, json, iconv, soap, xsl, exif, pcntl` (kde verze podporuje), OPcache. U PHP 5.6 některé vestavěné jinak — profil je per verze, Fáze 0 ověří, co reálně jde.
- **Volitelné extensiony** jako Imagick/Redis/Memcached: instalace na přání per verze (pokud zdroj dovolí), UI je vyjmenuje **zaškrtávacím seznamem** (§10.7); nejsou podmínkou v1 funkčnosti.
- `php.ini`: per verze základ (app-managed) + per projekt override přes `.localnest/php.ini` (volitelný) + `php_value` pole jen když to dává smysl. Požadované limity dev prostředí: `memory_limit` 512M (konfigurovatelné), `max_execution_time` 300, `display_errors` zapnuto lokálně, `error_log` do logů projektu (ne do vypnutého nic). **V GUI se limity volí dropdownem předvoleb profilu, nepíšou se čísla (§10.7).**
- **FPM pool:** `pm=ondemand`/`dynamic` dle benchmarku, `request_terminate_timeout` rozumně (dev nesmí viset věčně), socket v `run/`, `listen.owner` aktuální uživatel. Režim poolu je v GUI segmentovaná volba, pokud se vůbec nastavuje.
- **Composer:** appka dodává jako nástroj (`localnest composer's` vedený správným PHP přes `exec`/shim), nehromadí se globálně v projektech.

### 10.6 MariaDB

- Instancování: init datové složky při prvním startu (včetně root hesla pro lokální admin v Keychain/souboru 0600), `sql_mode` výchozí kompatibilní se staršími projekty, `max_allowed_packet` pro velké importy, znaková sada `utf8mb4` výchozí pro nové DB.
- Per projekt: databáze `localnest_<slug>` (+ oprávnění uživatele jen na ni). Staré projekty vyžadující `mysql_native_password`/jinou sadu ověří smoke testy (PS 1.6 je známý kandidát na trable — Fáze 0/2 má ověřit připojení přes PHP 5.6).
- Import velkých dumpů: přes `mariadb`/`mysql` CLI klienta dané instance (socket, ne přes TCP pomalu), s progressem a možností zrušení bez poškození instance. **V GUI se dump vybírá dialogem.**
- Záloha před rizikovými kroky: před upgrade instance nebo migrací aplikace nabídne export; nikdy tiše nepřepisuje datasety.

### 10.7 Nastavení v GUI pouze výběrem — zákaz psaní (tvrdé pravidlo)

**V celé grafické aplikaci se žádné nastavení neprovádí psaním.** Každé nastavitelné místo používá jeden z těchto prvků: dropdown/picker (jedna volba), segmentovanou volbu, přepínač (zap/vyp), zaškrtávací seznam (více voleb), tlačítko otevírající systémový dialog (složka/soubor/aplikace), nebo tlačítko-kopírovat pro generované údaje. CLI (§10.3) tím není dotčeno.

Povinné mapování (další nastavení vznikající během vývoje se přidávají stejným způsobem do této tabulky a do `DECISIONS.md`):

| Nastavení | Povolený ovládací prvek v GUI | Zakázáno |
|---|---|---|
| PHP verze projektu | Dropdown/picker nainstalovaných verzí + u chybějící verze tlačítko „Nainstalovat…“ | Psát „7.4“ do pole |
| Framework projektu | Picker (PrestaShop / WordPress / Laravel / Obecný / Neznámý) s naznačenou auto-detekcí | Volný text |
| Docroot | Picker navržených kandidátů (kořen / `public/`) + volitelně dialog pro výběr jiné složky | Psát cestu |
| MariaDB instance / verze projektu | Picker dostupných instancí a verzí | Volný text |
| Název DB, uživatel DB, heslo | Generuje aplikace; zobrazeno jen pro čtení s tlačítky „Kopírovat“ | Vymýšlení/opisování uživatelem |
| Host/URL projektu | Generováno ze slugu; schéma a port pickerem | Psát doménu |
| Porty HTTP / HTTPS / MariaDB | Dropdown předvoleb (8080/8443, 8888/8889, 80/443 dle režimu) + detekované volné porty | Psát číslo portu |
| HTTPS zapnout/vypnout, redirect | Přepínače; certifikát dialogem/pickerem | Textové pole |
| Limity PHP/Nginx (memory, upload, čas) | Dropdown předvoleb profilů (např. 256M/512M/1G) | Psát číslo |
| Extensiony PHP | Zaškrtávací seznam dostupných extensionů dané verze | Psát názvy extensionů |
| Kořenové složky projektů | „Přidat složku…“ (dialog), „Odebrat“ u vybrané složky | Psát cestu |
| Umístění dat/runtimeů | Picker nabízených umístění / dialog pro složku | Psát cestu |
| Editor / terminál projektu | Picker detekovaných aplikací (z `/Applications`) + dialog pro jinou aplikaci | Psát cestu/spouštěcí příkaz |
| Start při přihlášení, auto-start služeb, spouštění zaškrtaných služeb | Přepínače | Textové pole |
| Import/export DB (soubor) | Dialog pro výběr souboru; cíl = vybraný projekt ze seznamu | Psát cestu k souboru |
| Režim FPM poolu, režim URL („hezký“ vs s portem) | Segmentovaná volba / picker | Textové pole |

- **Úplný seznam povolených textových vstupů v GUI:** (1) vyhledávací pole v seznamu projektů (filtr, ne nastavení), (2) systémové dialogy macOS (jméno souboru při ukládání exportu, heslo admina při privilegované akci — zadává se do systémového promptu, ne do pole aplikace). Nic dalšího.
- Pokročilé soubory v projektu (`.localnest/nginx.conf`, `.localnest/php.ini`) zůstávají únikovým mechanismem **mimo GUI** pro odborné případy; nejsou cestou běžného nastavení a aplikace je nikdy nevyžaduje, aby uživatel „musel něco dopsat“.
- Důvod pravidla je funkční, ne kosmetický: výběrové prvky znemožňují neplatnou hodnotu, odpadá veškerá validace formátu a aplikace zobrazuje jen hodnoty, které umí použít. Nový kód proto **nesmí** přidat textové pole pro nastavení bez předchozího záznamu ve `DECISIONS.md` (důvod + proč nejde výběr) — viz §18.
- Pokud některá hodnota nemá uzavřenou množinu (např. zcela nový port), aplikace ji **nabídne sama** (detekovaný volný port, předvolba), případně ji odvodí — pořád se volí, nepíše.

### 10.8 Kontrola UX/UI (povinná vizuální a ovládací kontrola)

**Každá změna obrazovky/objektního ovládání je hotová až po skutečné kontrole na běžící aplikaci.** Nestačí, že se projekt zkompiluje a testy projdou. Kontrola se provádí ve Fázi 3 u prvního prototypu, poté u každé další UI změny (Fáze 4 průvodce, Fáze 5 nové obrazovky) a závěrečně před releasem (§9).

**Jak agenta provést kontrolu:**
1. Sestavit a spustit skutečnou aplikaci (`./build.sh`, otevřít appku) — kontroluje se běžící UI, ne náčrt v kódu.
2. Pořídit screenshoty všech dotčených obrazovek a stavů, uložit je do `docs/ux-checks/` (název souboru obsahuje obrazovku + datum/verzi buildu) a vyplnit checklist v `docs/UX-KONTROLA.md` (datum, verze buildu, nálezy, opravy).
3. Projít uživatelské úkoly právě tak, jak je dělá uživatel — jen myší/klávesnicí, bez psaného nastavení: spustit stack → otevřít projekt → změnit PHP verzi ve selectu → zkopírovat údaje DB → zobrazit logy → zastavit. Zaznamenat počet kroků a všechny body, kde uživatel váhal nebo narazil.
4. Nálezy opravit a kontrolu příslušné obrazovky zopakovat (nový screenshot). Bez záznamu v `docs/UX-KONTROLA.md` se fáze/obrazovka neprohlašuje za hotovou.

**Checklist (každý řádek musí být splněn nebo vědomě označen jako nález s plánem opravy):**

- [ ] **Velikosti okna:** výchozí velikost, minimální i zvětšené okno — nic se neořezává, dropdowny a dlouhé české popisky se vejdou, seznamy scrollují, ovládací prvky se nepřekrývají.
- [ ] **Seznam projektů v reálném rozsahu:** kontrola i s desítkami projektů z `~/Sites/dev` (ne jen se 2 fixture) — vyhledávání (§10.7 výjimka č. 1) funguje, řádky jsou čitelné, stavové ikony mají i textový popis (ne jen barvu).
- [ ] **Všechny stavy:** prázdný seznam (žádný projekt), nenainstalovaný runtime (chybí PHP verze), běžící služby, zastavené služby, selhání služby, probíhající instalace/import (progress, zrušitelnost), chyba validace configu.
- [ ] **Světlý a tmavý režim macOS:** aplikace se chová správně v obou; text je čitelný, kontrast dostatečný.
- [ ] **Klávesnice:** celým oknem lze projít klávesnicí (Tab po ovládacích prvcích v logickém pořadí, Enter/Esc, fokus je viditelný), hlavní akce mají rozumné klávesové zkratky, kde dávají smysl.
- [ ] **Přístupnost:** každý select/tlačítko/přepínač má český popis pro VoiceOver; stav není sdělován jen barvou (ikona + text); ovládací prvky nejsou menší než použitelná míra pro klikání.
- [ ] **Jen výběr, žádné psaní:** v kontrolovaných obrazovkách neexistuje nastavení realizované psaním (§10.7) — každý select nabízí platné hodnoty, chybějící runtime řeší tlačítko „Nainstalovat…“, ne pokyn „napište…“.
- [ ] **Chybové a potvrzovací hlášky:** srozumitelná čeština, bez technického žargonu tam, kde to jde; chyby říkají, co se stalo a co může uživatel udělat; destruktivní akce (odebrání verze, odinstalování dat) vyžadují potvrzení.
- [ ] **Konzistence s Lumichatem:** vzhled a chování (okna, dialogy, menu-bar) působí jako stejný rodinný nástroj — české texty, klidný vizuál, žádný cizí designový jazyk.
- [ ] **Screenshoty jako důkaz:** screenshoty dotčených obrazovek jsou uloženy v `docs/ux-checks/` a seznam nálezů/oprav je v `docs/UX-KONTROLA.md`.

---

## 11. Migrace z MAMP (provozní postup)

1. **Koexistence:** LocalNest po dobu migrace běží na vlastních portech (8080/8443 místo MAMP 8888/8889; vlastní MariaDB port místo MAMP 8889/3306 dle jeho nastavení). MAMP se nezastavuje silou.
2. Inventář: které složky v `~/Sites/dev/` jsou skutečně běžící weby (setup wizard projde markery §10.2 a navrhne seznam; uživatel **výběrem/zaškrtávátky** škrtá zálohy/worktrees — nic nepíše, §10.7).
3. Per projekt: přiřazení PHP verze (**dropdown**, auto-detekce jako nabídka + ruční výběr z možností), vytvoření DB, export dumpu z MAMP a import (soubor dialogem), kontrolní checklist (DB údaje v configu projektu, URL v PS/WP nastaveních pokud jsou natvrdo — aplikace jen **ukazuje**, co zkontrolovat, sama configy projektů needituje bez výslovného potvrdění).
4. Cutover: zastavit MAMP, přepnout bookmarky/projekty na nové URL (přehledná tabulka staré→nové adresy k vytištění/zkopírování), smoke kontrola homepage + admin + platba/test objednávka tam, kde to dává smysl.
5. Rollback: LocalNest lze kdykoli zastavit a MAMP znovu nastartovat; DB exporty z migrace se ukládají do složky aplikace a drží se odděleně od produkčních dat.

---

## 12. Výkon a měřitelné cíle

- **Baseline (Fáze 0):** stejné projekty, stejný stroj, záznam: studený start stacku, TTFB homepage (5 běhů, medián), `php -v`/hello-world, import dumpu 100 MB.
- **Cíle při dokončení:** studený start služeb po stažení runtimů **< 10 s**; teplý start jen potřebných poolů < 3 s; TTFB local hello-world typicky < 20 ms; klidová spotřeba procesů ~0 % CPU; aplikace samotná v klidu desítky MB RAM (měřit, ne slibovat nesmysly). **TTFB zástupných projektů nesmí být horší než MAMP baseline** — jinak je to blokující nález Fáze 5, ne kosmetika.
- Žádný busy polling; FSEvents + health check v rozumných intervalech (řádově 2–5 s při běžícícm okně, méně na pozadí).
- Stahování runtimů paralelní po verzích, s rušitelným progressem, nepřepisuje právě běžící verzi (instalace vedle, atomic swap).
- Rychlost reloadu po změně nastavení ve selectu (přepnutí PHP verze projektu) se počítá do použitelnosti: změna musí být kliknutím hotová v řádu sekund, bez restartu celého stacku (§9 Fáze 2).

---

## 13. Testování a QA

- **Unit testy (jádro):** slugify/kolize, discovery + docroot/framework detekce na fixture složkách, generování nginx/FPM configů (golden files: diff proti uloženým očekáváním), parsování `.localnest.json`/`.php-version`, plán portů, build příkazů pro procesy (mock). Běží `./run_tests.sh` headless, bez GUI — musí projít před každým commitem (vzor Lumichat).
- **Smoke test (`smoke.sh`):** po instalaci testovacího stacku spustí fixture projekty (`Fixtures/hello` s endpointy: verze PHP, připojení k DB, upload POST, session), ověří přes curl (status, hlavičku verze nejsou vidět navrch — endpoint vrací `phpversion()` v těle), přepnutí verze projektu mezi 5.6 a 8.x, restart služeb bez ztráty DB dat. Smoke se spouští ručně/agentem po Fázích 1, 2, 4 (není potřeba stahovat všechny PHP verze při každém běhu — parametrizovat seznam verzí).
- **Kontrola UX/UI (§10.8):** povinná brána pro každý UI výstup — screenshoty běžící aplikace, checklist v `docs/UX-KONTROLA.md`, ověření pravidla „jen výběr, žádné psaní“ (§10.7) přímo na obrazovkách. API/jádro testy UI kontrolu nenahrazují.
- **Manuální QA checklist** (v docs): framework fixtures WP/PS/Laravel homepage + admin login, velký import, HTTPS pokud je zapnuté, odpojení/zastavení uprostřed stahování runtime, kolize portu s MAMP.
- Regresní past: config, který projde `nginx -t`, ale rozbije PS admin — proto PS pravidla testovat proti reálné instalaci z `~/Sites/dev/` (kopie fixture, aktivita jen čtení v cizích projektech, nikdy zápis do cizích projektů bez vědomí uživatele).

---

## 14. Bezpečnost a soukromí

- Vše **pouze `127.0.0.1`** (Nginx i MariaDB bind loopback; explicitně nikdy `0.0.0.0` ve výchozím nastavení). UI varuje, pokud by to někdo měnil ručním configem. V GUI se bindování do sítě **nenabízí jako volba** — je natvrdo loopback; uživatel ho nemá jak přepnout psaním ani selectem.
- Secrets: hesla DB v registru aplikace s právy 0600 nebo v Keychainu; nikdy v projektech, nikdy do gitu. `.gitignore` v repozitáři LocalNest musí krýt runtime výstupy, logy, datasety a klíče. V GUI se secrets jen generují a kopírují (§10.7), nikdy se nepíšou ani nezobrazují trvale odkryté.
- Staré PHP verze (5.6/7.x) jsou EOL: pouze lokální provoz, UI u nich zobrazuje štítek „stará verze — jen lokálně“; aplikace je **nesdílí** do sítě.
- Stahování: HTTPS, checksum proti manifestu v repozitáři, temp složka čištěná po selhání; privilegovaná pomocná složka (pokud vznikne ve Fázi 4) nesmí přijímat neověřené vstupy od obyčejného procesu — minimální, zdokumentovaný povrch.
- Logy aplikace neobsahují hesla ani těla requestů nad nutnou míru.

---

## 15. Rizika a fallbacky

| Riziko | Dopad | Plán B |
|---|---|---|
| PHP 5.6 nejde na tomto macOS/ARM přeložit ani získat jako lahev | Staré PS projekty nejedou | **Rosetta x86_64 binárka** (php-fpm pod Rosettou, socket do Nginx funguje stejně). Nativní ARM není podmínka — podmínka je „funguje vedle ostatních verzí“. |
| Staré extensiony (např. mcrypt u 5.6, starý Imagick) nejdou | Projekt spadne na chybějící funkci | Profily per verze s reálným seznamem (Fáze 0), `doctor` hlásí chybějící extension jménem, docs říkají, který projekt to může potkat. |
| Port 80/443 a `*.test` vyžadují root a OTA helper | „Hezké“ URL nejde v MVP | MVP 8080/8443 + `Host` funguje pro vše vč. agentů; privilegovaná cesta až po samostatném posouzení (Fáze 4). |
| MariaDB incompatibilita (starý dump, `sql_mode`, autentizace u 5.6) | Import/připojení selže | Izolovaná instance projektu (starší verze MariaDB), kompatibilní `sql_mode` per instance, ověřit připojení 5.6 v Fázi 2 smoke testem; dokumentace nejčastějších chyb importu. |
| Velikost stažení (N×PHP + MariaDB) | Disk, pomalé první nastavení | Instalace na požádání per verze, mazání v UI, zobrazení velikosti, paralelně ale rušitelně. |
| Generovaný Nginx config rozbije méně známý projekt | Web 404/500 po „migraci“ | Validace + rollback na poslední platný config, per-projekt `.localnest/nginx.conf` escape hatch, pravidla ověřená proti fixture i zástupným reálným projektům. |
| Dva procesy na jednom portu (MAMP běží) | Start selže mlčky nebo přebije cizí službu | Detekce obsazeného portu, volba volného portu (**ve selectu**, §10.7), jasná hláška „port používá MAMP/…“. Nikdy nezabíjet cizí procesy. |
| UI se nastaví „špatně“ nebo se těžko ovládá | Uživatel se GUI vyhýbá, vrací se k MAMPu | Povinná kontrola UX/UI s checklistem a screenshoty (§10.8); nastavení jen výběrem z platných hodnot (§10.7) — špatnou hodnotu nelze zadat. Nález z kontroly = opravit před „hotovo“, ne odložit. |
| Změna autora/agentů uprostřed | Ztráta kontextu | `DECISIONS.md` + tato zadání + `AGENTS.md` jsou živé dokumenty; každé zásadní rozhodnutí se zapisuje tam, ne jen do chatu. |

---

## 16. Akceptační checklist (finální „hotovo“)

- [ ] Čerstvá instalace na tomto Macu: aplikace se otevře, uživatel bez terminálu spustí stack, otevře zástupný projekt a vidí funkční web (homepage + admin).
- [ ] Dva projekty běží současně na **5.6 a aktuálním PHP 8.x**, každý `phpinfo`/endpoint hlásí svou verzi; sám přepínač verze v UI přesměruje projekt bez restartu ostatních.
- [ ] `php -v` a `composer` uvnitř libovolného projektu (přes shim i přes `localnest exec`) používají verzi přiřazenou projektu.
- [ ] MariaDB: vytvoření DB per projekt, import dumpu z MAMP (vč. velkého), připojení přes PHP 5.6 i 8.x, restart appky/stacku data zachová, žádní sirotčí `mariadbd`/`php-fpm` procesy po zastavení.
- [ ] Agent scénář **bez klikání**: jen terminál + CLI JSON — start, zjištění URL a DB údajů projektu, `composer install` (nebo ekvivalent), curl homepage, přečtení error logu, stop. Vše zdokumentováno v `docs/CLI.md`.
- [ ] Výkon: srovnání s MAMP baseline z Fáze 0 (start, TTFB zástupných projektů) — LocalNest není pomalejší; čísla jsou v docs.
- [ ] Migrace jednoho reálného projektu vedle běžícího MAMPu podle §11 proběhne podle dokumentu bez ztráty dat; rollback je popsán a vyzkoušený.
- [ ] **Nastavení jen výběrem:** běžný uživatel projde celým nastavením aplikace i projektu (vč. průvodce migrací) bez jediného napsaného údaje — všechny hodnoty volí ze selectů/pickerů/přepínačů/dialogů (§10.7); jediné textové pole v GUI je vyhledávání v seznamu projektů.
- [ ] **Kontrola UX/UI:** `docs/UX-KONTROLA.md` obsahuje závěrečný průchod checklistem §10.8 na všech obrazovkách (vč. velikostí okna, světlý/tmavý režim, klávesnice, chybové/prázdné stavy) a screenshoty v `docs/ux-checks/` odpovídají aktuálnímu buildu.
- [ ] `run_tests.sh` zelené, `smoke.sh` pro zvolené verze PHP zelené.

---

## 17. Otevřené otázky pro uživatele (neblokující — agenti jedou s výchozími volbami, dokud se uživatel nevyjádří)

1. **Konečný název aplikace** (pracovně „LocalNest“) a ikona — kdykoli před Fází 3.
2. **Hezké URL na portu 80/443** (`projekt.test` bez portu) — chce uživatel privilegovaného pomocníka (jednorázové zadání hesla admina při nastavení), nebo mu stačí `projekt.localnest:8080`? Výchozí pro MVP: 8080; rozhodnutí před Fází 4. (V GUI se to pak volí pickerem režimů a portů, §10.7.)
3. **Má se stack spouštět sám po přihlášení**, nebo až na klik Start? Výchozí: ne, jen appka (menu-bar), služby dle posledního stavu. (V GUI přepínač, §10.7.)
4. **Zahrnout Adminer** do v1 (odkaz v UI na `/dbadmin`) — malá přidaná hodnota, výchozí ano ve Fázi 4.
5. **Sparkle auto-update a notarizace** — až po funkční v1 (Fáze 5); případný placený Apple Developer Program je rozhodnutí uživatele, agenti ho sami nezakládají ani neplatí.

---

## 18. Pravidla pro agenty pracující na tomto projektu

Navazující agenti si nejdřív přečtou tento soubor, pak `DECISIONS.md`, až poté sahají po kódu. Platí globální pravidla prostředí; níže je jen specifikum projektu (vzorově jako `AGENTS.md` Lumichatu — soubor `AGENTS.md` v tomto repozitáři při Fázi 1 z tohoto oddílu vznikne a ten pak platí dál):

- **Jádro/SwiftUI oddělení jako Lumichat:** veškerá logika v `LocalNestCore` (testovatelná bez GUI), SwiftUI vrstva tenká. Texty UI a komentáře v kódu **česky**, změny minimální a cílené, žádné těžké závislosti třetích stran bez důvodu zapsaného v `DECISIONS.md`.
- **Ve SwiftUI vrstvě nepoužívat `@State`/`@Binding` makra** (ve `swiftc` buildu nejsou k dispozici) — přechodný stav UI patří do `@Observable` view modelu, stejně jako v Lumichatu.
- **Nastavení v GUI jen výběrem (§10.7):** žádný nový `TextField`/volný vstup pro nastavení bez předchozí výjimky zapsané v `DECISIONS.md`. Hodnota, kterou uživatel potřebuje změnit, se nabídne jako select/picker/přepínač/zaškrtávací seznam/dialog — případně ji aplikace detekuje nebo vygeneruje sama.
- **Kontrola UX/UI před „hotovo“ (§10.8):** každou UI změnu ověřit na běžící aplikaci, pořídit screenshoty, vyplnit `docs/UX-KONTROLA.md`. Změna, která nemá kontrolu, se nepovažuje za dokončenou — ani když testy procházejí.
- **Testy před commitem:** `./run_tests.sh` musí projít. Po dokončené změně kódu se commituje (zpráva anglicky, stručná věta) — release podle Fáze 5 pipeline; do té doby release není.
- **Nikdy needitovat cizí projekty** v `~/Sites/dev/*` (kromě `.php-version` a volitelného `.localnest/` souboru při přiřazení projektu, a to vědomě přes aplikaci). Žádný hromadný zásah, žádné přepisování configů cizích projektů skriptem.
- **Nikdy nezabíjet cizí procesy** (MAMP, systémová MariaDB, cizí php-fpm). Aplikace zabíjí výhradně procesy, které sama nastartovala a jejichž identitu (cesta k binárce + PID soubor) ověřila.
- Žádné změny vyžadující root ve výchozím běhu; každé sudo/admin prompt musí jít přes vědomou akci uživatele v UI, nikdy tiše z CLI v `--json` režimu.
- Binárky a datasety se nestahují „od oka“ — checksum z manifestu, verze pinované v `Scripts/`, změna verze runtime = záznam v `DECISIONS.md`.
- Každá fáze končí zápisem stavu do `DECISIONS.md` (co bylo rozhodnuto/proč) a aktualizací tohoto zadání tam, kde realita ukázala jinou cestu.

---

## 19. První konkrétní kroky navazujícího agenta (Fáze 0, den 1)

1. Přečíst tento soubor a `~/Sites/dev/lumichat/AGENTS.md` (vzor pravidel a buildu).
2. Spustit audit stroje (§Fáze 0/1) a zapsat výstup do nového `DECISIONS.md` (vč. toho, co **není** k dispozici — např. chybí Homebrew).
3. Zinventarizovat MAMP: verze, nastavení portů, používané PHP verze, umístění dat. Nezasahovat do něj.
4. Navrhnout 2–3 zástupné projekty pro baseline a migraci (jeden starý, jeden moderní, jeden WP) — výběr potvrdit s uživatelem, jejich data neměnit.
5. Mikrotasky spike: PHP 5.6 / 7.4 / 8.3 (získat binárku, `php -v`, 3–4 klíčové extensiony, FPM pool), MariaDB 11.4 (init + smoke dotaz), Nginx (jeden upstream). Výsledky do tabulky support matrix v `DECISIONS.md`.
6. Baseline benchmark (§12) na MAMPu pro zástupné projekty — před jakoukoli instalací LocalNest stacku.
7. Inventář nastavení pro GUI dle §10.7 (každé nastavení → ovládací prvek → povolené hodnoty); nelze-li hodnotu uzavřít do výběru, řešit v `DECISIONS.md` — žádné textové pole „pro jistotu“.
8. Teprve pak prezentovat uživateli potvrzenou architekturu Fáze 1 a případné změny proti §6. Žádné psaní GUI před funkčním spike stackem; až GUI vzniká (Fáze 3), začíná povinná kontrola UX/UI dle §10.8 od prvního prototypu.
