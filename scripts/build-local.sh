#!/bin/bash
# Builds a Release copy of Photo Deduplicater signed for this Mac only ("ad-hoc"), and optionally installs it.
#
#   scripts/build-local.sh            build into build/local/
#   scripts/build-local.sh --install  build and copy to /Applications
#
# Why ad-hoc: an ad-hoc signature has no certificate, so it never expires, and an app you build yourself is never
# quarantined, so Gatekeeper doesn't check it. It keeps opening without warnings for as long as you keep it.
# Trade-off: each rebuild is a new signature, so macOS asks for Photos access again after you install a new build.
set -euo pipefail

cd "$(dirname "$0")/.."
DERIVED=build/local-derived
OUT=build/local
APP=ApplePhotosDeduplicater.app
BUILT="$DERIVED/Build/Products/Release/$APP"
LOG="$DERIVED/build.log"

rm -rf "$BUILT"
mkdir -p "$DERIVED"
if ! xcodebuild \
  -project ApplePhotosDeduplicater.xcodeproj \
  -scheme ApplePhotosDeduplicater \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath "$DERIVED" \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY=- \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  DEVELOPMENT_TEAM= \
  build > "$LOG" 2>&1; then
  grep -E 'error:' "$LOG" >&2 || tail -20 "$LOG" >&2
  echo "Build failed; full log in $LOG" >&2
  exit 1
fi

rm -rf "$OUT/$APP"
mkdir -p "$OUT"
ditto "$BUILT" "$OUT/$APP"
codesign --verify --strict "$OUT/$APP"
echo "Built $OUT/$APP"
codesign -dv "$OUT/$APP" 2>&1 | grep -E '^(Identifier|Signature)'

if [ "${1:-}" = "--install" ]; then
  if pgrep -xq ApplePhotosDeduplicater; then
    echo "Quit Photo Deduplicater first, then run this again." >&2
    exit 1
  fi
  rm -rf "/Applications/$APP"
  ditto "$OUT/$APP" "/Applications/$APP"
  xattr -dr com.apple.quarantine "/Applications/$APP" 2>/dev/null || true
  echo "Installed /Applications/$APP"
fi
