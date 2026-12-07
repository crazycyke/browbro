#!/usr/bin/env bash
#
# Build BrowBro with the Command Line Tools SDK (swiftc), no Xcode.app.
# Sparkle is omitted (needs SPM via xcodebuild). Login-item and Chrome-profile
# TCC are best-effort: this is an ad-hoc signed debug bundle.
#
set -euo pipefail
cd "$(dirname "$0")/.."

SDK="${SDKROOT:-$(xcrun --show-sdk-path)}"

# The Command Line Tools ship no SwiftUIMacros compiler plugin, and from the
# macOS 27 SDK on, SwiftUI's @State is a macro that needs it. Unless SDKROOT
# was set explicitly, fall back to the newest installed macOS 26 SDK.
PLUGINS="$(dirname "$(xcrun -f swiftc)")/../lib/swift/host/plugins"
if [[ -z "${SDKROOT:-}" ]] && ! ls "$PLUGINS" 2>/dev/null | grep -q SwiftUIMacros; then
  SDK26="$(ls -d "$(dirname "$SDK")"/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1)"
  if [[ -n "$SDK26" ]]; then
    echo "▶ No SwiftUIMacros plugin in the Command Line Tools; using $(basename "$SDK26")"
    SDK="$SDK26"
  fi
fi
APP_DIR="${APP_DIR:-build/cli/BrowBro.app}"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
BUNDLE_ID="cloud.tiagomoraes.browbro"
# Same version as the Xcode build: the first (base) values in project.yml.
VERSION="$(awk -F'"' '/^ *MARKETING_VERSION:/ {print $2; exit}' project.yml)"
BUILD="$(awk -F'"' '/^ *CURRENT_PROJECT_VERSION:/ {print $2; exit}' project.yml)"
DEPLOY="14.0"

echo "▶ Compiling with Command Line Tools SDK…"
mkdir -p "$MACOS" "$RESOURCES"

# shellcheck disable=SC2046
swiftc \
  -swift-version 5 \
  -sdk "$SDK" \
  -target "arm64-apple-macos${DEPLOY}" \
  -parse-as-library \
  -module-name BrowBro \
  -O \
  -o "$MACOS/BrowBro" \
  $(find Sources -name '*.swift' | sort)

echo "▶ Assembling app bundle…"
# Substitute the xcodebuild-style placeholders in Info.plist.
sed \
  -e "s/\$(EXECUTABLE_NAME)/BrowBro/g" \
  -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/${BUNDLE_ID}/g" \
  -e "s/\$(MARKETING_VERSION)/${VERSION}/g" \
  -e "s/\$(CURRENT_PROJECT_VERSION)/${BUILD}/g" \
  -e "s/\$(MACOSX_DEPLOYMENT_TARGET)/${DEPLOY}/g" \
  Resources/Info.plist > "$CONTENTS/Info.plist"

# Sparkle keys are inert without the framework; strip them so LaunchServices
# doesn't look for an updater that isn't there.
/usr/libexec/PlistBuddy -c 'Delete :SUFeedURL' "$CONTENTS/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c 'Delete :SUPublicEDKey' "$CONTENTS/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c 'Delete :SUEnableAutomaticChecks' "$CONTENTS/Info.plist" 2>/dev/null || true

printf 'APPL????' > "$CONTENTS/PkgInfo"
cp Resources/AppIcon.icns "$RESOURCES/AppIcon.icns"

echo "▶ Ad-hoc signing…"
codesign --force --sign - --identifier "$BUNDLE_ID" "$APP_DIR"

echo "✅ $APP_DIR"
