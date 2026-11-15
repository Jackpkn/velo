#!/usr/bin/env bash
# Builds Velo.app into ./build.
#
#   scripts/build-app.sh            # release build
#   scripts/build-app.sh --debug    # debug build
#   scripts/build-app.sh --install  # also copy to /Applications
#
# Signing: macOS ties privacy permissions (Screen Recording, Camera, Mic) to the
# code signature. Ad-hoc signatures change on every build, so macOS may ask
# again after rebuilding. To keep permissions stable, create a self-signed
# "Code Signing" certificate in Keychain Access and set VELO_SIGN_IDENTITY to its name.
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

BIN_DIR="$(swift build -c "$CONFIG" --disable-sandbox --show-bin-path)"
APP="build/Velo.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Velo" "$APP/Contents/MacOS/Velo"
cp Resources/Info.plist "$APP/Contents/Info.plist"

IDENTITY="${VELO_SIGN_IDENTITY:--}"
codesign --force --options runtime \
  --entitlements Resources/Velo.entitlements \
  --sign "$IDENTITY" "$APP"

echo "Built $APP ($CONFIG, signed with: $IDENTITY)"

if [[ "$INSTALL" == 1 ]]; then
  rm -rf /Applications/Velo.app
  cp -R "$APP" /Applications/
  echo "Installed to /Applications/Velo.app"
fi
