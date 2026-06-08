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

## Dylibs (Engines/lib + DYLD fallback)

Homebrew binaries link dylibs via `LC_RPATH = @loader_path/../lib`. `fetch-binaries.sh` bundles the
direct dylibs into `Engines/lib`; transitive deps resolve at runtime via
`DYLD_FALLBACK_LIBRARY_PATH` (`/opt/homebrew/lib`, `/opt/homebrew/opt/mozjpeg/lib`), set by
`SystemProcessRunner`. This means the app currently **requires Homebrew on the machine** (fine for a
personal tool). Full standalone bundling (install_name_tool rewrite of all transitive deps) is the
distribution-phase task.

## Deferred / open

- **jpegli** (`cjpegli`): not shipped in Homebrew jpeg-xl; add later by building libjxl tools.
- **SVG (oxvg)**: crate is at 0.0.5 (alpha, library-first), no stable CLI; deferred.
- **Universal2**: current binaries are arm64 only. For distribution, `lipo` arm64 + x86_64.
- **Standalone dylib bundling**: rely on DYLD fallback for now; rewrite rpaths for distribution.
