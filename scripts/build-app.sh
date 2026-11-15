#!/usr/bin/env bash
# Builds Velo.app into ./build.
#
#   scripts/build-app.sh            # release build
#   scripts/build-app.sh --debug    # debug build
#   scripts/build-app.sh --install  # also copy to /Applications
#
# Signing: macOS ties privacy permissions (Screen Recording, Camera, Mic) to the
# code signature. Run scripts/setup-signing.sh once to create a stable local
# identity; this script then uses it automatically. Override with VELO_SIGN_IDENTITY.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG=release
INSTALL=0
for arg in "$@"; do
  case "$arg" in
    --debug) CONFIG=debug ;;
    --install) INSTALL=1 ;;
    *) echo "Unknown option: $arg" >&2; exit 1 ;;
  esac
done

export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/.build/module-cache}"
swift build -c "$CONFIG" --disable-sandbox --product Velo
swift build -c "$CONFIG" --disable-sandbox --product velo-mcp

BIN_DIR="$(swift build -c "$CONFIG" --disable-sandbox --show-bin-path)"
APP="build/Velo.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Velo" "$APP/Contents/MacOS/Velo"
cp "$BIN_DIR/velo-mcp" "$APP/Contents/MacOS/velo-mcp"
cp Resources/Info.plist "$APP/Contents/Info.plist"

IDENTITY="${VELO_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]] && security find-certificate -c "Velo Local Signing" >/dev/null 2>&1; then
  IDENTITY="Velo Local Signing"
fi

if [[ -n "$IDENTITY" ]]; then
  codesign --force --options runtime --timestamp=none \
    --entitlements Resources/Velo.entitlements \
    --sign "$IDENTITY" "$APP"
else
  # Ad-hoc fallback. Pin the designated requirement to the bundle identifier so
  # the identity is stable across rebuilds; otherwise macOS would treat every
  # build as a new app and ask for permissions again.
  echo "note: no signing certificate found; run scripts/setup-signing.sh once for the most reliable permissions." >&2
  IDENTITY="-"
  codesign --force --options runtime \
    --entitlements Resources/Velo.entitlements \
    -r='designated => identifier "app.velo.Velo"' \
    --sign - "$APP"
fi

echo "Built $APP ($CONFIG, signed with: $IDENTITY)"

if [[ "$INSTALL" == 1 ]]; then
  rm -rf /Applications/Velo.app
  cp -R "$APP" /Applications/
  echo "Installed to /Applications/Velo.app"
fi
