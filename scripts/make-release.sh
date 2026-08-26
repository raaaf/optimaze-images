#!/usr/bin/env bash
#
# Builds a distributable OptimazeImages.app: makes the bundled engines self-contained
# (no Homebrew paths), signs everything with Developer ID + hardened runtime, builds a
# Release app, and notarizes + staples it if a notarytool keychain profile exists.
#
# Usage:
#   bash scripts/make-release.sh
#
# One-time notarization setup (interactive, asks for an app-specific password
# from https://account.apple.com):
#   xcrun notarytool store-credentials optimaze-notary \
#     --apple-id a@rafaelalex.de --team-id 9LA5969PJ2

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN_DIR="$REPO_ROOT/Engines/bin"
LIB_DIR="$REPO_ROOT/Engines/lib"
DIST_DIR="$REPO_ROOT/build/dist"
DERIVED="$REPO_ROOT/build/ReleaseDerivedData"

IDENTITY="Developer ID Application: Rafael Alex (9LA5969PJ2)"
TEAM_ID="9LA5969PJ2"
NOTARY_PROFILE="${NOTARY_PROFILE:-optimaze-notary}"

log() { printf '\033[1m[make-release]\033[0m %s\n' "$*"; }

# --- 1. Self-contained engines ---------------------------------------------------
# Copy the full Homebrew dylib closure into Engines/lib, then rewrite every
# /opt/homebrew reference to @rpath so nothing on the target Mac needs Homebrew.

brew_deps() { otool -L "$1" | awk 'NR>1 && $1 ~ /^\/opt\/homebrew\// { print $1 }'; }

all_machos() {
  find "$BIN_DIR" -type f -perm +111
  find "$LIB_DIR" -type f -name '*.dylib'
}

log "collecting Homebrew dylib closure"
copied=1
while [[ $copied -eq 1 ]]; do
  copied=0
  while read -r f; do
    while read -r dep; do
      base="$(basename "$dep")"
      [[ -f "$LIB_DIR/$base" ]] && continue
      [[ -f "$dep" ]] || { log "ERROR: $dep (needed by $(basename "$f")) not found"; exit 1; }
      log "bundle dylib $base"
      cp -L "$dep" "$LIB_DIR/$base"
      chmod u+w "$LIB_DIR/$base"
      copied=1
    done < <(brew_deps "$f")
  done < <(all_machos)
done

log "rewriting install names to @rpath"
while read -r f; do
  chmod u+w "$f"
  if [[ "$f" == *.dylib ]]; then
    install_name_tool -id "@rpath/$(basename "$f")" "$f" 2>/dev/null
    rpath="@loader_path"
  else
    rpath="@loader_path/../lib"
  fi
  while read -r dep; do
    install_name_tool -change "$dep" "@rpath/$(basename "$dep")" "$f" 2>/dev/null
  done < <(brew_deps "$f")
  if ! otool -l "$f" | grep -q "path $rpath "; then
    install_name_tool -add_rpath "$rpath" "$f" 2>/dev/null
  fi
done < <(all_machos)

leftover="$(all_machos | while read -r f; do brew_deps "$f"; done)"
if [[ -n "$leftover" ]]; then
  log "ERROR: Homebrew paths remain after rewrite:"
  echo "$leftover"
  exit 1
fi

# --- 2. Sign engines --------------------------------------------------------------
log "signing engine binaries and dylibs"
while read -r f; do
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$f"
done < <(all_machos)

# --- 3. Build + sign the app -------------------------------------------------------
log "building Release app"
(cd "$REPO_ROOT" && xcodegen generate >/dev/null)
xcodebuild -project "$REPO_ROOT/OptimazeImages.xcodeproj" \
  -scheme OptimazeImages -configuration Release \
  -derivedDataPath "$DERIVED" \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="Developer ID Application" \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  ENABLE_HARDENED_RUNTIME=YES \
  OTHER_CODE_SIGN_FLAGS="--timestamp" \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  build | tail -3

APP="$DERIVED/Build/Products/Release/OptimazeImages.app"
[[ -d "$APP" ]] || { log "ERROR: $APP not found"; exit 1; }

log "verifying signature"
codesign --verify --deep --strict --verbose=2 "$APP"

mkdir -p "$DIST_DIR"
ZIP="$DIST_DIR/OptimazeImages.zip"

# --- 4. Notarize + staple ----------------------------------------------------------
if xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
  log "notarizing (profile: $NOTARY_PROFILE)"
  ditto -c -k --keepParent "$APP" "$ZIP"
  xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  log "Gatekeeper check:"
  spctl -a -vv "$APP"
  log "done: $ZIP (notarized + stapled)"
else
  ditto -c -k --keepParent "$APP" "$ZIP"
  log "done: $ZIP (signed, NOT notarized)"
  log "Set up notarization once, then re-run this script:"
  log "  xcrun notarytool store-credentials $NOTARY_PROFILE --apple-id a@rafaelalex.de --team-id $TEAM_ID"
fi
