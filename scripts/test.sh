#!/usr/bin/env bash
# Runs the unit test suite.
#
# Works with full Xcode or just the Command Line Tools. With CLT only, SwiftPM
# does not find the swift-testing macro plugin on its own, so we point at it.
set -euo pipefail
cd "$(dirname "$0")/.."

ARGS=(--disable-sandbox)
DEV_DIR="$(xcode-select -p)"
PLUGIN_DIR="$DEV_DIR/usr/lib/swift/host/plugins/testing"
if [[ -d "$PLUGIN_DIR" ]]; then
  ARGS+=(-Xswiftc -plugin-path -Xswiftc "$PLUGIN_DIR")
fi

export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/.build/module-cache}"
exec swift test "${ARGS[@]}" "$@"
