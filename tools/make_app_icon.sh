#!/bin/zsh
# Regenerates the app icon (JetSetter/Assets.xcassets/AppIcon.appiconset) and the
# README logo (docs/logo.png) from tools/app_icon/*.swift: a plane flying around a globe.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
swiftc -O -o "$tmp/icon" tools/app_icon/logo.swift tools/app_icon/main.swift
"$tmp/icon" JetSetter/Assets.xcassets/AppIcon.appiconset
mkdir -p docs
"$tmp/icon" docs/logo.png 512
rm -rf "$tmp"
echo "Updated JetSetter/Assets.xcassets/AppIcon.appiconset and docs/logo.png"
