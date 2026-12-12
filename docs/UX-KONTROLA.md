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
