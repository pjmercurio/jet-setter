#!/bin/zsh
# Builds Jet Setter from the Xcode project (same as Product ▸ Build in Xcode, Release).
#   ./build_app.sh            -> ./build/Jet Setter.app (with the screen saver inside)
#   ./build_app.sh --install  -> also copies it to /Applications and launches it
set -euo pipefail
cd "$(dirname "$0")"

# Use Xcode even if the command line tools are the selected developer directory.
if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p)" == *CommandLineTools* && -d /Applications/Xcode.app ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

xcodebuild -project JetSetter.xcodeproj -scheme JetSetter -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath build/DerivedData -quiet build

# The bundle is JetSetter.app inside Xcode's build; it's named for people here.
APP="build/Jet Setter.app"
rm -rf "$APP"
cp -R build/DerivedData/Build/Products/Release/JetSetter.app "$APP"

# The screen saver rides inside the app (Settings › Screen Saver installs it); signing
# the app again seals it in, with the same entitlements Xcode used.
tools/build_saver.sh
cp -R "build/Jet Setter.saver" "$APP/Contents/Resources/"
codesign --force --sign - --options runtime --entitlements Config/JetSetter.entitlements "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x JetSetter 2>/dev/null || true
  rm -rf "/Applications/Jet Setter.app"
  cp -R "$APP" /Applications/
  open "/Applications/Jet Setter.app"
  echo "Installed to /Applications/Jet Setter.app"
fi
