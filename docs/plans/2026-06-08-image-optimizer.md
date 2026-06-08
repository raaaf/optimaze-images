# Plan: Perceptual Image Optimizer (Mac, native SwiftUI)

Status: v6 final + UMGESETZT (Phasen 0-4 implementiert, 24 Tests grün, App baut). SVG/jpegli/Universal2 zurückgestellt (siehe Engines/MANIFEST.md).
Datum: 2026-06-08
Ziel: Persönliches Mac-Tool zur Bildoptimierung, das Optimage.app und alle anderen schlägt. Kern ist nicht "kleiner machen", sondern **pro Bild die kleinste Datei finden, die noch visually lossless ist**, gemessen mit einer modernen perzeptuellen Metrik.

---

## 1. Entscheidungen (bereits geklärt)

| Thema | Entscheidung |
|---|---|
| Tech-Stack | Native SwiftUI + AppKit, Swift 6, macOS 15+ (Xcode 26.5) |
| Engines | Gebündelte CLI-Binaries, ausgeführt via `Process` |
| Sandbox | **Nicht sandboxed** (persönliches Tool, voller Dateizugriff, Process-Exec frei) |
| Format-Strategie | **Zwei Modi**: "Sicher" (Format behalten) und "Maximal" (bestes Format wählen) |
| Qualitäts-Regler | **Ein Slider** mit gutem Default (~SSIMULACRA2 90, visually lossless), in Preferences |
| UX | **Frictionless**: Drop → läuft automatisch → fertig. Kein Viewer, kein Vergleich, keine Dialoge. Volle Optimierung läuft im Hintergrund (Speed = keine Klicks, nicht weniger Qualität) |
| Output | **Default: Original überschreiben** (Temp→Validieren→atomar), einstellbar auf Suffix-Kopie / Ordner |
| Lizenz | Egal (privat), also GPL-Tools wie pngquant/gifsicle erlaubt |

---

## 2. Das Alleinstellungsmerkmal: die Metrik-Pipeline

Das ist der Teil, der über "besser als alle anderen" entscheidet. Alles andere ist Standard.

### Kernschleife pro Bild (Encoder-Wettbewerb + Binary-Search)

```
Eingabe: Originalbild O, Ziel-Score T (z.B. SSIMULACRA2 = 90), Modus
1. Kandidaten-Encoder bestimmen (je nach Modus & Quelltyp):
   - Modus "Sicher": nur Encoder die O-Format erhalten
   - Modus "Maximal": alle sinnvollen Ziel-Encoder
2. Für jeden Encoder E:
   a. Binary-Search über den Quality-Parameter [qmin..qmax]:
      - encode O mit q → Kandidat C
      - decode C → C' (Pixel)
      - score = SSIMULACRA2(O_pixels, C')
      - score >= T  → q runter (kleiner gehen geht noch)
      - score <  T  → q rauf (zu aggressiv)
      - konvergiere auf kleinstes q mit score >= T
   b. Ergebnis: (E, q*, dateigröße, score)
3. Sieger = kleinste Dateigröße über alle E mit score >= T
4. Falls Sieger >= O.size → Original behalten (keine Verschlechterung)
```

### Warum das gewinnt

- **SSIMULACRA2** statt altem Butteraugli/SSIM: korreliert nachweislich besser mit menschlicher Wahrnehmung. Score-Skala: 100 = perfekt, 90 = "sehr hohe Qualität, kaum unterscheidbar", 70 = "akzeptabel".
- **Pro Bild optimiert** statt globalem Quality=80: ein flächiges Logo braucht q=95 für Score 90, ein Foto vielleicht q=55. Fixe Werte verschenken auf der einen Seite Größe, ruinieren auf der anderen Qualität.
- **Encoder-Wettbewerb**: dasselbe Ziel-Score, kleinste Datei gewinnt. Im Maximal-Modus schlägt AVIF/JXL bei Fotos JPEG oft um 30-50%.

### Lossless-Pfad (kein Score nötig)

Für PNG/SVG/GIF-lossless und JPEG-lossless-Repack gibt es keine Qualitätsfrage, nur "kleinste verlustfreie Repräsentation":
- PNG: `oxipng -o max --zopfli` (deckt den zopflipng-Vorteil großteils ab; ECT als optionaler Maximal-Modus-Wettbewerber, Gewinn marginal) (+ `pngquant` nur wenn Slider Verlust erlaubt)
- JPEG: `jpegtran` lossless re-encode (Huffman-Optimierung, progressive)
- SVG: `oxvg`
- GIF: `gifsicle -O3`

Der Slider entscheidet, ob der Lossy-Pfad überhaupt betreten wird: ganz links = nur lossless, sonst lossless + lossy und das kleinere Ergebnis gewinnt.

### Performance: Encoder-Vorauswahl statt Brute-Force

Alle Encoder × 6-8 Iterationen pro Bild ist zu teuer (500 Bilder = Stunden). Stattdessen:
- `ImageProbe` klassifiziert via Farbanzahl/Entropie/Alpha: **Foto** vs. **Grafik/Screenshot** vs. **bereits-komprimiert**.
- Pro Klasse nur **Top 2-3 Encoder-Kandidaten** statt aller (Foto → jpegli/mozjpeg/AVIF/JXL; Grafik → PNG-Pfade/WebP-lossless).
- Harte Iterations-Grenze (max. 6) + kluge Startwerte je Klasse.
- Score-Cache pro (Datei-Hash, Encoder, q), damit Re-Runs mit anderem Ziel-Score nicht neu encoden.

### Binary-Search-Robustheit (nicht-monotone Encoder)

Score(q) ist bei AVIF/JXL **nicht streng monoton** (Tile-/Rate-Control-Dellen). Reine Bisection pendelt. Daher:
- Score-Verlauf pro Encoder speichern, bei Score-Regression auf letzten validen `q` zurücksetzen.
- Harte Iterations-Obergrenze, danach bestes bisher gefundenes Ergebnis mit `score >= T`.
- Toleranzband um `T` (z.B. ±1.0 SSIMULACRA2), sonst Endlos-Pendeln.

### Korrektheits-Invarianten (sonst lautloser Schaden trotz gutem Score)

Der Score allein garantiert nicht "kein Schaden". Vor jedem Lossy-Ergebnis erzwingen:
- **Farbraum:** Referenz und Kandidat vor dem Score auf **sRGB normieren** (ICC anwenden). Nicht-sRGB ohne Normierung → Score lügt.
- **Chroma:** Bei Grafik/Text (synthetische Kanten) Chroma-Subsampling **hart 4:4:4**, nie 4:2:0 (Score sieht Chroma-Artefakt an Kanten nicht).
- **Alpha:** Hatte Quelle Alpha, muss Output Alpha haben. Nach Decode Pixeltiefe/Alpha prüfen, sonst verwerfen.
- **Dimensionen:** Referenz und dekodierter Kandidat müssen exakt gleiche Maße haben (Sub-Pixel-Crop bei ungeraden Dimensionen), sonst croppen vor Score.
- **Bit-Tiefe/Farbmodell:** 16-bit-PNG und CMYK-JPEG erkennen → für Lossy entweder sauber nach 8-bit sRGB konvertieren oder Lossy ablehnen (nur lossless).
- **Animation:** Animated GIF/APNG/WebP erkennen → Lossy-Metrik-Pfad blocken, nur an animationsfähige Lossless-Encoder (gifsicle, cwebp-anim) geben.

---

## 3. Architektur

### Schichten

```
┌─ UI (SwiftUI) ────────────────────────────────────────┐
│  DropZone · FileQueueView · BeforeAfterView · Settings │
└───────────────────────────────────────────────────────┘
┌─ App-Layer (Swift, @Observable) ──────────────────────┐
│  OptimizationCoordinator  (Queue, Concurrency, Cancel) │
│  JobModel  (state machine pro Datei)                   │
└───────────────────────────────────────────────────────┘
┌─ Core (Swift, plattformunabhängig testbar) ───────────┐
│  Optimizer       — Kernschleife §2                     │
│  MetricService   — SSIMULACRA2 (Binary-Wrapper)        │
│  EncoderRegistry — je Encoder ein Adapter              │
│  ImageProbe      — Format/Dimensionen/Alpha erkennen   │
│  JobLog          — persistentes Log je Job             │
└───────────────────────────────────────────────────────┘
┌─ Engine-Layer (Process-Wrapper um Binaries) ──────────┐
│  cjpegli cjpeg jpegtran oxipng pngquant cwebp avifenc  │
│  cjxl djxl gifsicle oxvg + ssimulacra2_rs + decoders   │
└───────────────────────────────────────────────────────┘
```

### Encoder-Adapter (Protokoll)

```swift
protocol EncoderAdapter {
    var id: EncoderID { get }
    var outputFormat: ImageFormat { get }
    func canEncode(from: ImageFormat, alpha: Bool) -> Bool
    var qualityRange: ClosedRange<Int>? { get }   // nil = lossless-only
    func encode(input: URL, quality: Int?, to output: URL) async throws
}
```

Jeder Adapter kapselt die CLI-Argumente eines Binaries. Neuer Encoder = neuer Adapter, sonst nichts. Encoder werden **einzeln single-threaded** (`--threads 1` o.ä.) aufgerufen, Parallelität steuert nur der Coordinator (siehe Concurrency).

### ProcessRunner (Testbarkeit + Lifecycle)

Kein Adapter ruft `Process` direkt. Stattdessen ein Protokoll, das in Tests durch ein Fake ersetzt wird (Core-Schicht ist ohne Binaries unit-testbar):

```swift
protocol ProcessRunner {
    func run(_ executable: URL, args: [String], timeout: Duration) async throws -> ProcessResult
}
```

Pflichten der echten Implementierung:
- Argumente **ausschließlich als `[String]`-Array** (nie Shell-Interpolation) → keine Injection über Dateinamen.
- `process.terminate()` in `defer`, `try Task.checkCancellation()` vor/nach `waitUntilExit` → keine Zombies bei Abbruch.
- Timeout pro Aufruf (hängende Encoder killen).
- Alle Temp-Pfade UUID-basiert, Aufräumen via `defer { try? FileManager.removeItem }`.

### MetricService

```swift
struct MetricService {
    // Dekodiert beide Bilder zu PNG/PPM (falls nötig) und ruft ssimulacra2
    func score(reference: URL, distorted: URL) async throws -> Double
}
```

Wichtig: Distorted muss zuerst **dekodiert** werden (AVIF/JXL/WebP → Pixel), damit der Encoder-interne Verlust gemessen wird, nicht nur Container-Unterschiede. Decoder: `djxl`, `avifdec`, `dwebp`, ImageIO für Rest. MetricService normiert beide Seiten auf sRGB/8-bit und gleicht Dimensionen an (siehe Korrektheits-Invarianten §2).

**Abgrenzung ImageProbe ↔ MetricService:** `ImageProbe` ist die **einzige** Quelle für Bild-Eigenschaften (Format, Dimensionen, Alpha, Bit-Tiefe, Farbraum/ICC, Animation, Foto-vs-Grafik-Klasse). MetricService und Optimizer lesen diese Eigenschaften **aus dem Probe-Ergebnis**, nie selbst erneut aus der Datei. So gibt es eine konsistente Wahrheit und keine doppelte Metadaten-Logik.

### JobLog (Debug-Pfad)

Jeder Job schreibt eine Zeile pro Encoder-Versuch (Pfad, Encoder, q, Score, Größe, Sieger ja/nein, Dauer) in ein persistentes Log unter `~/Library/Application Support/<App>/jobs.log`. Ohne das ist ein still falsch berechneter Score nicht diagnostizierbar.

### Concurrency

- Swift Concurrency (`TaskGroup`), N parallele Jobs.
- **Kein Oversubscribe:** Encoder laufen single-threaded, daher N = `activeProcessorCount`. Liefe ein Encoder multithreaded, wäre N × Encoder-Threads = N² Threads → N entsprechend drosseln.
- Pro Job läuft die Binary-Search sequentiell, mehrere Dateien parallel.
- Abbruch via `Task.cancel()` → laufende `Process` werden terminiert (`terminate()` im `defer`).
- Pause = Coordinator stoppt das Nachfüllen der TaskGroup.

---

## 4. Engines beschaffen & bündeln

Versionen Stand Juni 2026, in `fetch-binaries.sh` pinnen:

| Binary | Quelle | Version | Anmerkung |
|---|---|---|---|
| cjpeg, jpegtran | mozjpeg | 4.1.1 (2021) | Upstream ruht, aber Stand der Technik für mozjpeg |
| **cjpegli** | libjxl (jpegli) | aus 0.11.2 | **neuer JPEG-Encoder, kleiner als mozjpeg bei standard-kompatiblem JPEG** |
| oxipng | cargo | 10.1.1 | lossless PNG |
| pngquant | brew/build | 3.0.3 | lossy PNG-Quantisierung |
| cwebp, dwebp | libwebp | 1.6.0 (Jul 2025) | WebP enc/dec |
| avifenc, avifdec | libavif | 1.4.2 (Mai 2026) | **gegen libaom `--tune=iq` + 10-bit bauen, siehe unten** |
| cjxl, djxl | libjxl | 0.11.2 (Feb 2026) | noch 0.x, "evaluation", enthält CVE-Fixes |
| gifsicle | build | 1.96 (Feb 2025) | GIF |
| **oxvg** | cargo | aktuell | SVG (ersetzt das **archivierte** svgcleaner; Single-Binary, SVGO-kompatibel) |
| **ssimulacra2_rs** | rust-av/ssimulacra2 | aktuell | **die Metrik-CLI**, primärer Build-Pfad |

Hinweise:
- **ssimulacra2_rs** (Crate aus `rust-av/ssimulacra2`) ist das Herzstück. libjxl bündelt das ssimulacra2-CLI nicht zuverlässig → der Rust-Build ist der primäre Pfad. Früh in Phase 0 absichern.
- **jpegli** kommt als zusätzlicher JPEG-Encoder in den Wettbewerb (auch im Sicher-Modus, Output bleibt valides JPEG). Echter Größengewinn gegenüber mozjpeg.
- **avifenc braucht ein AV1-Backend.** Für **Standbild-Qualität** ist Stand 2026 **libaom mit `--tune=iq`** (image quality) und **10-bit-Encoding** die Spitze, nicht SVT-AV1: die psychovisuellen Gewinne von SVT-AV1-PSY (Entwicklung eingestellt) sind in libaoms `tune=iq` eingeflossen. SVT-AV1 ist schneller, libaom-tune=iq liefert die kleinere Datei bei gleicher Wahrnehmungsqualität → für ein Offline-Batch-Tool libaom wählen. 10-bit auch bei 8-bit-Quelle reduziert Banding.
- **svgcleaner ist archiviert** (letztes Release 2018) → durch **oxvg** ersetzt. Da SVG erst Phase 4, niedrige Priorität.
- **libjxl 0.x** ist offiziell "evaluation grade". Für privaten Maximal-Modus-Output okay, aber kein Stabilitätsgarant; Version pinnen und CVE-Updates verfolgen.

- Build-Skript `scripts/fetch-binaries.sh`: holt/baut alle Binaries, `lipo` zu universal2, legt sie nach `Engines/bin/`.
- Ad-hoc codesignen (`codesign -s -`), da nicht sandboxed kein Notarisierungs-Zwang.
- Binaries als "Copy Files" Build-Phase ins App-Bundle (`Contents/Resources/bin/`).
- Versionen + Lizenzen in `Engines/MANIFEST.md` dokumentieren.

---

## 5. Sicherheit der Originaldateien (Datenverlust vermeiden)

Der frictionless Flow überschreibt **standardmäßig in-place** (wie ImageOptim). Das ist nur akzeptabel mit striktem Sicherheits-Flow:
- **Temp → Validieren → atomar ersetzen:** Ergebnis erst in Temp schreiben, dann prüfen (dekodierbar, Score am Ziel, Dimensionen + Alpha + Farbraum erhalten). Nur bei bestandener Validierung das Original via atomarem `replaceItemAt` ersetzen. Schlägt irgendein Check fehl → Original bleibt, Datei wird als Fehler markiert.
- **Nie verschlechtern:** wird die Datei nicht kleiner, Original unangetastet, Status "schon optimal".
- **Output einstellbar** (Preferences): Überschreiben (Default) / Suffix-Kopie (`bild.min.jpg`) / fester Ausgabeordner.
- EXIF/ICC: standardmäßig ICC behalten (Farbtreue!), EXIF-Orientierung anwenden, restliche Metadaten optional strippen (Setting). Nicht aggressiv per Default Farbprofile wegwerfen.

---

## 6. UI / UX

Leitprinzip: **frictionless.** Bild(er) reinziehen → läuft automatisch → fertig. Kein Vergleich, kein Viewer, keine Bestätigungsdialoge im Normalfall. Ein einziges Fenster.

- **Das Fenster IST die DropZone.** Drop startet sofort automatisch (kein "Start"-Button). Mehrfach-Drop möglich, Dateien hängen sich an die laufende Queue an.
- **Kompakte Ergebnis-Liste** statt Tabelle mit vielen Spalten: pro Datei eine Zeile (kleines Thumbnail, Name, `alt → neu (−x %)`, Status-Icon: läuft/fertig/optimal/Fehler). Beim Laufen ein schlanker Fortschritt.
- **Top-Zeile:** Gesamt-Ersparnis live ("12 Dateien, 8,4 MB → 3,1 MB, −63 %"). Das ist das einzige "Wow"-Feedback, das es braucht.
- **Kein Before/After-Viewer.** Vertrauen kommt aus der "nie verschlechtern + Score am Ziel"-Garantie, nicht aus visuellem Vergleich.
- **Einstellungen im Hintergrund** (Preferences `⌘,`, nicht im Hauptflow): Output-Ziel (Überschreiben/Suffix/Ordner), Modus (Sicher/Maximal), Qualitäts-Slider mit beschrifteten Zonen ("Perfekt / Visually Lossless / Web / Aggressiv"), Metadaten strippen. Gute Defaults, damit man nie reinschauen muss.
- **Fertig-Signal:** dezente macOS-Notification bei Abschluss größerer Batches; bei kleinen Drops reicht die Liste.
- Fehler-Zeile klickbar → zeigt Grund (aus JobLog). Drag-out der fertigen Datei möglich.

---

## 7. Phasen (jede lauffähig)

Scope-Straffung: JPEG + PNG zuerst bis zur vollen Metrik-Pipeline. WebP/AVIF/JXL erst danach, GIF/SVG zuletzt. Kein Before/After-Viewer. Frictionless Flow (Drop → auto → fertig) von Anfang an.

### Phase 0 — Gerüst & Engine-Infrastruktur — ✅ ERLEDIGT (2026-06-08)
- SPM-Package `OptimizerCore` (headless testbar) + xcodegen-App (`project.yml`), non-sandboxed entitlement.
- `scripts/fetch-binaries.sh`: ssimulacra2_rs + oxipng via cargo, jpegtran/cjpeg aus Homebrew inkl. dylib-Bundling (`Engines/lib`).
- `ProcessRunner`-Protokoll + Fake, `EngineLocator`, `EncoderAdapter` + `JpegtranAdapter`, `MetricService`, `LosslessOptimizer`.
- **Verify bestanden:** 10/10 Tests grün (8 ohne Binaries via Fake, 2 echte Integration). App baut (BUILD SUCCEEDED), gebündelte jpegtran verkleinert JPEG (27122→22496 B), gebündelte ssimulacra2 scored 100.0 lossless / 66.9 bei q40.
- **Hinweis:** jpegtran/cjpeg stammen aus jpeg-turbo, nicht mozjpeg. Lossless jpegtran ist äquivalent; echtes mozjpeg + jpegli kommen in Phase 2 (lossy). Binaries sind arm64-only (universal2 später).

### Phase 1 — Frictionless Flow + Lossless-Pipeline
- **Fenster = DropZone**, Drop startet automatisch, kompakte Ergebnis-Liste, Top-Zeile Gesamt-Ersparnis.
- JPEG-lossless (jpegtran) + PNG-lossless (oxipng), `ImageProbe` (Format, Dimensionen, Alpha, Bit-Tiefe, Animation, Foto-vs-Grafik).
- **Output-Sicherheits-Flow:** Temp → Validieren → atomar ersetzen (Default Überschreiben), einstellbar auf Suffix/Ordner.
- **Verify:** JPEG+PNG droppen → laufen ohne Klick durch, werden kleiner, bei Überschreiben atomar ersetzt; bei "nicht kleiner" bleibt Original bytegleich; ImageProbe klassifiziert Test-Set korrekt.

### Phase 2 — Metrik-Pipeline (das Herzstück)
- MetricService mit **sRGB-Normierung + Dimensions-Angleich + Alpha-Check**, Decoder-Wrapper.
- Optimizer-Binary-Search für JPEG (**jpegli + mozjpeg im Wettbewerb**) + PNG (pngquant), inkl. **Monotonie-Guard + Iterations-Limit + Toleranzband**.
- **Score-Cache** (Datei-Hash, Encoder, q) → Slider-Re-Tune ohne Neu-Encode. (Bewusst hier, nicht erst in Phase 5: ohne Cache ist jedes Nachjustieren sofort schmerzhaft.)
- **JobLog** schreiben (Debug-Pfad ab dem ersten echten Score).
- Qualitäts-Slider (beschriftete Zonen) → Ziel-Score. Chroma 4:4:4 für Grafiken. 16-bit/CMYK-Sonderbehandlung.
- **Verify:** Test-Set (Foto, Logo, Screenshot) → jedes erreicht Ziel-Score ±Toleranz, Größe deutlich unter fixem q=80; Logo bekommt höheres q als Foto (Adaptivität); Bild mit Alpha behält Alpha; Nicht-sRGB-Bild wird korrekt bewertet.

### Phase 3 — Weitere Encoder + Maximal-Modus
- WebP, AVIF, JXL Adapter + Decoder. Encoder-Vorauswahl per ImageProbe-Klasse (Top 2-3, nicht alle).
- Modus-Umschalter Sicher/Maximal (Preferences).
- **Verify:** Maximal-Modus auf Foto-Set schlägt Sicher-Modus in Größe bei gleichem Score; Output dekodierbar; nicht-monotoner Encoder pendelt nicht.

### Phase 4 — Batch, Concurrency, Robustheit, Politur
- Parallele TaskGroup (kein Oversubscribe), Abbruch (terminate im defer), Temp-Cleanup, Fehlerbehandlung pro Datei, große Batches, Notification.
- GIF (gifsicle), SVG (oxvg), Animations-Erkennung → Lossless-Pfad.
- Metadaten-Optionen, Fehler-Detail aus JobLog, Drag-out fertiger Dateien.
- **Verify:** 500-Datei-Batch läuft stabil, Abbruch sauber ohne Zombies/Temp-Leaks, ein kaputtes File bricht nicht den Batch.

---

## 8. Risiken & offene Punkte (verbleibend)

Die meisten ursprünglichen Risiken sind jetzt in §2/§3 als konkrete Maßnahmen verankert (Korrektheits-Invarianten, Monotonie-Guard, ProcessRunner, ssimulacra2 via Rust-Crate). Offen bleibt:

- **Universal-Binaries**: alle Engines müssen arm64 liefern; x86_64 optional. Build-Skript robust halten, Versionen in `MANIFEST.md` pinnen.
- **JXL/AVIF Thumbnails**: für die kompakte Liste reichen kleine Thumbnails; ImageIO dekodiert AVIF/JXL meist, sonst Decoder→PNG-Fallback. (Kein Viewer mehr, daher unkritisch. Decode für die Score-Messung ist davon unberührt und bleibt Pflicht.)
- **Score-Determinismus in Tests**: avifenc/cjxl nicht deterministisch → Integrationstests mit fixen `--effort`/`--speed`-Flags und Toleranzband (±0.5), nie exakte Bytegröße asserten.
- **ssimulacra2-Skala-Kalibrierung**: Mapping Slider-Zone → Score-Schwelle muss an echten Bildern justiert werden (offener Tuning-Schritt in Phase 2).
- **Binary-Update-Strategie**: libjxl/libwebp/mozjpeg bekommen regelmäßig CVEs. `fetch-binaries.sh` mit gepinnten, leicht anhebbaren Versionen; gelegentliches manuelles Refresh als Wartungsroutine einplanen.
- **Aufwand**: Phase 2 ist die dickste (MetricService + Binary-Search + alle Invarianten korrekt), realistisch ~2 Wochen Solo. Phasen 0/1 je wenige Tage.

---

## 9. Future (nicht MVP, bewusst zurückgestellt)

- **Ordner-Beobachter / Automation**: auto-optimize auf neu hinzugefügte Dateien (FSEvents), Batch-Rename-Regeln, evtl. Shortcuts-Integration. Größter Workflow-Hebel nach MVP.
- Video-Optimierung, PDF-Optimierung.
- Windows/Linux, Sandbox/App-Store, Finder-Extension/Sketch.
