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

### Blokace: oprávnění k nahrávání obrazovky (ověřeno 12. 12. 2026)

Uživatel oprávnění zapnul, ale `screencapture` i `osascript` (System Events)
dál vracejí chybu oprávnění. Příčina podle ancestry procesu této session:
shell → opencode-pty → opencode → fish/zsh → login → **iTermServer →
iTerm.app**. Oprávnění tedy musí mířit na **iTerm** (ne na OpenCode desktop,
který v řetězci není). Přesný postup pro uživatele:

1. **Nastavení systému → Soukromí a zabezpečení → Screen Recording**
   (Nahrávání obrazovky): zapnout **iTerm**.
2. Stejně v sekci **Accessibility** (Přístupnost): zapnout **iTerm**.
3. **Úplně restartovat iTerm** (Cmd+Q a znovu otevřít) — oprávnění se u
   běžícího iTermu často projeví až po restartu. Restart uzavře i tuto
   agentní session; po opětovném spuštění stačí napsat
   „pokračuj ve vizuální kontrole Fáze 3“ a naváže se zde.

Po povolení pořídí agent screenshoty (hlavní okno při výchozí/minimální/max.
velikosti, detail projektu, Nastavení, chybový a prázdný stav; světlý/tmavý
režim) do `docs/ux-checks/`, projde uživatelské úkoly myší/klávesnicí a tento
záznam doplní o nálezy a opravy. Teprve pak se Fáze 3 označí za hotovou
podle §10.8. (Mezitím oprava stability portu MariaDB při restartu —
vlastní běžící služba se už při výběru portu nepovažuje za cizí obsazení.)
