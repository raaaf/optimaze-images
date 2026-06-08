# Plan-Log: Perceptual Image Optimizer

Datum: 2026-06-08
Plan: docs/plans/2026-06-08-image-optimizer.md

## Ablauf
- Greenfield, kein Codebase-Scan moeglich.
- Scoping vorab via 3 AskUserQuestion-Runden: Stack (SwiftUI native), Sandbox (nein), Format-Strategie (beide Modi), Qualitaets-Regler (ein Slider), Engines (gebuendelte Binaries).
- Kernidee: perzeptuelle Qualitaetssteuerung (SSIMULACRA2) + Binary-Search ueber Encoder-Quality + Encoder-Wettbewerb.

## Challenge (5 Dimensionen)
- 34 rohe Concerns -> 20 nach Dedupe.
- Konvergent (mehrere Perspektiven): Binary-Search-Performance, nicht-monotone Encoder, ssimulacra2-Binary-Verfuegbarkeit, In-Place-Datenverlust, Slider-Verstaendlichkeit.
- 1-14 eingearbeitet, 15 (Ordner-Beobachter) als Future.

## Evaluation
- Noten: Vollstaendigkeit 4, Reihenfolge 5, Aufwand 3, Risiken 4, Umsetzbarkeit 5.
- 3 Verbesserungen eingearbeitet: Score-Cache nach Phase 2, JobLog, ImageProbe/MetricService-Abgrenzung. Plus Binary-Update-Notiz, Aufwandshinweis.

## Was gut lief
- Detailliertes Initial-Argument liess viele Verstaendnisfragen weg.
- Korrektheits-Invarianten (Chroma/Alpha/ICC/Bit-Tiefe/Animation) waren der wertvollste Challenge-Output, alle aus Risk-Dimension.

## Naechster Schritt
- Phase 0: Xcode-Projekt + fetch-binaries.sh (mozjpeg, oxipng, ssimulacra2 via Rust-Crate) + ProcessRunner + Smoke-Test.
