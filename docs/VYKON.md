# Výkon — měření a srovnání s MAMP baseline

Měřeno na tomto Macu 12. 12. 2026 (Fáze 5), teplý stav, mediány z opakovaných
běhů. Baseline MAMPU je z Fáze 0 (`DECISIONS.md` §4, stejný stroj).

## Cíle ze zadání (§12) vs. naměřeno (LocalNest)

| Metrika | Cíl | LocalNest (12. 12. 2026) |
|---|---|---|
| Studený start stacku (runtime nainstalované) | < 10 s | **3,5 s** (stop 1,9 s měřeno zvlášť) |
| TTFB hello-world (`hello-php` fixture) | typicky < 20 ms | **0,6 ms** (medián 10 běhů) |
| Přepnutí PHP verze projektu kliknutím/CLI | řádově sekundy, bez restartu stacku | **~1 s** (5.6 ↔ 8.3 přes CLI) |
| Klidová spotřeba CPU procesů stacku | ~0 % | **0,0 %** (nginx, oba FPM pooly, MariaDB) |
| Import velkého dumpu | — (baseline položka) | kaufbauer-ps92: dump 353 MB importován za ~44 s (Fáze 4); bezvatriko: 3,8 GB za ~5,4 min |

## Srovnání s MAMP baseline (Fáze 0, teplá)

| Projekt | MAMP TTFB medián (Fáze 0) | LocalNest (Fáze 5) |
|---|---|---|
| hello-world / redirect | ps16 redirect 39 ms* | hello-php TTFB 0,6 ms |
| bezvatriko (celá homepage po follow) | 964 ms (200) | 1,1 ms — **pozor:** odpověď je zatím chybová stránka DB připojení, protože konfigurace projektu ještě míří na MAMP (sladění DB configu je ruční krok, viz `MIGRATION-Z-MAMP.md`) |
| 4fold (WordPress homepage) | ~1029 ms (200) | 0,9 ms — táž poznámka jako výše (DB-error stránka do sladění configu) |
| kaufbauer-ps92 | redirect 67 ms | 1,0 ms — táž poznámka |

\* Pro srovnání byl 12. 12. 2026 znovu změřen MAMP redirect ps16:
medián 3,1 ms (5 běhů, `php56.local:8888`).

**Poctivý závěr:** stack samotný (start, hello-world, přepnutí verze, klid)
hluboko pod cíli zadání. Plné srovnání TTFB zástupných projektů „jablko vs.
jablko“ půjde udělat až po jednorázovém sladění DB konfigurací projektů
na LocalNest (aplikace je sama needituje a projekty se bez schválení
uživatele nemění) — do té doby weby přes LocalNest vracejí DB-chybové
odpovědi a jejich TTFB se s plnými MAMP stránkami neporovnává.

## Nastavení ovlivňující výkon (aktuální výchozí)

- FPM pooly: `pm = dynamic` dle spike ve Fázi 0 (volitelné v Nastavení:
  ondemand/dynamic/static).
- OPcache zapnutý; u PHP 5.6 s `optimization_level=0` (optimizer vlastního
  buildu padal, ověřeno crash reportem ve Fázi 2).
- Nginx: `sendfile on`, `tcp_nopush on`, gzip, statické soubory `expires 1h`,
  limity uploadů 256 MB sladěné s PHP profilem.
- Reload po změně nastavení: přegenerování configů + `nginx -t` + reload;
  při chybě validace zůstává poslední platný config.
