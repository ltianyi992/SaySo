#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PRODUCT_NAME="ContextTranslator"
APP_NAME="${APP_NAME:-SaySo.app}"
IDENTITY="${CODE_SIGN_IDENTITY:-SaySo Local Code Signing}"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/$APP_NAME"
ZIP_PATH="$DIST_DIR/SaySo.zip"
KEYCHAIN="${KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"
MODULE_CACHE="${MODULE_CACHE:-/private/tmp/context-translator-module-cache}"
SWIFTPM_CACHE="${SWIFTPM_CACHE:-/private/tmp/context-translator-swiftpm-cache}"

cd "$ROOT_DIR"

SIGN_IDENTITY="$IDENTITY"
if ! security find-identity -v -p codesigning "$KEYCHAIN" | grep -F "$IDENTITY" >/dev/null; then
  SIGN_IDENTITY="-"
  echo "No local signing identity found. Using ad-hoc signing for a developer/test build." >&2
  echo "For a user-friendly public release, sign and notarize with an Apple Developer ID." >&2
fi

env \
  CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" \
  SWIFTPM_MODULECACHE_OVERRIDE="$SWIFTPM_CACHE" \
  swift build -c release --disable-sandbox

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$ROOT_DIR/.build/release/$PRODUCT_NAME" "$APP_DIR/Contents/MacOS/$PRODUCT_NAME"
cp "$ROOT_DIR/AppTemplate/Contents/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$ROOT_DIR/Assets/SaySo.icns" "$APP_DIR/Contents/Resources/SaySo.icns"
cp "$ROOT_DIR/Assets/SaySoStatusIcon.png" "$APP_DIR/Contents/Resources/SaySoStatusIcon.png"
chmod +x "$APP_DIR/Contents/MacOS/$PRODUCT_NAME"

codesign \
  --force \
  --deep \
  --timestamp=none \
  --sign "$SIGN_IDENTITY" \
  "$APP_DIR"

if [[ "$SIGN_IDENTITY" != "-" ]]; then
  codesign --verify --deep --strict "$APP_DIR"
fi
codesign -dv --verbose=2 "$APP_DIR"

rm -f "$ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"

echo "Packaged stable app:"
echo "$APP_DIR"
echo "$ZIP_PATH"
