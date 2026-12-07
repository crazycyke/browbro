#!/usr/bin/env bash
# Builds and runs the self-check for Sources/URLRule.swift and Sources/LinkCleaner.swift.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)/check-links"
swiftc Sources/URLRule.swift Sources/LinkCleaner.swift scripts/check-links/main.swift -o "$out"
"$out"
