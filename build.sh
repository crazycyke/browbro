#!/usr/bin/env bash
#
# Local dev build for BrowBro. Prefers xcodebuild (Apple Development signing,
# Sparkle, install to /Applications). If Xcode.app isn't installed, falls
# back to scripts/build-cli.sh — swiftc + Command Line Tools, ad-hoc signed,
# Sparkle omitted, launched from the build folder so it doesn't clobber a
# notarized /Applications copy.
#
set -euo pipefail
cd "$(dirname "$0")"

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

have_xcodebuild() {
  command -v xcodebuild >/dev/null 2>&1 \
    && xcodebuild -version >/dev/null 2>&1
}

if ! have_xcodebuild; then
  echo "▶ Xcode.app not found; using Command Line Tools (scripts/build-cli.sh)…"
  ./scripts/build-cli.sh
  APP="build/cli/BrowBro.app"
  pkill -x BrowBro 2>/dev/null || true
  echo "▶ Registering with LaunchServices…"
  "$LSREGISTER" -f "$APP"
  echo "▶ Launching BrowBro…"
  open "$APP"
  cat <<EOF

✅ BrowBro is running from $APP (look for the unibrow mark in the menu bar).

This is an ad-hoc CLI build (no Sparkle, not installed to /Applications).

Prove link reception WITHOUT changing your default browser:
    open -a "$PWD/$APP" "https://example.com/it-works"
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
"$LSREGISTER" -u "$APP" 2>/dev/null || true   # unregister the build-folder copy
"$LSREGISTER" -f "$INSTALLED"

echo "▶ Launching BrowBro…"
open "$INSTALLED"

cat <<'EOF'

✅ BrowBro is running (look for the unibrow mark in the menu bar).

Prove link reception WITHOUT changing your default browser:
    open -a BrowBro "https://example.com/it-works"

Then open the menu-bar item — the URL should appear under "Last received link".
EOF
