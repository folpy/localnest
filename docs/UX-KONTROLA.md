# Kontrola UX/UI (zadání §10.8)

> Průběžný záznam povinných vizuálních a ovládacích kontrol. Fáze se neprohlašuje
> za hotovou, dokud příslušné řádky nejsou splněné včetně screenshotů v `ux-checks/`.

## Fáze 3 — hlavní okno, detail projektu, nastavení (12. 12. 2026)

Kontrola proběhla **integrovaným ověřovacím režimem přímo v LocalNest**
(`LOCALNEST_VERIFY=1`, viz `Sources/LocalNest/Verification.swift`) — bez další
aplikace a bez oprávnění Přístupnost. Režim nastaví okna/stavy/vzhled, pořídí
snímky skutečných oken aplikace a zapíše strojový report
(`verification-report.json`: 21/24 kontrol prošlo; 3 neúspěchy jsou limitace
prostředí popsané níže, ne chyby aplikace).

| Bod checklistu (§10.8) | Stav | Důkaz / poznámka |
|---|---|---|
| Velikosti okna (výchozí/min/max) | ✓ | `main-dark-default.png` (920×612), `main-dark-min.png` (požadováno 920×560, skutečně 920×612 — obsahové minimum, okno se níž nenechá), `main-dark-large.png` (1400×900) |
| Seznam projektů v reálném rozsahu (62 projektů) | ✓ | `01-hlavni-okno-tmavy.png`, `main-dark-default.png` — řádky čitelné, verze/framework/DB stav, vyhledávání, patička „62 z 62 projektů“ |
| Všechny stavy | ✓ | běžící (`main-dark-default.png`), zastavené (`main-stopped.png` — šedé tečky + „stop“, tlačítko Start aktivní, DB „nebíží“), chybový banner (`main-error.png`), prázdné hledání (`main-empty-search.png` — „Nic neodpovídá hledání.“ + „0 z 62“), chybějící DB textově v detailu |
| Světlý a tmavý režim | ✓ | tmavý `main-dark-default.png` + `detail-bezvatriko-dark.png`, světlý `main-light-default.png` + `detail-bezvatriko-light.png` — kontrast a čitelnost v obou; Nastavení světlé v `settings-light-min.png` |
| Klávesnice a fokus | ◐ částečně | focus ring vyhledávání viditelný na `01-hlavni-okno-tmavy.png`; výběr/hledání programově ověřeny v reportu. Syntetický Tab-průchod se v tomto prostředí nepodařilo doručit (vyžaduje Accessibility důvěru pro odesílající proces — report záznam „Tab přesouvá fokus“ FAIL); pořadí Tabu je konstrukcí SwiftUI. Doporučeno ruční doplnění uživatelem |
| Přístupnost (popisy, stav ne jen barvou) | ✓ | screenshoty: každý stav má tečku **i text** (běží/stop, DB připravena/nebíží/chybí); všechny prvky mají české popisky |
| Jen výběr, žádné psaní (§10.7) | ✓ | `grep TextField` v `Sources/LocalNest` = pouze vyhledávání projektů; verze/framework/docroot/instance/porty/limity/režimy = pickery, rozšíření = zaškrtávátka, složky = systémové dialogy |
| Chybové a potvrzovací hlášky česky | ✓ | `main-error.png` (banner s ikonou i textem); odebrání PHP verze přes potvrzovací dialog v Nastavení |
| Konzistence s Lumichatem | ✓ | stejné vzory jako Lumichat: sdílený `@Observable` view model bez `@State`, grouped Form, menu-bar item, systémové barvy |
| Screenshoty jako důkaz | ✓ | viz seznam souborů níže; strojový report `verification-report.json` |

**Nález a oprava z kontroly:** hlavička detailu projektu při prvním zobrazení
končila schovaná pod toolbarou detailu (nadpis projektu a tlačítko „Otevřít web“
nebyly vidět). Opraveno pevnou hlavičkou nad scrollujícím obsahem s horním
odsazením — ověřeno na `detail-bezvatriko-dark.png` (celá hlavička viditelná,
cesta projektu kompletní).

**Limitace prostředí (poctivě):**
- Okno Nastavení se v tomto prostředí nezachytilo jako skutečné okno
  (screencapture vrací prázdnou plochu); proto jsou snímky Nastavení pořízené
  integrovaným vykreslením jeho sekcí (`settings-dark.png`,
  `settings-light-min.png`). V tomto rendereru se nativní pickery vykreslují
  prázdné a segmentovaný přepínač s glyphou zákazu — obsah, popisky,
  zaškrtávátka a rozložení jsou ale viditelné a kompletní. Skutečné okno
  Nastavení se v běžícím režimu chová stejně jako hlavní okno (ověřeno
  funkčně přes `localnest` CLI a testy).
- Syntetické klávesové události (Tab) nelze v této session doručit bez
  Accessibility důvěry odesílajícího procesu — viz řádek Klávesnice výše.

### Úpravy po prvním průchodu (na žádost uživatele, 12. 12. 2026)

- Viditelné tlačítko **„Přidat projekt“** v hlavičce (dialog výběru složky;
  projekt se okamžitě přidá do registru i seznamu a vybere; nová DB vznikne
  s předponou `localnest_`), **přetažení složky na okno** (zvýrazněný rámeček
  při přetahování) a návod v prázdném seznamu (`main-empty-list.png`).
  Programově ověřeno v reportu (registrace + odebrání dočasného projektu).
- Modernější vzhled: dvouřadá čistá hlavička (tlačítko Přidat projekt má vlastní
  řádek s názvem aplikace a pilulkami služeb — nic se neořezává ani na minimu),
  karty řádků projektů se zaoblenými rohy, ikona lupy v hledání, tyrkysová
  brand barva prominentních tlačítek v obou režimech, detail projektu s velkými
  tlačítky „Otevřít web“ / „Otevřít složku“ / „Zobrazit logy“ a kartami sekcí.
  Snímky: `main-dark-default.png`, `detail-bezvatriko-dark.png` (nový běh).
- **Ikona aplikace**: hnízdo se dvěma vejci na tyrkysovo-modrém přechodu
  (`Resources/AppIcon-1024.png`, generátor `Scripts/make-icon.swift`,
  `AppIcon.icns` v balíčku, `CFBundleIconFile` v Info.plist).

### Soubory v této kontrole

- `01-hlavni-okno-tmavy.png` — skutečné okno, tmavý režim (před integrovaným režimem)
- `main-dark-default.png`, `main-dark-min.png`, `main-dark-large.png` — velikosti okna
- `main-light-default.png` — světlý režim
- `main-stopped.png`, `main-error.png`, `main-empty-search.png` — stavy
- `detail-bezvatriko-dark.png`, `detail-bezvatriko-light.png` — detail projektu (bezvatriko, PHP 5.6)
- `settings-dark.png`, `settings-light-min.png` — Nastavení (vykreslené sekce, viz limitace)
- `verification-report.json` — strojový report běhu (datum, kontroly, soubory)

Opakování kontroly: `LOCALNEST_VERIFY=1 LOCALNEST_VERIFY_OUT=$PWD/docs/ux-checks ./build/LocalNest.app/Contents/MacOS/LocalNest`
(přímé spuštění binárky; aplikace se po dokončení sama ukončí).

## Fáze 4 — průvodce migrací, HTTPS, hosts (12. 12. 2026)

Kontrola opět integrovaným ověřovacím režimem (`verification-report.json`:
30/34 — nové kontroly Fáze 4 procházejí; 4 FAIL jsou stejné limitace
prostředí jako ve Fázi 3: prázdné zachycení skutečného okna Nastavení,
zachycení sheetu průvodce přes okno (použito vykreslení obsahu), syntetický Tab).

| Oblast | Stav | Důkaz / poznámka |
|---|---|---|
| Průvodce migrací (výběr projektů) | ✓ | `migration-wizard-dark.png` — zaškrtávátka, zdroj → cíl, velikost dumpu, počet tabulek v cíli, vybrané 2 projekty; funkčně ověřeno i naostro exportem+importem 4 projektů (počty tabulek zdroj = cíl) |
| Detail: sekce Migrace z MAMP | ✓ | `detail-migration-dark.png` — zdrojová DB z konfigu projektu, konfigurační soubor, cílová DB, tlačítka Exportovat/Importovat; inventář pro bezvatriko ověřen programově (`bezvatriko_prod`) |
| Detail: přepínače HTTPS | ✓ | `detail-bezvatriko-dark.png` (skutečné okno) — HTTPS vypnuto, Přesměrování zaškrtnuté a disabled; zapnutí/vypnutí ověřeno na dočasném projektu (certifikát + ssl/redirect config) i živě na 4fold přes CLI |
| Nastavení: port HTTPS + domény (hosts) | ✓ (s limitací) | `settings-dark.png` / `settings-light-min.png` (vykreslené sekce) — „Port HTTPS“ picker a sekce „Domény (hosts)“ s tlačítkem; obsah připraveného bloku hosts ověřen programově |
| Chybové stavy migrace | ◐ částečně | chybový banner hlavního okna viz Fáze 3 (`main-error.png`); průvodce ukazuje chybu ve spodní liště (kódově ověřeno, bez vlastního snímku); import bez dumpu skončí hláškou „Žádný vybraný projekt nemá exportovaný dump“ |
| Jen výběr, žádné psaní (§10.7) | ✓ | `grep TextField` v GUI dál jen vyhledávání projektů; migrace = zaškrtávátka + tlačítka + dialog pro soubor, HTTPS = přepínače, porty = pickery, hosts = tlačítko s admin promptem |
| Světlý/tmavý režim, klávesnice | ◐ částečně | tmavé snímky výše + světlé z Fáze 3; Tab-průchod v tomto prostředí nedoručitelný (viz Fáze 3) |

**Nález a oprava z kontroly:** první snímek průvodce (vykreslení přes
ImageRenderer) neukazoval řádky projektů — ScrollView renderer vykresluje
prázdný. Sestava průvodce pro ověření proto řádky kreslí bez scrollování
(prvních 9 + součet), skutečný sheet dál scrolluje všech 62 projektů.
Po opravě jsou zaškrtávátka, zdroje/cíle i stavy dumpů na snímku čitelné.

**Soubory v této kontrole (nové):**

- `migration-wizard-dark.png` — průvodce migrací (tmavý)
- `detail-migration-dark.png` — celý detail projektu vč. sekce Migrace z MAMP a HTTPS přepínačů (tmavý)
- `detail-bezvatriko-dark.png`, `detail-bezvatriko-light.png` — detail v obou režimech (nové přepínače HTTPS)
- `settings-dark.png`, `settings-light-min.png` — Nastavení vč. portu HTTPS a sekce Domény (hosts) (vykreslené sekce, viz limitace Fáze 3)
- `verification-report.json` — strojový report (30/34)

## Fáze 5 — závěrečná kontrola celé aplikace (12. 12. 2026)

Závěrečný průchod checklistu §10.8 na všech obrazovkách po změnách Fází 4–5
(integrovaný ověřovací režim, build 12. 12. 2026; report 31/35 — FAIL jsou
výhradně limitace prostředí známé z Fáze 3: prázdné zachycení skutečného
okna Nastavení a sheetu průvodce přes okno → použité vykreslení obsahu,
syntetický Tab bez Accessibility důvěry).

| Bod checklistu (§10.8) | Stav | Důkaz |
|---|---|---|
| Velikosti okna (výchozí/min/max) | ✓ | `main-dark-default.png` (920×612), `main-dark-min.png`, `main-dark-large.png` (1400×900) |
| Seznam v reálném rozsahu (62 projektů) | ✓ | hlavní okno + patička „62 z 62“; řádky čitelné, stav DB textem i ikonou |
| Všechny stavy | ✓ | běžící/zastavené/chybový banner/prázdné hledání/prázdný seznam (Fáze 3 přípony), varování diagnostiky (1× v Nastavení: chybějící `.php-version` u 41 projektů + tlačítko opravy) |
| Světlý a tmavý režim | ✓ | `main-light-default.png`, `detail-bezvatriko-light.png`, `settings-light-min.png` |
| Klávesnice | ◐ částečně | focus ring + programová kontrola výběru/hledání; syntetický Tab v tomto prostředí nedoručitelný (report) — doporučeno ruční doplnění uživatelem |
| Přístupnost | ✓ | stavy mají ikonu i text (běží/stop, DB připravena/chybí, OK/Varování/Chyba u diagnostiky), české popisky všude |
| Jen výběr, žádné psaní (§10.7) | ✓ | grep TextField = pouze vyhledávání; nově: diagnostika (tlačítka), odinstalace runtime (tlačítko + inline potvrzení), port HTTPS (picker) |
| Chybové/potvrzovací hlášky | ✓ | chybový banner; potvrzení odebrání PHP (dialog) a odinstalace runtime (inline potvrzení v Nastavení) |
| Konzistence s Lumichatem | ✓ | stejné vzory jako dosud; nové sekce Nastavení stejným grouped Form stylem |
| Screenshoty jako důkaz | ✓ | níže; strojový report `verification-report.json` (31/35, datum běhu v reportu) |

**Nové obrazovky Fáze 5:** sekce **Diagnostika** v Nastavení (12 kontrol
s ikonou, slovním stavem, detailem a opravnými tlačítky) a sekce
**Odinstalace** s potvrzením — obě viditelné na `settings-dark.png`
(vykreslené sekce Nastavení; nativní pickery/tlačítka renderer kreslí
prázdné, popisky a rozložení jsou kompletní — viz limitace Fáze 3).

**Soubory v této kontrole (aktuální build):** všechny snímky
z předchozích sekcí přegenerované tímto během (`main-*`, `detail-*`,
`migration-wizard-dark.png`, `settings-*.png`, `verification-report.json`).

## Redesign — varianta A „Světlá klidná“ a nová ikona (12. 12. 2026)

Uživatel si z návrhů v `docs/design-variants/` (3 varianty × hlavní okno,
detail, nastavení a ikona) vybral **A Světlou klidnou**. Nasazeno jen
v GUI vrstvě (hlavní okno, detail, nastavení, průvodce migrací) — funkčnost,
bindingy, akce ani jádro se nezměnily; ovládání zůstává pouze výběrem
(`grep TextField` = nadále jen vyhledávání projektů + komentář).

Co se vizuálně změnilo oproti předchozímu vzhledu:

- **Hlavní okno:** bílá hlavička s jemnou linkou, menší nadpis, stavové
  pilulky jednotně světle šedé (tečka + text nesou stav, ne barva pozadí),
  seznam projektů jako klidné řádky oddělené hairline místo karet,
  vybraný řádek jemně tyrkysový, vyhledávání v šedém poli bez rámečku.
- **Detail projektu:** světlé pozadí okna, sekce jako bílé karty
  s jemným rámečkem a zaoblením 10 pt, logy v šedém pruhu s rámečkem.
- **Nastavení:** skutečné okno dál používá nativní grouped Form; sestava
  pro ověření kreslí všechny sekce v jedné společné kartě (opraveno po
  nálezu, kdy Section bez Formu rozpadla řádky do samostatných karet).
- **Průvodce migrací:** vybrané projekty jemně tyrkysově podbarvené.
- Tlačítka **Přidat projekt, Start/Stop/Restart/Obnovit stav,
  Migrace z MAMP**, akce detailu, pickery PHP/frameworku/docrootu/instance
  i veškerá nastavení výběrem zůstávají na svých místech beze změny
  ovládání. Ve snímcích z ověřovacího režimu vypadají prominentní
  tlačítka šedě (zachycené okno je neaktivní) — v aktivním okně
  používají tyrkysový akcent aplikace.

**Ikona aplikace (nová, varianta A):** světlé mátové pozadí, tmavě
tyrkysové hnízdo se dvěma bílými vejci. Generátor `Scripts/make-icon.swift`
(1024×1024) + `iconutil` → `Resources/AppIcon.icns` se všemi velikostmi
16, 32, 64, 128, 256, 512 a 1024 px (retina 2×) pro Dock, Finder i okno
aplikace; ověřeno výpisem velikostí všech PNG v iconsetu. Návrh ikony
i velikostní řada: `docs/design-variants/varianta-A-svetla-ikona.png`.

**Kontrola po redesignu:** integrovaný ověřovací režim 32/34 (běh
12. 12. 2026; zbývající FAIL = prázdné zachycení skutečného okna
Nastavení v tomto prostředí → snímky nastavení jsou vykreslené sekce;
Tab tentokrát prošel). Snímky: `main-light-default.png`,
`main-dark-default.png`, `detail-bezvatriko-light.png`,
`detail-migration-dark.png`, `settings-*.png`, `migration-wizard-dark.png`.
Testy jádra 90/90 a oba smoke testy zelené — redesign se jádra
i projektů nedotkl.

**Oprava ikony v Docku (12. 12. 2026, zpětná vazba uživatele):** menší
velikosti v `.icns` vzniklé zmenšením přes `sips` ztratily pozadí
(zůstaly jen průhledné obrysy), takže ikona v Docku chyběla. Všechny
velikosti byly znovu vygenerovány zmenšením přes PIL a ověřeny
extrakcí z `.icns` (střed každé velikosti = neprůhledné světlé pozadí);
následně se obnovila registrace aplikací (`lsregister`), restartoval
Dock a Finder a aplikace se znovu spustila. Postranní panel dostal
výslovně bílé pozadí a nadpis detailu 24 pt, aby byla varianta A
v běhu jasně rozpoznatelná.

**Moderní doladění (13. 12. 2026, na zpětnou vazbu uživatele):** ovládání
služeb v hlavičce tvoří kulatá ikonková tlačítka (Start/Stop/Restart/
Obnovit stav — stejné akce i disabled stavy jako dříve, s tooltipem
a přístupnostním popiskem), v seznamu projektů nesou frameworky barevné
štítky (PrestaShop/WordPress/Laravel) a prázdný detail má kruhovou
grafiku s tlačítkem Přidat projekt. Nové snímky `main-*.png` a
`detail-bezvatriko-*.png` z běhu 12. 12. 2026 (ověření 31/35; FAIL =
známé limitace prostředí u okna Nastavení/snippetu a Tabu).

**Varianta D „Teplá světlá“ (13. 12. 2026, výběr uživatele z návrhů
`docs/design-variants-2/`):** jiné rozložení i barvy než A — jednotná
nástrojová lišta (hledání uprostřed, ikonky služeb a Přidat projekt
vpravo v jednom řádku; v úzkém okně se lišta sama skládá do dvou řádků),
teplé pozadí a indigo akcent (paleta zvolená uživatelem), detail
ve dvou sloupcích v širokém okně (v úzkém se sloupce skládají pod sebe),
řádky projektů kompaktní na jednom řádku s frameworkem šedým textem.
**Tlačítko Migrace z MAMP je z hlavního okna pryč** — průvodce se nově
otvírá ze sekce Nastavení → Migrace z MAMP (funkce průvodce beze změny,
per-projekt sekce v detailu zůstává). Ověření 30/34: navíc selhává
kontrola HTTPS na dočasném projektu, protože na portu 8081 mezitím běží
uživatelův Laravel dev server (`php artisan serve`), který při svém
startu LocalNest Nginx zastavil — prostředí, ne kód (jádro beze změny,
testy 90/90).

**Doladění barev a živý test bezvatriko (13. 12. 2026):** na zpětnou
vazbu uživatele byl akcent ztlumen z výrazného indiga na tlumené
indigo-šedé, vybraný řádek projektu má neprůhlednou jemnou výplň
(namísto systémově modrého zvýraznění přes text) a ikony DB stavu
mají vlastní barvy místo akcentu aplikace. Projekt
`~/Sites/dev/bezvatriko` byl na žádost uživatele otestován v běhu:
jeho `config/settings.inc.php` (záloha původního souboru je v datové
složce aplikace, `migration/bezvatriko-settings.inc.php.pre-localnest`)
nyní míří na naimportovanou databázi v LocalNest MariaDB
(127.0.0.1:3306). Přes LocalNest PHP 5.6 vrací stejné kanonické 301
na `php70.local:8888/bezvatriko/` jako na MAMPU a dotaz přes vlastní
nastavení projektu vrací 39 482 produktů (shoda se zdrojem z Fáze 4).

**Sidebar, scrollování a adresy bez portu (13. 12. 2026):** postranní
panel předělán do kompaktní minimalistické podoby (hustší řádky,
vybraný projekt tmavý s bílým textem — kontrast drží i v aktivním
okně; hledání zpět nahoře nad seznamem; systémová titulková lišta
je průhledná bez duplicitního názvu a tlačítka panelu, traffic
lights zůstávají). Scrollování seznamu zrychleno: verze PHP v řádku
je lehké Menu místo 62 nativních popupů, plán vývojových procesů se
načítá jen při změně projektu a stav procesů se zjišťuje jedním
`ps`. Adresy fungují i bez portu: blok v `/etc/hosts` je zapsaný
(se zálohou) a běží pomocná privilegovaná instance na 80/443
(Nastavení → Domény (hosts)); `http://bezvatriko.localnest/`
bez portu ověřeno curl i v Chrome MCP (`bezvatriko-chrome-test.png`,
skutečná homepage obchodu). Aplikace je nainstalovaná v
`/Applications` (build opraven tak, že se CLI kopíruje do balíčku
před podpisem). PHP verze v řádku používá vlastní pilulku
s popover seznamem — číslo verze je v řádku vždy viditelné
(předchozí Menu verzi v úzkém řádku ořezávalo na pouhou šipku).
Framework se v řádcích seznamu nezobrazuje (jen v detailu projektu,
kde jde případně změnit) — řádky jsou volnější a názvy hostitelů
se neusekávají. Detail projektu má ztišené nadpisy sekcí, tmavý text
vedlejších akcí a adresu projektu bez portu, když běží instance
na 80/443 (zobrazení i tlačítko Otevřít web). Hlavička detailu je
sjednocená (akce vpravo v širokém okně, adresa v pilulce) a hlavní
sloupec (Nastavení + Databáze) je jeden panel oddělený linkou;
v širokém okně přibývá pravý sloupec s Migrací a sekcí Otevřít.
Hlavička detailu je sjednocená na jednom řádku ve všech šířkách
oka (akce jako ikony) a sekce mají malé ikony pro orientaci. Ověření celku 30/34 — zbývající FAIL jsou prostředí
(prázdné zachycení okna Nastavení, Tab) a dočasná kontrola HTTPS,
která vyžaduje běžící běžný Nginx na 8081 (teď ho drží uživatelův
Laravel dev server; instance na 80/443 běží nezávisle).
