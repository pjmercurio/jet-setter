#!/bin/zsh
# Builds the Jet Setter screen saver (Intel + Apple silicon) to build/Jet Setter.saver.
# build_app.sh runs this and puts the result inside the app, which installs it from Settings.
set -euo pipefail
cd "$(dirname "$0")/.."

SAVER="build/Jet Setter.saver"
TMP="build/saver-tmp"
rm -rf "$SAVER" "$TMP"
mkdir -p "$SAVER/Contents/MacOS" "$SAVER/Contents/Resources" "$TMP"

for arch in arm64 x86_64; do
  xcrun swiftc -O -target "$arch-apple-macos14.0" -module-name JetSetterSaver \
    -emit-library -Xlinker -bundle \
    -framework AppKit -framework ScreenSaver -framework SceneKit -framework SpriteKit -framework QuartzCore \
    -o "$TMP/JetSetterSaver-$arch" tools/screensaver/*.swift JetSetter/Shared/FourEngineIcon.swift JetSetter/Shared/SaverOptions.swift
done
lipo -create "$TMP"/JetSetterSaver-* -output "$SAVER/Contents/MacOS/JetSetterSaver"
rm -rf "$TMP"

sed "s/__VERSION__/$(date +%Y%m%d%H%M%S)/" tools/screensaver/Info.plist > "$SAVER/Contents/Info.plist"
cp tools/screensaver/thumbnail*.png "$SAVER/Contents/Resources/" 2>/dev/null || true
codesign --force --sign - "$SAVER"
echo "Built $SAVER"
