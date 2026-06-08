#!/usr/bin/env bash
#
# Assembles the engine binaries into Engines/bin.
#
# Phase 0 scope: ssimulacra2_rs + oxipng (built via cargo) and jpegtran/cjpeg (copied from a
# Homebrew mozjpeg install). Universal2 + standalone dylib bundling is a later (distribution)
# concern; for local development on this machine the Homebrew dylib paths resolve fine.
#
# Re-run any time; it is idempotent and skips work that is already done unless FORCE=1.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN_DIR="$REPO_ROOT/Engines/bin"
LIB_DIR="$REPO_ROOT/Engines/lib"
mkdir -p "$BIN_DIR" "$LIB_DIR"

# Resolve the Homebrew prefix once (avoid spawning `brew` per dylib).
BREW_PREFIX="$(brew --prefix 2>/dev/null || echo /opt/homebrew)"

log() { printf '\033[1m[fetch-binaries]\033[0m %s\n' "$*"; }

have() { [[ -x "$BIN_DIR/$1" && "${FORCE:-0}" != "1" ]]; }

# --- Rust-built engines ---------------------------------------------------------
build_cargo() {
  local crate="$1" binname="$2"
  shift 2
  if have "$binname"; then
    log "skip $binname (already present)"
    return
  fi
  log "cargo install $crate -> $binname"
  # Extra args (e.g. --no-default-features) passed through after the binary name.
  cargo install "$crate" --root "$REPO_ROOT/Engines" --force "$@" >/dev/null
  # cargo places the binary in Engines/bin already (--root/bin).
  if [[ ! -x "$BIN_DIR/$binname" ]]; then
    log "ERROR: expected $BIN_DIR/$binname after building $crate"
    exit 1
  fi
}

# ssimulacra2_rs default-links vapoursynth (video); we only need still-image scoring.
build_cargo "ssimulacra2_rs" "ssimulacra2_rs" --no-default-features
build_cargo "oxipng"         "oxipng"
build_cargo "oxvg"           "oxvg"            # SVG optimizer (lossless XML minify)

# --- Homebrew-provided engines (copied, with their @rpath dylibs) ----------------
# The binaries use LC_RPATH @loader_path/../lib, so copying their @rpath dylibs into
# Engines/lib makes them self-contained relative to Engines/bin.
bundle_dylibs() {
  local binary="$1"
  otool -L "$binary" | awk '/@rpath\// { print $1 }' | while read -r dep; do
    local base="${dep#@rpath/}"
    [[ -f "$LIB_DIR/$base" && "${FORCE:-0}" != "1" ]] && continue
    # Resolve the dylib from common Homebrew lib locations.
    local found=""
    for cand in "/opt/homebrew/lib/$base" "/opt/homebrew/opt/mozjpeg/lib/$base" "$BREW_PREFIX/lib/$base"; do
      [[ -f "$cand" ]] && { found="$cand"; break; }
    done
    if [[ -n "$found" ]]; then
      log "bundle dylib $base"
      cp -L "$found" "$LIB_DIR/$base"   # -L dereferences the symlink to the real file
    else
      log "WARN: dylib $base for $(basename "$binary") not found; runtime may fail"
    fi
  done
}

# Copy a binary from an explicit source path to Engines/bin under destname, bundling its dylibs.
copy_path() {
  local src="$1" destname="$2"
  if [[ ! -x "$src" ]]; then
    log "WARN: $src not found. Skipping $destname."
    return
  fi
  if ! have "$destname"; then
    log "copy $destname from $src"
    rm -f "$BIN_DIR/$destname"
    cp "$src" "$BIN_DIR/$destname"
    chmod u+w "$BIN_DIR/$destname"
  else
    log "skip $destname binary (already present)"
  fi
  bundle_dylibs "$src"
}

copy_brew() {
  local name="$1"
  copy_path "$(command -v "$name" || true)" "$name"
}

# jpeg-turbo (lossless re-optimize)
copy_brew "jpegtran"
# mozjpeg cjpeg (keg-only): trellis-quantized lossy JPEG for Phase 2. Overwrites the
# jpeg-turbo cjpeg with the better mozjpeg one.
copy_path "/opt/homebrew/opt/mozjpeg/bin/cjpeg" "cjpeg"
# WebP / AVIF / JXL (encoders + decoders for the metric)
copy_brew "cwebp"
copy_brew "dwebp"
copy_brew "avifenc"
copy_brew "avifdec"
copy_brew "cjxl"
copy_brew "djxl"
# Lossy PNG, GIF
copy_brew "pngquant"
copy_brew "gifsicle"

log "done. Binaries in $BIN_DIR:"
ls -la "$BIN_DIR"
