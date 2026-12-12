# Kontrola UX/UI (zadání §10.8)

> Průběžný záznam povinných vizuálních a ovládacích kontrol. Fáze se neprohlašuje
> za hotovou, dokud příslušné řádky nejsou splněné včetně screenshotů v `ux-checks/`.

## Fáze 3 — hlavní okno, detail projektu, nastavení (12. 12. 2026)

Stav: **hlavní okno ověřeno na screenshotu (tmavý režim)**; detail, nastavení,
velikosti oken, zastavený stav, prázdné hledání a klávesnice čekají na
povolení Přístupnosti pro pomocný nástroj Uiprobe (viz „Blokace“). Aplikace je
spuštěná (`build/LocalNest.app`), stack běží.

| Bod checklistu (§10.8) | Stav | Poznámka |
|---|---|---|
| Velikosti okna (výchozí/min/max) | ⏳ čeká | výchozí 920×612 ověřena na screenshotu; min/max po povolení Uiprobe |
| Seznam projektů v reálném rozsahu (62 projektů) | ✓ screenshot `01-hlavni-okno-tmavy.png` | řádky čitelné, verze/framework/DB stav u každého projektu, vyhledávání funguje (62 z 62), scrolluje se |
| Všechny stavy (prázdný seznam, chybějící runtime, běžící/zastavené služby, selhání, probíhající instalace, chyba validace configu) | ◐ částečně | běží stav ověřen; zastavený/prázdný/chybový po povolení Uiprobe |
| Světlý a tmavý režim | ◐ tmavý ✓ | tmavý na screenshotu v pořádku (kontrast, čitelnost); světlý se u běžícího okna neprojevil — ověřit po restartu aplikace ve světlém režimu |
| Klávesnice a fokus | ◐ částečně | focus ring vyhledávání je viditelný; systematický Tab-průchod po povolení Uiprobe |
| Přístupnost (popisy, stav ne jen barvou) | ✓ screenshot + kód | tečka + text (běží/DB připravena), české popisky u všech prvků |
| Jen výběr, žádné psaní (§10.7) | ✓ ověřeno v kódu i na obrazovce | jediné textové pole = hledání projektů |
| Chybové a potvrzovací hlášky česky | ✓ kód | chybový banner v záhlaví; destruktivní akce (odebrání PHP verze) přes potvrzovací dialog |
| Konzistence s Lumichatem | ✓ konstrukcí + vzhledem | stejné vzory: sdílený `@Observable` view model bez `@State`, grouped Form, menu-bar item, české texty |
| Screenshoty jako důkaz | ◐ částečně | hlavní okno ano (`ux-checks/01-hlavni-okno-tmavy.png`); detail/nastavení/stavy po povolení Uiprobe |

**Nález z hlavního okna:** žádné ořezávání ani překrývání při výchozí velikosti;
dlouhé názvy projektů (např. `bezvatriko-vlastni-texty`) se vejdou, dropdowny
verzemi nepřetékají, stavové texty mají i textovou podobu. Titulní lišta okna
opakuje název „LocalNest“ vedle tlačítka sidebaru — projev NavigationSplitView,
akceptovatelné.

### Blokace: Přístupnost pro automatizaci GUI

Nahrávání obrazovky už funguje (atribuce přes iTerm, v jehož session agent
běží — ověřeno ancestry procesu). **Přístupnost se ale povoluje per binární
soubor**, takže dočasné nástroje v agentí session nejsou důvěryhodné
(`AXIsProcessTrusted() == false`) a kliky/klávesy macOS zahazuje.
Pro dokončení kontroly proto vznikl stabilní pomocník
`Scripts/Uiprobe/main.swift` → `build/Uiprobe.app`
(bundle `cz.localnest.uiprobe`, stejná sada funkcí: okna, klik, psaní,
klávesy, resize). Po jeho povolení agent projede detail, Nastavení,
min/max velikost, zastavený stav, prázdné hledání, světlý režim
(a restart aplikace ve světlém režimu) a klávesnici.

Přesný postup pro uživatele (jednorázově):
1. Nastavení systému → Soukromí a zabezpečení → **Přístupnost** → tlačítko **+**.
2. V dialogu klávesami Cmd+Shift+G zadat cestu
   `/Users/michal/Sites/dev/localdev/build/Uiprobe.app` a potvrdit.
3. Zapnout přepínač u **Uiprobe** a napsat agentovi „hotovo“.

Po povolení agent pořídí zbývající screenshoty do `docs/ux-checks/`, projde
uživatelské úkoly myší/klávesnicí a tento záznam doplní o nálezy a opravy.
Teprve pak se Fáze 3 označí za hotovou podle §10.8.
