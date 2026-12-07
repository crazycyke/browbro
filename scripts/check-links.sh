#!/usr/bin/env bash
# Builds and runs the self-check for URL rules, link cleaning, unwrapping, rewrites and short links.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)/check-links"
swiftc Sources/URLRule.swift Sources/LinkCleaner.swift Sources/LinkRewriter.swift Sources/ShortLinkResolver.swift Sources/LinkFinder.swift Sources/BrowBroCommand.swift scripts/check-links/main.swift -o "$out"
"$out"
