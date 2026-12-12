# CLI `localnest` — kontrakt pro agenty a uživatele

Terminálové ovládání celé aplikace bez GUI. Alias `localdev` funguje stejně
(odstraní se v pozdější verzi). Všechny příkazy jdou použít bez běžícího okna
aplikace; startovací příkazy služby nastartují.

## Obecná pravidla

- `--json`: strojově čitelný výstup na stdout (jeden JSON objekt/pole),
  průběh na stderr, **žádné interaktivní dotazy**.
- Bez `--json` je výstup lidsky čitelný (čeština).
- Exit kódy: `0` OK, `1` chyba služby/runtime/diagnostiky, `2` špatné použití.
  U `exec` se vrací exit kód spouštěného příkazu.
- Probíhající instalace runtime hlásí progress na stderr.

## Služby

```sh
localnest status [--json]
localnest start [--json]     # nainstaluje chybějící runtime a nastartuje stack
localnest stop [--json]
localnest restart [--json]
```

`status --json` vrací např.:

```json
{"services":[{"name":"nginx","running":true,"pid":123,"detail":"běží"}],
 "httpPort":8081,"mariadbPort":3306,
 "mariadbSocket":"…/LocalNest/run/mariadb.sock",
 "phpVersionsInstalled":["5.6","8.3"],"projectsCount":62,
 "httpUrl":"http://127.0.0.1:8081"}
```

## Projekty

```sh
localnest site list [--json]
localnest site set-php <projekt> <verze> [--yes] [--json]
localnest site set-https <projekt> on|off [--json]
localnest site set-https-redirect <projekt> on|off [--json]
```

`site list --json` obsahuje u každého projektu `id, path, host, phpVersion,
framework, docroot, database, databaseUser, databaseInstance, httpsEnabled,
httpsRedirect, suggestedPhpVersion, suggestionReason`.
`set-php` zapíše i soubor `.php-version` v projektu a období přepnutí je bez
restartu stacku (řádově 1 s).

## PHP

```sh
localnest php versions [--installed] [--json]
localnest php install <verze> [--json]
localnest php remove <verze> [--yes] [--json]
```

Verze jsou uzavřená množina: 5.6, 7.0–7.4, 8.0–8.6. Odebrání verze, kterou
používají projekty, vyžaduje `--yes`.

## Příkazy v projektu (správná PHP verze)

```sh
localnest exec <projekt> -- <příkaz…>     # např. localnest exec ps16 -- composer install
localnest env <projekt>                   # pro eval v shellu: PATH se shimy + LOCALNEST_* proměnné
eval "$(localnest env <projekt>)"         # php/composer pak používají verzi projektu
```

`php`, `composer` a `php-fpm` se přes `exec` mapují přímo na binárky verze
projektu; `composer` běží pod správným PHP ze staženého Composeru 2.2 LTS.

## Databáze

```sh
localnest db info <projekt> [--json]      # host, port, socket, databáze, uživatel, heslo (citlivé!)
```

## Migrace z MAMP

```sh
localnest migrate inventory [<projekt>] [--json]          # zdroj (config projektu) → cíl LocalNest
localnest migrate export <projekt> [--json]               # dump z MAMP (MAMP se nezastavuje)
localnest migrate import <projekt> <soubor.sql[.gz]> [--json]
localnest hosts status|install|remove [--json]            # spravovaný blok v /etc/hosts (admin prompt)
```

Podrobný postup včetně ručního sladění DB údajů v projektech:
[`MIGRATION-Z-MAMP.md`](MIGRATION-Z-MAMP.md).

## Vývojové procesy (Laravel)

```sh
localnest dev start <projekt> [--json]
localnest dev stop <projekt> [--json]
localnest dev status [<projekt>] [--json]
```

Plán procesů se odvozuje z `composer.json` (`scripts.dev`); `artisan serve`
se nespouští (web obsluhuje LocalNest přes Nginx+FPM). Procesy běží pod PHP
verzí projektu, logy jsou v datové složce (`logs/<projekt>-dev-*.log`).

## Diagnostika a údržba

```sh
localnest doctor [--json]                           # exit 1, když je některá kontrola "error"
localnest logs [projekt] [access|error] [--tail N]  # access|error|mariadb|fpm
localnest uninstall-data --yes [--json]             # odebere stažené runtime binárky (data zůstanou)
```

`doctor --json` vrací `{generatedAt, checks:[{id,title,status,detail}],
okCount, warningCount, errorCount}`; `status` je `ok|warning|error`.

## Příklady pro agenty

```sh
# plný běh bez GUI
localnest start --json
localnest site list --json
localnest db info kaufbauer-ps92 --json
localnest exec 4fold -- php -v
curl -s -H 'Host: ps16.localnest' http://127.0.0.1:8081/
localnest logs ps16 error --tail 50
localnest doctor --json
localnest stop --json
```
