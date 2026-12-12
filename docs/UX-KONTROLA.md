# Kontrola UX/UI (zadání §10.8)

> Průběžný záznam povinných vizuálních a ovládacích kontrol. Fáze se neprohlašuje
> za hotovou, dokud příslušné řádky nejsou splněné včetně screenshotů v `ux-checks/`.

## Fáze 3 — hlavní okno, detail projektu, nastavení (12. 12. 2026)

Stav: **kód hotový, vizuální kontrola čeká na oprávnění k nahrávání obrazovky**
(viz „Blokace“ níže). Aplikace je spuštěná (`build/LocalNest.app`), stack běží.

| Bod checklistu (§10.8) | Stav | Poznámka |
|---|---|---|
| Velikosti okna (výchozí/min/max) | ⏳ čeká na screenshot | nelze ověřit bez oprávnění |
| Seznam projektů v reálném rozsahu (62 projektů) | ⏳ čeká na screenshot | registry načítá 62 projektů (ověřeno přes CLI), vyhledávání je jediné textové pole v celé aplikaci |
| Všechny stavy (prázdný seznam, chybějící runtime, běžící/zastavené služby, selhání, probíhající instalace se zrušením, chyba validace configu) | ◐ kód hotový | prázdný seznam, chybějící DB a chybový banner jsou implementované; vizuální průchod chybí |
| Světlý a tmavý režim | ⏳ čeká na screenshot | použity systémové barvy (controlBackgroundColor apod.) |
| Klávesnice a fokus | ⏳ čeká na ověření | pořadí Tabu je konstrukcí SwiftUI; nelze projít bez přístupu k oknu |
| Přístupnost (popisy, stav ne jen barvou) | ✓ kód | stavy kombinují tečku s textem (Běží/Stop, DB připravena/chybí); všechny ovládací prvky mají české popisky |
| Jen výběr, žádné psaní (§10.7) | ✓ ověřeno v kódu | `grep TextField` v `Sources/LocalNest` = pouze vyhledávání projektů; verze/framework/docroot/porty/limity/rozšíření/instance = pickery, přepínače, zaškrtávátka, systémové dialogy |
| Chybové a potvrzovací hlášky česky | ✓ kód | chybový banner v záhlaví; destruktivní akce (odebrání PHP verze) přes potvrzovací dialog |
| Konzistence s Lumichatem | ✓ konstrukcí | stejné vzory: sdílený `@Observable` view model bez `@State`, grouped Form v Nastavení, menu-bar item, české texty |
| Screenshoty jako důkaz | ⏳ blokováno | viz níže |

### Blokace: oprávnění k nahrávání obrazovky

`screencapture` i `osascript` (System Events) v agentí session vracejí chybu
oprávnění (TCC). Pro dokončení vizuální kontroly je potřeba na tomto Macu povolit:

1. **Nastavení systému → Soukromí a zabezpečení → Nahrávání obrazovky** —
   zapnout pro aplikaci, ve které agent běží (podle toho, odkud se zadává:
   Terminal / iTerm / OpenCode — když je v seznamu vícero, zapnout všechny tři).
2. Stejně pro **Přístupnost** (Accessibility) téže aplikace — pro ověření oken/fokusu.

Po povolení pořídí agent screenshoty (hlavní okno, detail projektu, Nastavení,
chybový stav; světlý/tmavý režim) do `docs/ux-checks/`, projde uživatelské úkoly
myší/klávesnicí a tento záznam doplní o nálezy a opravy. Teprve pak se Fáze 3
označí za hotovou podle §10.8.
