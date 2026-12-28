#!/bin/bash
set -euo pipefail

# Runs the production resolver and content renderer without opening the app.
repo="$(cd "$(dirname "$0")/.." && pwd)"
if [[ $# -lt 2 || $# -gt 4 ]]; then
    echo "Usage: $0 PDF OUTPUT_DIR [SOURCE_ROOT] [BUILD_DIR]" >&2
    exit 2
fi
pdf="$1"
out="$2"
source_root="${3:-$repo}"
build="${4:-$out/native-build}"
mkdir -p "$build" "$out"
build="$(cd "$build" && pwd)"

args=("$source_root" "$repo/scripts/reference-preview-audit.swift" "$build/native-audit"
      --manifest "$build/source-manifest.json" --manifest "$out/source-manifest.json")
# Use the project's incremental build unless auditing a separate source tree
# or explicitly requesting an isolated build directory.
if [[ "$source_root" != "$repo" || $# -eq 4 ]]; then
    args+=(--scratch-path "$build/swiftpm")
fi
python3 "$repo/scripts/build-core-probe.py" "${args[@]}"
exec "$build/native-audit" "$pdf" "$out"
