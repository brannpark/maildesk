#!/bin/zsh
# Checks the Swift sources: swift-format's layout (.swift-format), then SwiftLint's rules
# (.swiftlint.yml, Tests/.swiftlint.yml). Warnings fail too. ./Scripts/format.sh fixes layout.
# CI runs this with the SwiftLint version pinned in .github/workflows/release.yml.
set -euo pipefail
cd "${0:A:h}/.."
swift format lint --strict --recursive --parallel Package.swift Sources Tests Scripts
command -v swiftlint >/dev/null || { print -u2 "SwiftLint is missing: brew install swiftlint"; exit 1; }
swiftlint lint --strict --quiet
