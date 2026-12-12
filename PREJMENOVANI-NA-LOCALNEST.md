# LocalNest — přejmenování aplikace (povinná fáze)

> Doplněk zadání pro agenty. **Fáze 0–2 jsou hotové pod pracovním názvem LocalDev
> (mcrypt pro PHP 5.6 funguje, ps16 i bezvatriko ověřeny, 55 testů zelených,
> instaluje se PHP 5.6–8.6, přepínání verzí běží současně).**
> Od teď je oficiální název aplikace **LocalNest**. Tuto fázi udělá agent jako první
> samostatný krok, dřív než začne Fázi 3 (plné GUI). Po dokončení jíhlásí uživateli
> zvlášť — nepokračuje slepě dál, dokud se přejmenování neověří.
>
> **Doména:** `localnest.dev` — ověřeno jako volná 12. 12. 2026 (RDAP). Uživatel ji
> může zaregistrovat; agent doménu **nekupuje** a nic za ni neplatí. Ve výchozím
> nastavení URL projektů se doména změní na `*.localnest` (viz níže), veřejná
> internetová doména je jen pro web a aktualizace aplikace.

---

## 1. Co se přejmenovává

| Oblast | Z LocalDev | Na LocalNest |
|---|---|---|
| Název aplikace a bundle | `LocalDev.app`, binárka `LocalDev` | `LocalNest.app`, binárka `LocalNest` |
| Bundle ID | `localdev.localdev` | `dev.localnest.app` |
| Swift moduly / targety | `LocalDevCore`, `LocalDev`, `LocalDevCLI`, `LocalDevTests` | `LocalNestCore`, `LocalNest`, `LocalNestCLI`, `LocalNestTests` |
| Složky zdrojů | `Sources/LocalDevCore/`, `Sources/LocalDev/`, `Sources/LocalDevCLI/` | `Sources/LocalNestCore/`, `Sources/LocalNest/`, `Sources/LocalNestCLI/` |
| CLI příkaz | `localdev` (+ `build/localdev`, shimy) | `localnest` (+ `build/localnest`, shimy) |
| Datová složka aplikace | `~/Library/Application Support/LocalDev/` | `~/Library/Application Support/LocalNest/` |
| URL projektů (výchozí) | `http://<projekt>.localdev:PORT` | `http://<projekt>.localnest:PORT` |
| Konfigurace v projektech | `.localdev/` (adresář), nové | `.localnest/` |
| Env proměnné | `LOCALDEV_*` | `LOCALNEST_*` |
| Databáze projektů (nové) | `localdev_<slug>` | `localnest_<slug>` |
| Dokumentace a texty v UI | LocalDev / localdev | LocalNest / localnest (malým písmenem v příkazech) |

**Co se NEmění:** název složky projektu `~/Sites/dev/localdev/` (právní adresa Macu),
`.php-version` soubory v projektech, názvy `php@<verze>.sock`, manifest verze PHP,
funkčnost a formát registru projektů, obsah runtime binárek, MAMP ani projekty
(tato fáze nesmí změnit žádný cizí projekt kromě toho, co aplikace sama spravuje
při svém běhu — viz bod 5).

---

## 2. Bezpečná migrace dat a nastavení (nejdůležitější část)

Agent **nesmí** prostě přejmenovat složky a zahodit stará data. Při prvním spuštění
nové aplikace musí dojít k řízené migraci ze staré datové složky:

1. Pokud existuje `~/Library/Application Support/LocalDev/` a nový adresář
   `~/Library/Application Support/LocalNest/` ještě neexistuje:
   - **Preferovaná cesta: přesun** starého adresáře do nového jména. To zachová
     stažené verze PHP, MariaDB, databáze projektů, certifikáty i registry.
     Přesun je atomická operace na stejném disku a nezabere místo navíc.
   - Pokud přesun z nějakého důvodu nejde, zkopírovat a teprve po ověření nového
     startu starou složku nabídnout ke smazání (nikdy tiše nemazat data sám).
2. V `projects.json` a vygenerovaných configech jsou cesty na starou složku:
   po přesunu je aplikace přepíše na novou cestu při prvním startu (jednorázový
   převod, zapsaný v logu aplikace). Ověřit: `nginx -t`, start FPM poolů,
   připojení k MariaDB.
3. Databáze projektů vytvořené dříve se **nepřejmenovávají** — existující jména
   `localdev_<slug>` zůstanou a budou dál fungovat. Nové projekty dostanou
   `localnest_<slug>`. Uživatelské účty v MariaDB se nepřejmenovávají (jinak
   by se rozbilo přihlášení všech existujících projektů).
4. Starý `build/LocalDev.app` a `build/localdev` se z repozitáře odstraní
   (vzniknou `build/LocalNest.app` a `build/localnest`). Stará nainstalovaná
   aplikace v `/Applications` (pokud existuje) se přepíše až po ověření, jinak
   zůstane a uživatel dostane v dokumentaci pokyn, jak ji nahradit.

**Ověření migrace před pokračováním:** zastavit starý stack, spustit nový,
ověřit `hello.localnest` (homepage testovacího projektu), připojení k DB přes
PHP 5.6 i 8.3, žádní sirotčí procesy. Teprve pak je fáze hotová.

## 3. Zpětná kompatibilita pro agenty a skripty

- CLI: nový příkaz je `localnest`. Starý `localdev` bude po přechodu **alias** —
  malý skript, který zavolá `localnest` se stejnými argumenty a vrátí jeho
  výstup i návratový kód. Alias se má časem odstranit (Fáze 5), do té doby
  nesmí vzniknout situace, kdy něčí skript s `localdev` přestane fungovat.
  JSON výstupy (`--json`) zůstanou beze změny struktury; mění se jen hodnota
  jména programu, pokud ji nějaký výstup obsahuje.
- Shimy `php`/`composer` a `localnest env` používají `LOCALNEST_*`. Shim musí
  umět číst i staré `LOCALDEV_*`, pokud jsou v prostředí ještě nastavené
  (otevřený terminál), a dát přednost `LOCALNEST_*`.
- Projektová konfigurace: aplikace při startu najde `.localdev/` v projektu
  a nabídne jeho přesun na `.localnest/` (přes tlačítko, ne tiše). `.php-version`
  se nemění.

## 4. Konkrétní technické kroky (agent)

1. **Swift kód:** přejmenování složek `Sources/…`, modulů, typů a symbolů
   `LocalDev*` → `LocalNest*` (včetně názvů souborů). `Package.swift` a build
   přes `swiftc` (`build.sh`) tím musí projít. Žádné změny chování kromě jmen.
2. **Build:** `build.sh` vyrábí `build/LocalNest.app` (binárka `LocalNest`) a
   `build/localnest`; `Resources/Info.plist` má `CFBundleName`/`CFBundleExecutable`
   = LocalNest a nové bundle ID `dev.localnest.app`. `run_tests.sh`, `smoke*.sh`
   používají nová jména cest. Ad-hoc podpis jako dosud.
3. **Datové cesty:** konstanta pro adresář aplikace v jednom místě jádra
   (`Application Support/LocalNest`), cesta k runtime/bin/config/logům odvozená
   z ní. Migrace ze staré složky podle bodu 2 (přesun + přepis cest v configech).
4. **URL projektů:** výchozí suffix `.localnest` místo `.localdev`
   (v configu aplikace jako předvolba v dropdownu, §10.7 zadání; volitelné
   režimy URL z Fáze 4 zůstávají). Přepínač v GUI přepíše `server_name`
   v Nginx configu a reloadne. Staré adresy `*.localdev` přestanou po přepnutí
   fungovat — průvodce se na to zeptá předem, ne až po.
5. **MariaDB:** nové projekty `localnest_<slug>`; staré DB a účty beze změny.
   V GUI i CLI je v detailu projektu vždy vidět skutečné jméno DB projektu.
6. **Shimy a env:** `bin/php`, `bin/composer` a výstup `localnest env`
   používají nová jména; shim čte přednostně `LOCALNEST_*`, fallback
   `LOCALDEV_*`. Dokumentace pro agenty (`docs/CLI.md`) používá `localnest`,
   alias `localdev` je tam uvedený jako dočasný.
7. **Dokumenty v projektu:** `ZADANI.md` (titul, všechny výskyty), `DECISIONS.md`
   (nový záznam o přejmenování + odkaz sem), `README.cs.md`, případné další
   dokumenty a komentáře. Historické záznamy v `DECISIONS.md` se nepřepisují —
   nový záznam říká „od data X aplikace běží pod názvem LocalNest“.
8. **Testy:** všechny existující testy musí projít pod novými jmény (změny jen
   v názvech, ne v asercích). Golden files pro configy se přegenerují a agent
   ručně ověří diff — očekávaná změna je jen `.localdev` → `.localnest`,
   cesty a jména programů.

## 5. Co nesmí fáze přejmenování udělat

- Nesmí smazat ani poškodit data projektů, databáze ani stažené runtime.
- Nesmí zasáhnout do projektů v `~/Sites/dev/*` jinak, než aplikace sama
  spravuje při svém běhu (`.php-version`, volitelná nabídka přesunu
  `.localdev/` → `.localnest/`).
- Nesmí registrovat doménu ani za ni platit; nesmí zakládat účty.
- Nesmí zároveň měnit jiné chování (žádné nové funkce, žádný redesign).
  Fáze 3 (plné GUI) začíná až po ověření přejmenování uživatelem.

## 6. Kritéria dokončení (agent hlásí zvlášť)

- [ ] `build/LocalNest.app` se spustí, menu-bar a okno ukazují „LocalNest“.
- [ ] Migrace dat proběhla: stažené PHP verze a databáze z LocalDev éry běží
      pod LocalNest; žádná data se neztratila (ověřeno startem + dotazem do DB).
- [ ] CLI `localnest status --json` vrací stejné informace jako dříve `localdev`;
      alias `localdev` funguje.
- [ ] URL testovacího projektu je `hello.localnest` (nebo zvolený port) a vrací
      správnou PHP verzi; přepnutí verze projektu dál funguje bez restartu.
- [ ] `./run_tests.sh` zelené (minimálně stejný počet testů jako před přejmenováním),
      smoke test zelený.
- [ ] Všechny dokumenty v repozitáři používají LocalNest; `DECISIONS.md` má záznam.
- [ ] Agent uživateli zvlášť napíše: co se přejmenovalo, že data přešla beze ztráty,
      a zeptá se o schválení pokračování do Fáze 3.
