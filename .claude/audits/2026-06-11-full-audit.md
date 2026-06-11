# Full Audit — 2026-06-11

Scope: 11/11 dimensions selected (SELECTED_DIMENSIONS = architecture, security, performance,
code_quality, seo, a11y, typography, ui_design, ux, animation, docs_sync). SEO skipped at dispatch:
categorically N/A for a native macOS app with no web surface. Mode: SINGLE (30 Swift source files).
Effort: xhigh (1 round + forced cross-reference pass). Second audit; the 2026-06-08 baseline plus the
two post-audit perf commits (encoder prune, incremental watcher) were the priority re-check targets.

## Findings & fixes

### Fixed (data safety / correctness — folder watcher)
- `fileKey` keyed on `lastPathComponent` + mtime + size, so identical files in different watched
  folders collided in the global `seen` set and got silently skipped. Now keyed on full `url.path`.
  (WatchManager.swift, security/correctness, high)
- Overlapping debounce tasks: `scheduleProcess` reset its task slot to nil *before* `processPending`,
  so events arriving during processing spawned a second overlapping task. Reset moved to after
  processing, with an explicit reschedule if new events queued during the run. (WatchManager.swift,
  code-quality, medium)

### Fixed (performance)
- `processPending` stat-ed each file twice per event (once for the symlink/regular guard, once in
  `fileKey`). Coalesced into a single `resourceValues` call passed through to `fileKey`.
  (WatchManager.swift, perf, medium)

### Fixed (UX)
- Watched-folder optimize failures were swallowed in an empty `catch`, leaving the user with no
  signal. The catch now updates `lastActivity` with the file name. (WatchManager.swift, high)
- Output mode "In einen Ordner speichern" with no folder chosen silently falls back to copies next to
  the originals (`currentOutputDestination` -> `.suffix("min")`). Added a visible caption in Settings
  explaining this until a folder is picked. (SettingsView.swift, high)
- Results view was a dead-end: once any job existed, the only way back to the drop zone was to
  relaunch. Added a "Leeren" button (shown when idle) + `OptimizeModel.reset()`. (ContentView.swift /
  OptimizeModel.swift, high)

### Fixed (a11y / animation)
- Drop-zone scale + targeting animation and the drop↔results view swap now respect
  `accessibilityReduceMotion`; the swap is also animated for non-reduced-motion users.
  (ContentView.swift, animation/a11y, high)
- ProgressView got an `accessibilityLabel`; the summary text is marked `.updatesFrequently` as a
  live region. (ContentView.swift, a11y, high)
- Folder icon in the watched-folders rows marked `accessibilityHidden` (was read redundantly).
  (SettingsView.swift, a11y, minor)

### Fixed (code quality / docs)
- `MetricService` score upper bound `100.5` (repeated twice) extracted to a named
  `scoreUpperBound` constant. (MetricService.swift, minor)
- CLAUDE.md "Key types" list completed: added `EngineLocator`, `ImageDecoder`, and `LosslessOptimizer`
  (test-only primitive). (docs-sync, minor)

## Rejected (false positives — verified against code, not bugs)
- `optimizeWatched` hardcodes `.overwrite`: by design. The watcher optimizes in place; Settings states
  "die Datei wird ersetzt". Not a missing output-mode handoff.
- `LosslessOptimizer` flagged as dead: used by `CoreTests` + `IntegrationTests`. Kept (global rule:
  no deletion of pre-existing code without explicit ask).
- `seen.insert` post-optimize "redundant": not redundant. Line 137 inserts the pre-write key, line 147
  the post-write key (new mtime+size) to suppress FSEvents from our own in-place write.
- `defer { Task { await gate.release() } }` "slot leak": `release()` always runs; the `Task{}` exists
  only because `defer` bodies cannot `await`.
- SVG `<svg`/`</svg` substring check "weak": acceptable sanity guard; SVG is never overwritten in place.
- MetricService fallback float parser: defense-in-depth only, already bounded by `scoreUpperBound`.

## Accepted (not bugs to fix now)
- `FileJobLog` opens/closes a `FileHandle` per log line: intentional append-safety across two optimizer
  instances (UI + watcher) writing one debug log. Micro-cost on a debug-only path.
- Watcher re-process guard uses the literal `.min` suffix rather than the configurable suffix key:
  moot while the watcher always overwrites (never creates suffixed files).
- Carry-overs from 2026-06-08 still accepted: `fetch-binaries.sh` no checksum pinning; gate limit =
  activeProcessorCount; ImageProbe premultiplied-RGB classifier heuristic; output folder stored as a
  plain path (non-sandboxed); modern-formats overwrite two-step replace window.

## Open points
- None. The prior perf deferrals (competitionSet early-exit, watcher incremental scan, ImageDecoder
  buffer reuse — issues #1-#4) are all CLOSED.

Result: 32 core tests green; OptimizerCore + App (xcodebuild) build clean.

## Manual test plan

1. Launch the app. Drop zone shows; VoiceOver reads "Ablagebereich für Bilder". Drag a JPEG over it:
   icon scales up and accent border appears (no motion if System Reduce Motion is on).
2. Drop 3-4 mixed images (JPEG/PNG + one unsupported, e.g. .txt). Results list appears (animated swap;
   none if Reduce Motion). Unsupported file shows "nicht unterstützt".
3. While processing, confirm the spinner + "Abbrechen" show; VoiceOver announces the progress label and
   the running summary updates.
4. After completion, the footer shows a "Leeren" button. Click it: list clears, view returns to the
   drop zone. Drop again to confirm a fresh batch works (totals reset, not accumulated).
5. Click "Abbrechen" mid-batch on a large drop: in-flight + queued jobs end as "abgebrochen"
   (grey minus), not red error.
6. Settings → "In einen Ordner speichern" without choosing a folder: the caption "Solange kein Ordner
   gewählt ist, werden Kopien neben den Originalen abgelegt." is visible. Optimize a file → confirm a
   `.min` copy lands next to the original. Then pick a folder → confirm output goes to that folder.
7. Settings → output mode "Originale ersetzen", quality "Empfohlen": optimize a photo, confirm the
   original is replaced and still opens, dimensions unchanged.
8. Settings → "Ordner automatisch überwachen": enable, add a folder. Drop a new image into that folder
   in Finder → it is auto-optimized in place; a notification fires; `lastActivity` updates.
9. Copy a large image slowly (or a half-written file) into the watched folder → it is not optimized
   until the copy settles (stability guard).
10. Drop two different images with the SAME name from two different watched folders → both get
    processed (no cross-folder key collision).
11. Put a file that cannot be improved into the watched folder → `lastActivity` shows
    "<name>: nicht verarbeitet" (failure surfaced, not silent).
12. Remove a watched folder via the minus button → monitoring stops; VoiceOver reads
    "Ordner <name> entfernen".
13. Drop an SVG → confirm a `.min.svg` sibling is created and the original SVG is never overwritten.
14. Toggle macOS Dark Mode → drop zone, results list, and Settings remain legible (semantic colors).
15. Quit and relaunch with watching enabled → watched folders persist; existing files are not touched.
