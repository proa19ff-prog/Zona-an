#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-0.1.0}"
APP_BUNDLE="${2:-app/build/macos/Build/Products/Release/zonan.app}"
OUT_DMG="artifacts/Zonan-${VERSION}-universal.dmg"

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "Missing app bundle: $APP_BUNDLE" >&2
  exit 1
fi

lipo -verify_arch x86_64 arm64 "$APP_BUNDLE/Contents/MacOS/zonan"
mkdir -p artifacts
hdiutil create -volname "Zonan" -srcfolder "$APP_BUNDLE" -ov -format UDZO "$OUT_DMG"
echo "Built $OUT_DMG"
