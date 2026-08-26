# Optimaze Images

A native macOS image optimizer that finds, per image, the smallest file that is still
**visually lossless**, measured with the SSIMULACRA2 perceptual metric. Drop images in, they
optimize automatically, done.

It does not use a fixed quality setting. For each image it runs an encoder competition and a
perceptual binary search over quality, converging on the smallest file whose SSIMULACRA2 score
still meets your target.

## Features

- **Frictionless**: the window is the drop zone. Drop one or many images, they process
  automatically. No viewer, no dialogs.
- **Perceptual optimization**: per-image binary search over encoder quality against a SSIMULACRA2
  target (default 90, visually lossless).
- **Encoder competition**: the smallest valid candidate wins.
  - JPEG: jpegtran (lossless) + mozjpeg (lossy)
  - PNG: oxipng (lossless) + pngquant (lossy)
  - GIF: gifsicle (lossless), SVG: oxvg (lossless minify)
  - "Modern formats" mode also tries AVIF (libaom `tune=iq`, 10-bit), JPEG XL, and WebP, switching
    format when it yields a smaller file at the same perceptual quality.
  - HEIC / TIFF / WebP / AVIF / JXL inputs are re-encoded to the best modern format (no same-format
    re-encoder is bundled for them).
- **Safe by design**: never produces a larger file; validates every result (decodable, dimensions
  preserved, real transparency preserved) before writing; overwrites originals atomically.
- **Output**: overwrite in place (default), sibling `.min` copy, or a fixed folder.
- **Batch**: bounded-concurrency processing (no CPU oversubscription), cancel, completion
  notification, drag finished files out to Finder.
- **Folder watching**: watch chosen folders and auto-optimize images dropped into them; existing
  files are left untouched, only new ones are processed.
- **SVG safety**: SVG minification (oxvg) can make semantic changes a byte check cannot verify, so
  SVGs are never overwritten in place; a sibling copy is written instead.

## Architecture

```
App/            SwiftUI app (drop zone, job list, Settings)
Sources/
  OptimizerCore/  Headless, testable core (no UI):
    ProcessRunner     Process exec abstraction (faked in tests)
    ImageProbe        Single source of truth for image properties (ImageIO)
    EncoderAdapter    One adapter per engine binary
    ImageOptimizer    Competition + perceptual binary search + safe write
    MetricService     SSIMULACRA2 via ssimulacra2_rs (decodes both sides to sRGB PNG)
    OutputWriter      Atomic overwrite / suffix / folder
    Validator         "Never silently damage" guard
Engines/          Bundled engine binaries (built by scripts/fetch-binaries.sh)
docs/plans/       Design plan
```

The core has no UI dependency and is fully unit-testable without the real binaries (via a fake
`ProcessRunner`); integration tests drive the real engines and self-skip if they are missing.

## Build

Requirements: macOS 15+, Xcode 26+, Rust (cargo), Homebrew,
[XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
# 1. Fetch/build the engine binaries into Engines/bin (+ dylibs into Engines/lib)
bash scripts/fetch-binaries.sh

# 2. Run the core tests
swift test

# 3. Generate and build the app
xcodegen generate
open OptimazeImages.xcodeproj      # then Run, or:
xcodebuild -project OptimazeImages.xcodeproj -scheme OptimazeImages build
```

## Engines

See [Engines/MANIFEST.md](Engines/MANIFEST.md) for versions, sources, and the dylib/bundling notes.
The engines are pulled from Homebrew + cargo. `scripts/make-release.sh` makes them self-contained
(bundles the full dylib closure, rewrites install names to `@rpath`), signs everything with
Developer ID + hardened runtime, and notarizes the app for distribution. Universal2 is still a
deferred distribution task (binaries are arm64-only).

## Status

Non-sandboxed, personal-use tool (32 tests green). Inputs: JPEG, PNG, GIF, SVG, HEIC, TIFF, WebP,
AVIF, JXL. Folder watching included. Deferred: jpegli, universal2 binaries, SVG render-based
verification. See `docs/plans/` and `Engines/MANIFEST.md`.

## License

MIT — see [LICENSE](LICENSE).

## Author

Rafael Alex — Designer & Developer from Fürth, Germany.
Websites, apps and AI tools, built by one person.
[rafaelalex.de](https://rafaelalex.de) · [@raaaf](https://github.com/raaaf)
