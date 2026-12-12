# Migrace z MAMP do LocalNest

> Stav: ověřeno naostro 12. 12. 2026 na projektech **ps16, bezvatriko,
> kaufbauer-ps92 a 4fold** (inventář, export, import i počty tabulek sedí 1:1
> se zdrojem; viz tabulka níže). MAMP po celou dobu běžel dál a nezastavoval se.

## Principy

- **Aplikace konfigurační soubory projektů needituje.** Průvodce přečte zdrojové
  DB údaje z konfigurace projektu (jen čtení), exportuje databázi z MAMP
  a naimportuje ji do cílové databáze LocalNest. Sladění DB údajů v projektu
  (poslední krok níže) je jednorázová ruční změna — aplikace přesně ukáže,
  který soubor a které hodnoty se mají zkontrolovat.
- Export probíhá čtením přes MAMP `mysqldump` (socket
  `/Applications/MAMP/tmp/mysql/mysql.sock`) — MAMP se nezastavuje
  a jeho data se nijak nemění. Vrácení zpět je triviální: projekt dál používá
  MAMP, dokud v něm DB údaje nepřepnete na LocalNest.
- Dumpy se ukládají do `~/Library/Application Support/LocalNest/migration/`
  (soubor `<projekt>.sql`). Po úspěšném sladění konfigurací je můžete smazat
  (u bezvatriko má dump 3,8 GB).

## Porty

| Služba | MAMP | LocalNest |
|---|---|---|
| HTTP | 8888 | 8081 (dle nastavení) |
| HTTPS | — | 8443 (volitelně per projekt) |
| MariaDB | 8889 (socket v MAMP) | 3306, socket `…/LocalNest/run/mariadb.sock` |

## Postup v aplikaci (jen výběr a tlačítka)

1. V hlavním okně klikněte **„Migrace z MAMP…“**.
2. Zaškrtněte projekty (u každého je vidět zdrojová DB, cílová DB, velikost
   dumpu a počet tabulek v cíli).
3. **Exportovat vybrané z MAMP** — vytvoří dumpy v datové složce aplikace.
4. **Importovat exportované dumpy** — naplní cílové databáze LocalNest.

Jednotlivě jde totéž v detailu projektu (sekce **Migrace z MAMP**):
„Exportovat databázi z MAMP“ a „Importovat dump…“ (soubor se vybírá dialogem).

Z terminálu (pro agenty):

```sh
localnest migrate inventory [<projekt>] [--json]   # zdroj → cíl, bez zápisu
localnest migrate export <projekt> [--json]
localnest migrate import <projekt> <soubor.sql[.gz]> [--json]
localnest db info <projekt>                        # cílové údaje vč. hesla
```

## Krok, který je potřeba udělat ručně: DB údaje v projektu

Po importu nastavte v konfiguračním souboru projektu (předtím si udělejte
zálohu, např. `cp soubor soubor.bak`) **cílové** hodnoty ze sekce Databáze
v detailu projektu (nebo `localnest db info <projekt>`):

- host: `127.0.0.1`, port `3306` (u PS 1.6 ve formátu `127.0.0.1:3306`)
- databáze: `localdev_<projekt>` (např. `localdev_ps16`)
- uživatel: stejný jako databáze
- heslo: vygenerované aplikací (detail projektu → Kopírovat údaje)

Soubory dle rámce: PrestaShop 1.6 `config/settings.inc.php` (`_DB_*`),
PrestaShop 1.7+ `app/config/parameters.php` (`database_*`, vč. `database_port`),
WordPress `wp-config.php` (`DB_*`), Laravel `.env` (`DB_*`).

## Ověření na schválených projektech (12. 12. 2026)

| Projekt | Zdroj (MAMP) | Cíl (LocalNest) | Tabulek zdroj/cíl | Dump |
|---|---|---|---|---|
| ps16 | `root@localhost/ps16` | `localdev_ps16` | 285 / 285 | 1 MB |
| bezvatriko | `root@localhost/bezvatriko_prod` | `localdev_bezvatriko` | 624 / 624 | 3 874 MB |
| kaufbauer-ps92 | `root@localhost/kaufbauer_ps92` | `localdev_kaufbauer_ps92` | 470 / 470 | 353 MB |
| 4fold | `root@localhost/4fold` | `localdev_4fold` | 36 / 36 | 13 MB |

Kontrolní součty řádků (zdroj = cíl): ps16 produkty 8, bezvatriko produkty
39 482, kaufbauer produkty 1 409, 4fold příspěvky 1 061.
Konfigurace projektů byly přitom beze změny (stále míří na MAMP) —
po kroku výše se projekty připojí na naimportované databáze LocalNest.

## Pravidla pro frameworky (vestavěná, `.htaccess` se neprovádí)

- WordPress: zákaz PHP v `wp-content/uploads/` (404).
- PrestaShop: zákaz PHP v `img/` a `upload/`; u generace 1.7+ i ve `var/cache/`.
- Všechny projekty: přístup k `.git/`, `.svn/`, `.env` vrací 404.
- Statické soubory (css/js/obrázky/fonty) mají krátkou cache (`expires 1h`),
  gzip je zapnutý globálně, limity uploadů jsou 256 MB (Nginx i PHP).
- Laravel používá front controller `/index.php?$query_string` z docrootu `public/`.

## HTTPS per projekt

V detailu projektu přepínače **HTTPS** a **Přesměrování** (HTTP → HTTPS).
Při prvním zapnutí aplikace vygeneruje vlastní certifikát
(`…/LocalNest/certs/<projekt>.crt`, používá se self-signed certifikát přes
OpenSSL; `mkcert` na tomto Macu není nainstalovaný). Prohlížeč proto ukáže
varování o certifikátu — jde o lokální vývoj. Port HTTPS se volí v Nastavení
(picker předvoleb, výchozí 8443). Ověřeno 12. 12. 2026 na projektu 4fold:
301 redirect HTTP→HTTPS, HTTPS odpověď ověřená proti certifikátu
(`curl --cacert`), po testu opět vypnuto.

## Domény v /etc/hosts (volitelné)

Nastavení → **Domény (hosts)** → „Přidat domény do /etc/hosts…“ zapíše řádky
`127.0.0.1 <projekt>.localnest` do spravovaného bloku označeného
`# --- LocalNest ---` (systémový admin prompt; před úpravou vznikne záloha
v datové složce aplikace). Odebrání je stejným tlačítkem v režimu odstranění.
Z terminálu: `localnest hosts status|install|remove`.
Bez hosts fungují adresy přes `127.0.0.1:<port>` s hlavičkou Host (tak je
obsluhuje tlačítko „Otevřít web“ po nastavení portu v URL).

Poznámka: blok v `/etc/hosts` se na tomto Macu zatím nezapsal (obsah bloku
je ověřený, samotný zápis vyžaduje admin prompt od uživatele).
