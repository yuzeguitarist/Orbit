#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${ORBIT_BENCH_BUILD_DIR:-$ROOT/.build/performance}"
SAMPLES="${ORBIT_BENCH_SAMPLES:-11}"
WARMUP="${ORBIT_BENCH_WARMUP:-2}"
mkdir -p "$BUILD_DIR"

swiftc -O -D LEGACY -o "$BUILD_DIR/dragbench_legacy" \
  "$ROOT/Benchmarks/DragGeometry/main.swift"
swiftc -O -o "$BUILD_DIR/dragbench_optimized" \
  "$ROOT/Benchmarks/DragGeometry/main.swift" \
  "$ROOT/Orbit/Geometry/DragGeometry.swift"
swiftc -O -D LEGACY -o "$BUILD_DIR/letterbench_legacy" \
  "$ROOT/Benchmarks/AppNameLetter/main.swift"
swiftc -O -o "$BUILD_DIR/letterbench_optimized" \
  "$ROOT/Benchmarks/AppNameLetter/main.swift" \
  "$ROOT/Orbit/Models/AppNameLetterNormalizer.swift"
swiftc -O -D LEGACY -o "$BUILD_DIR/truncbench_legacy" \
  "$ROOT/Benchmarks/ClipboardTruncation/main.swift"
swiftc -O -o "$BUILD_DIR/truncbench_optimized" \
  "$ROOT/Benchmarks/ClipboardTruncation/main.swift" \
  "$ROOT/Orbit/Models/ClipboardTextTruncation.swift"

for pair in dragbench letterbench truncbench; do
  legacy="$("$BUILD_DIR/${pair}_legacy")"
  optimized="$("$BUILD_DIR/${pair}_optimized")"
  if [[ "$legacy" != "$optimized" ]]; then
    echo "equivalence failure in $pair: legacy=$legacy optimized=$optimized" >&2
    exit 1
  fi
  echo "$pair checksum: $optimized"
done

if ! command -v cyclegrain >/dev/null 2>&1; then
  echo "cyclegrain is not installed; binaries are in $BUILD_DIR" >&2
  exit 1
fi

cyclegrain compare --ab -n "$SAMPLES" --warmup "$WARMUP" --strict \
  --base "$BUILD_DIR/dragbench_legacy" \
  --cand "$BUILD_DIR/dragbench_optimized"
cyclegrain compare --ab -n "$SAMPLES" --warmup "$WARMUP" --strict \
  --base "$BUILD_DIR/letterbench_legacy" \
  --cand "$BUILD_DIR/letterbench_optimized"
cyclegrain compare --ab -n "$SAMPLES" --warmup "$WARMUP" --strict \
  --base "$BUILD_DIR/truncbench_legacy" \
  --cand "$BUILD_DIR/truncbench_optimized"
