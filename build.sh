#!/usr/bin/env bash
#
# Local dev build for BrowBro. Prefers xcodebuild (Apple Development signing,
# Sparkle, install to /Applications). If Xcode.app isn't installed, falls
# back to scripts/build-cli.sh — swiftc + Command Line Tools, ad-hoc signed,
# Sparkle omitted, also installed to /Applications.
#
set -euo pipefail
cd "$(dirname "$0")"

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

# Unregister build-folder copies so links and "Open With" only find the
# installed app. LaunchServices may store the path through another mount
# point (e.g. /Volumes/<disk>/…), so match on the dump instead of $APP.
unregister_build_copies() {
  "$LSREGISTER" -dump 2>/dev/null \
    | sed -nE 's#^path: +(.*/build/(cli|Build/Products/Debug)/BrowBro\.app) \(0x[0-9a-f]+\)$#\1#p' \
    | sort -u \
    | while IFS= read -r stale; do "$LSREGISTER" -u "$stale" 2>/dev/null || true; done
}

have_xcodebuild() {
  command -v xcodebuild >/dev/null 2>&1 \
    && xcodebuild -version >/dev/null 2>&1
}

if ! have_xcodebuild; then
  echo "▶ Xcode.app not found; using Command Line Tools (scripts/build-cli.sh)…"
  ./scripts/build-cli.sh
  APP="build/cli/BrowBro.app"
  INSTALLED="/Applications/BrowBro.app"
  pkill -x BrowBro 2>/dev/null || true
  echo "▶ Installing to /Applications (stable location for TCC & LaunchServices)…"
  # Replace, don't merge: ditto into an existing bundle keeps stale files.
  "$LSREGISTER" -u "$INSTALLED" 2>/dev/null || true
  rm -rf "$INSTALLED"
  ditto "$APP" "$INSTALLED"
  echo "▶ Registering with LaunchServices…"
  unregister_build_copies
  "$LSREGISTER" -f "$INSTALLED"
  echo "▶ Launching BrowBro…"
  open "$INSTALLED"
  cat <<EOF

✅ BrowBro is running from $INSTALLED (look for the unibrow mark in the menu bar).

This is an ad-hoc CLI build (no Sparkle).

Prove link reception WITHOUT changing your default browser:
    open -a BrowBro "https://example.com/it-works"
EOF
  exit 0
fi

APP="build/Build/Products/Debug/BrowBro.app"
INSTALLED="/Applications/BrowBro.app"

echo "▶ Generating Xcode project (xcodegen)…"
xcodegen generate

echo "▶ Building…"
# Signing identity/team come from project.yml (Apple Development, required for TCC).
xcodebuild \
  -project BrowBro.xcodeproj \
  -scheme BrowBro \
  -configuration Debug \
  -derivedDataPath build \
  -quiet

echo "▶ Installing to /Applications (stable location for TCC & LaunchServices)…"
pkill -x BrowBro 2>/dev/null || true
ditto "$APP" "$INSTALLED"

echo "▶ Registering with LaunchServices…"
unregister_build_copies
"$LSREGISTER" -f "$INSTALLED"

echo "▶ Launching BrowBro…"
open "$INSTALLED"

cat <<'EOF'

✅ BrowBro is running (look for the unibrow mark in the menu bar).

Prove link reception WITHOUT changing your default browser:
    open -a BrowBro "https://example.com/it-works"

Then open the menu-bar item — the URL should appear under "Last received link".
EOF
