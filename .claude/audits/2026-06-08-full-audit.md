# Full Audit — 2026-06-08

Scope: 11/11 dimensions (user-selected). Mode: SINGLE (43 source files). Effort: xhigh.
Focus: code added since the pre-push audit (folder watcher, SVG path, decode-only formats,
beginner-friendly UI), plus a UI/UX/a11y pass on the SwiftUI views.

## Findings & fixes

### Fixed (data safety — folder watcher)
- Symlink escape: watcher could follow a symlink out of the folder and overwrite its target → now
  skips symlinks and non-regular files.
- Half-written files: an in-progress copy could be optimized mid-write → added a stat-twice
  stability check before processing.
- `stopAll` did not cancel pending debounce tasks → a wake into a cleared baseline re-processed all
  files. Now cancels debounce tasks.
- `fileKey` rounded mtime to whole seconds (collisions) → now full sub-second mtime + file size.
- `@Sendable` capture of `self` on the monitor queue → weak capture moved inside the MainActor Task.

### Fixed (correctness / core)
- SVG validity check strengthened (require `<svg` and `</svg`).
- Reference-decode failure now logged before the lossy path is skipped.

### Fixed (performance)
- MetricService created+deleted a temp dir per score call (up to ~24/image) → reuses the job's
  scratch dir.

### Fixed (a11y / UX)
- VoiceOver labels on the job rows and the watched-folder remove button.
- Distinct `.cancelled` job status (was red/`.failed`, indistinguishable from real errors).
- Drop zone now has a "Dateien auswählen…" button (keyboard/no-drag alternative) + a11y label/hint.
- Decorative icons marked `accessibilityHidden`; file names get a `.help` tooltip.
- Results list capped (`maxHeight 420`) so the window scrolls instead of growing unbounded.
- "Engines fehlen" dev text replaced with a user-facing message.
- Raw error dumps mapped to plain-language strings.
- Real (hidden) labels on the Settings pickers.

### Fixed (script)
- `brew --prefix` resolved once instead of per dylib.

## Open points (tracked as GitHub issues)
- competitionSet has no early-exit: decode-only inputs run up to 4 encoders × 6 iterations with no
  pruning once a clear winner emerges.
- Watcher re-lists the whole directory on every FSEvent (O(N)); fine for small folders.
- ImageDecoder allocates a full CGContext per decode; a reusable buffer would cut allocation churn.

## Accepted (not bugs)
- `fetch-binaries.sh` has no checksum pinning (personal tool, own brew/cargo).
- Gate limit = activeProcessorCount is fine: encoders run sequentially within a job and are
  single-threaded, so no real oversubscription.

Result: 32 tests green, app builds.
