#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
output="$(mktemp /tmp/orbit-hotpath-benchmark.XXXXXX)"
trap 'rm -f "$output"' EXIT

xcrun swiftc -O -whole-module-optimization \
  benchmarks/main.swift \
  Orbit/Utilities/ClipboardTextFormatter.swift \
  Orbit/Utilities/DragGeometry.swift \
  Orbit/Utilities/AppNameLetterFormatter.swift \
  Orbit/Services/WindowVisibilityChecker.swift \
  -o "$output"

"$output"
