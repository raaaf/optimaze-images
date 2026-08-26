# Engine Binaries

Produced by `scripts/fetch-binaries.sh` into `Engines/bin` (and dylibs into `Engines/lib`).
These are build artifacts and are gitignored; re-run the script to recreate them.

## Current set (Phases 0-4)

| Binary | Version | Source | Role |
|---|---|---|---|
| ssimulacra2_rs | 0.5.2 | `cargo install ssimulacra2_rs --no-default-features` (rust-av) | Perceptual metric. `--no-default-features` drops the vapoursynth (video) link. |
| oxipng | 10.1.1 | `cargo install oxipng` | Lossless PNG. |
| jpegtran | jpeg-turbo 3.1.4.1 | Homebrew | Lossless JPEG re-optimize. |
| cjpeg | **mozjpeg 4.x** | Homebrew (keg-only) | Lossy JPEG (trellis quantization). |
| pngquant | 3.0.3 | Homebrew | Lossy PNG (palette). |
| cwebp / dwebp | libwebp 1.6.0 | Homebrew | WebP encode / decode. |
| avifenc / avifdec | libavif 1.4.2 (aom 3.14.1) | Homebrew | AVIF. aom defaults to `tune=iq` for stills in this build; we encode 10-bit. |
| cjxl / djxl | libjxl 0.11.2 | Homebrew | JPEG XL. |
| gifsicle | 1.96 | Homebrew | Lossless GIF (-O3). |
| oxvg | 0.0.5 | `cargo install oxvg` | Lossless SVG minify. |

## Dylibs (Engines/lib, self-contained)

`fetch-binaries.sh` bundles the direct `@rpath` dylibs into `Engines/lib`.
`scripts/make-release.sh` then makes the tree fully self-contained: it copies the complete
transitive Homebrew dylib closure into `Engines/lib` and rewrites every `/opt/homebrew` install
name to `@rpath` (binaries: `LC_RPATH = @loader_path/../lib`, dylibs: `@loader_path`). After that,
no Homebrew is needed at runtime. `SystemProcessRunner` still sets `DYLD_FALLBACK_LIBRARY_PATH`
as a dev-time fallback for freshly fetched, not-yet-rewritten binaries (ignored by hardened-runtime
builds, where rpath resolution alone applies).

## Deferred / open

- **jpegli** (`cjpegli`): not shipped in Homebrew jpeg-xl; add later by building libjxl tools.
- **Universal2**: current binaries are arm64 only. For distribution, `lipo` arm64 + x86_64.
