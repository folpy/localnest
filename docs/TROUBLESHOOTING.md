# Řešení potíží

Začněte vždy `localnest doctor` (nebo Nastavení → Diagnostika) — většina
stavů níže se tam ukáže jmenovitě. Logy projektu: tlačítko „Zobrazit logy“
v detailu, nebo `localnest logs <projekt> error`.

## Port obsazený MAMPem (nebo jinou službou)

LocalNest si port nikdy nesebere silou. Když je předvolba obsazená, aplikace
při startu zvolí další volnou a uloží ji; jinak v Nastavení → Porty vyberte
jinou předvolbu z dropdownu. MAMP používá 8888 (web) a 8889 (MySQL);
LocalNest výchozí 8081 (web), 8443 (HTTPS) a 3306 (MariaDB).
`localnest doctor` hlásí obsazený port jako chybu.

## „Database Error“ / „Link to database cannot be established“ po migraci

Projekt dál míří na MAMP (localhost/socket MAMPU, původní jméno DB,
uživatel root). Po migraci nastavte v konfiguračním souboru projektu
cílové hodnoty LocalNest — viz `MIGRATION-Z-MAMP.md` (sekce „DB údaje
v projektu“). Hodnoty dá `localnest db info <projekt>` nebo detail projektu.
Nejčastější příčiny: zapomenuté heslo, ponechaný host `localhost` místo
`127.0.0.1`, DB_PORT 8889 místo 3306.

## Chybí extension (např. intl)

`localnest doctor` vypíše chybějící extensiony jménem per verzí.
V Nastavení → „PHP verze a rozšíření“ je zapněte přepínačem (sdílené
extensiony) a pooly se samy restartují. Staticky vestavěné extensiony
zapínat nejdou — když `php -m` (přes `localnest exec <projekt> -- php -m`)
něco z povinného profilu dál chybí, verzi přeinstalujte
(`localnest php remove <verze> --yes` + install).

## PrestaShop admin vrací 404 / homepage 500

1. Zkontrolujte v detailu projektu **Framework** (picker) a **Docroot**
   (picker kandidátů Kořen / `public` + „Jiná složka…“).
2. Generace PS se pozná z instalace; pravidla pro 1.7+ navíc zakazují PHP
   ve `var/cache/` — když admin po této cestě padá, jde o nestandardní
   instalaci: použijte únikovou cestu `.localnest/nginx.conf` v projektu
   (vlastní include do server bloku; aplikace pak config validuje a při
   chybě ponechá poslední platný).
3. Error log projektu ukáže, zda jde o PHP fatal, DB připojení, nebo routing.

## Špatná verze PHP v terminálu

Shim (`php`/`composer` v PATH) bere verzi z `.php-version` v aktuální složce.
Když nesouhlasí s registrem, doctor to hlásí (kontrola „Soubory .php-version“)
a Nastavení → Diagnostika má tlačítko „Doplnit soubory“, které je zapíše
podle registru. Bezpečná zkratka bez PATH shimů:
`localnest exec <projekt> -- php -v`. Zkontrolujte také pořadí v PATH
(`which php` musí ukazovat do datové složky LocalNest/bin).

## Prohlížeč varuje před certifikátem HTTPS

LocalNest generuje vlastní self-signed certifikát per projekt
(`…/LocalNest/certs/<projekt>.crt`) — varování je u lokálního vývoje
očekávané. Pro skripty ověřte proti certifikátu:
`curl --cacert …/certs/<projekt>.crt --resolve <host>:8443:127.0.0.1 https://<host>:8443/`.
Redirect HTTP→HTTPS lze v detailu projektu vypnout přepínačem
(HTTPS pak běží vedle HTTP).

## Adresa `<projekt>.localnest` nejde otevřít

Bez zápisu v `/etc/hosts` funguje jen `127.0.0.1:<port>` (tlačítko
„Otevřít web“ po nastavení portu v URL; curl/roboti použijí hlavičku `Host`).
Hezké adresy zapnete v Nastavení → Domény (hosts) tlačítkem
„Přidat domény do /etc/hosts…“ (admin prompt, záloha se uloží v datové
složce). Odebrání blokem v téže sekci.

Nejde to i bez čísla portu na konci adresy? Ano: ve stejné sekci zapněte
„Zapnout adresy bez portu (80)“ — pomocná privilegovaná instance pak
obsluhuje stejné projekty na portech 80/443 (admin prompt; po změně
portů v nastavení ji restartujte vypnutím a opětovným zapnutím).
Dokud jiná služba drží port 8081 (např. `php artisan serve` z
`composer run dev`, který při startu náš Nginx zastaví), zůstává běžná
instance na 8081 zastavená, ale adresy bez portu fungují dál.

## PHP 5.6: mcrypt a připojení k DB

Vlastní build PHP 5.6.40 v LocalNest obsahuje mcrypt i pdo_mysql/mysqlnd
(ověřeno smoke testy). Projekt se musí připojovat uživatelským účtem
s nativní autentizací — účty generované LocalNestem to splňují.
Když PS 1.6 hlásí chybu DB, zkontrolujte nejdřív host/port/jméno/heslo
(viz „Database Error“ výše) a pak error log poolu 5.6.

## MariaDB neběží / po restartu chybí data

`localnest status` a log MariaDB (`localnest logs` bez projektu,
druh `mariadb`). Data žijí v `mariadb-data/` datové složky aplikace —
restart stacku ani aplikace je nemaže (ověřeno smoke testem).
„Odinstalovat runtime data“ databáze **nemaže**, jen stažené binárky.

## Start trvá / po odinstalaci runtime aplikace hlásí chybu

Po „Odinstalovat runtime data“ se při příštím Startu runtime stáhne znovu
(vyžaduje síť; stažení ověřuje checksumy z manifestu). Studený start
s nainstalovanými runtime je kolem 3–4 s; podrobnosti měření:
[`VYKON.md`](VYKON.md).
