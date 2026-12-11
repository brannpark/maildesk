#!/bin/zsh
# Runs the tests with coverage and fails unless the covered layers are fully covered: every
# line, function and region of Sources/MailDeskDI, MailDeskDomain, MailDeskData and
# MailDeskPresentation. Platform adapters and SwiftUI views are checked by running the app.
# Usage: ./Scripts/coverage.sh [extra swift test arguments]
set -euo pipefail
cd "${0:A:h}/.."

swift test --enable-code-coverage "$@"

bin_dir="$(swift build --show-bin-path)"
profdata="$bin_dir/codecov/default.profdata"
# One test bundle per test target (or a single MailDeskPackageTests, depending on the build
# system); llvm-cov takes the first as the binary and the rest as -object.
bundles=("$bin_dir"/*.xctest(N))
(( ${#bundles} )) || { print -u2 "No test bundles in $bin_dir"; exit 1; }
objects=()
for bundle in $bundles; do
  objects+=(-object "$bundle/Contents/MacOS/${${bundle:t}%.xctest}")
done
objects=("${objects[@]:1}")

sources=()
for layer in MailDeskDI MailDeskDomain MailDeskData MailDeskPresentation; do
  [[ -d "Sources/$layer" ]] && sources+=("Sources/$layer")
done

xcrun llvm-cov report "${objects[@]}" -instr-profile "$profdata" "${sources[@]}"

# Lines, functions and regions must all be complete; list what isn't.
xcrun llvm-cov export "${objects[@]}" -instr-profile "$profdata" -summary-only "${sources[@]}" |
  python3 -I -c '
import json, sys
data = json.load(sys.stdin)["data"][0]
short = []
for f in data["files"]:
    s = f["summary"]
    missing = {k: s[k]["count"] - s[k]["covered"] for k in ("lines", "functions", "regions")}
    if any(missing.values()):
        name = f["filename"]
        short.append(name + ": " + ", ".join(f"{v} {k}" for k, v in missing.items() if v))
if short:
    print("\nNot fully covered:")
    print("\n".join(short))
    sys.exit(1)
print("\nFull coverage.")
'
