## Trends (Stand 2026-06-11)

| Metrik | Wert |
|---|---|
| Audits total | 2 |
| Critical-Trend (letzte 3) | 0 → 0 (stabil, alle Funde inline gefixt) |
| Important-Trend (letzte 3) | 0 → 0 (stabil) |
| Top-Kategorie (letzte 5) | Folder-Watcher Data-Safety/Concurrency (9x: 5+4) |
| Avg Findings/Audit | 13.5 (17, 10) |

**Wiederkehrer (>=3 Audits):**
- Noch keiner ueber die 3-Audit-Schwelle. Starker 2-Audit-Wiederkehrer (Beobachtung): Folder-Watcher
  Data-Safety/Concurrency/Silent-Failure. Bei naechstem Audit Schwelle erreicht → dann Guideline-Pflicht.

---

# Audit Learning Log

Dieses Log wird automatisch nach jedem Audit aktualisiert.

---

## Retro — 2026-06-08 — main (full-audit)

### Statistik
- Erster Audit im Projekt — noch keine Pattern-Erkennung ueber mehrere Audits moeglich

### Baseline
- Critical: 0, Important: 0, Minor: 0 (alle gefundenen Punkte direkt gefixt)
- Gefixt: 5 Data-Safety (Watcher), 2 Core/Correctness, 1 Performance, 8 a11y/UX, 1 Script = 17 Fixes
- 11/11 Dimensionen abgedeckt, SINGLE mode, 43 Files, xhigh
- Offen (als GitHub Issues #1/#2/#4): competitionSet early-exit, Watcher inkrementeller Scan, ImageDecoder Buffer-Reuse
- Akzeptiert (keine Bugs): fetch-binaries.sh ohne Checksum-Pinning, Gate-Limit = activeProcessorCount

### Beobachtung (erstes Audit, informativ)
- Dominantes Thema: Data-Safety um In-Place-Overwrite (Raster validiert, SVG copy-only, Watcher jetzt symlink/stability-guarded). Bei kuenftigen Audits beobachten, ob das wiederkehrt → Kandidat fuer eigene Guideline.
- 3 Performance-Punkte bewusst deferred statt gefixt → bei naechstem Audit pruefen, ob noch offen.

---

## Retro — 2026-06-11 — main (full-audit)

### Statistik
- Audits insgesamt im Projekt: 2
- Haeufigste Finding-Kategorie: Folder-Watcher Data-Safety/Concurrency (9x ueber 2 Audits: 5 + 4)
- Durchschnittliche Findings pro Audit: 13.5 (17 + 10)
- SINGLE mode, 30 Files, xhigh, 1 Runde + Cross-Reference-Pass, 10/11 Dimensionen (SEO N/A fuer Native-App)

### Was lief gut
- Fix-Followthrough: alle Perf-Deferrals aus 2026-06-08 (competitionSet early-exit, inkrementeller Watcher-Scan, ImageDecoder Buffer-Reuse) sind nachweislich CLOSED. Keine vergessenen Open Points.
- Saubere False-Positive-Disziplin: 6 Kandidaten gegen den Code verifiziert und mit Begruendung verworfen (optimizeWatched .overwrite by design, LosslessOptimizer test-used, gate-release defer, seen post-insert, SVG-Substring-Check, MetricService-Fallback).
- Cross-Reference-Pass hat die kategorienuebergreifende fileKey-Kollision (Security + Correctness) bestaetigt.

### Was lief schlecht
- Der Watcher wurde bereits 2026-06-08 mit 5 Data-Safety-Fixes geprueft, trotzdem blieben 4 weitere Bugs (fileKey-Kollision cross-folder, ueberlappende Debounce-Tasks, Doppel-stat, geschluckte Fehler) bis 2026-06-11 unentdeckt. Der erste Audit hat die Concurrency-/Cross-Folder-Faelle des Watchers nicht vollstaendig durchdacht.

### Was hat gefehlt
- Bis dato keine `suppressions.json` — akzeptierte Carry-overs (checksum-pinning, gate-limit) wurden in jedem Audit erneut als Kandidaten aufgeworfen. In diesem Audit angelegt (.claude/audits/suppressions.json, 6 Eintraege).

### Erkannte Patterns
- Folder-Watcher Data-Safety/Concurrency/Silent-Failure: dominantes wiederkehrendes Thema, 5 Fixes 2026-06-08 + 4 Fixes 2026-06-11 (2 von 2 Audits, konzentriert in WatchManager/FolderMonitor).
- a11y/UX auf SwiftUI-Views: konstanter Nebenstrom (8 Fixes Audit 1, 3 Audit 2) — VoiceOver-Labels, Reduce-Motion, Dead-Ends.

### Vorgeschlagene Verbesserungen (Backlog — beim naechsten Audit zur Umsetzung anbieten)
- [x] guidelines/data-safety.md (neu): WatchManager/FolderMonitor-Checkliste — fileKey muss `url.path`-eindeutig sein (cross-folder), keine ueberlappenden Debounce-Tasks, jeder `catch` muss ein User-Signal (lastActivity) setzen, stat-Coalescing, Stability-Guard vor Verarbeitung. Begruendung: 9 Watcher-Fixes ueber 2 von 2 Audits. (applied 2026-09-03: guidelines/native-mobile.md section XVIII)
- [x] performance-auditor.md / architecture-Agent: bei FSEvent-/Watcher-Code gezielt nach Concurrency-Reentrancy (Debounce-Task-Overlap, doppelte stat-Reads) suchen — in Audit 1 uebersehen. (applied 2026-09-03: guidelines/native-mobile.md section XVIII)
