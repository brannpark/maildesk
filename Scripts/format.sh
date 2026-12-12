#!/bin/zsh
# Formats the Swift sources in place with swift-format (Xcode's `swift format`, settings in
# .swift-format). Run before committing; ./Scripts/lint.sh checks the result.
set -euo pipefail
cd "${0:A:h}/.."
swift format format --in-place --recursive --parallel Package.swift Sources Tests Scripts
