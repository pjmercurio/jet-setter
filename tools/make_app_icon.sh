#!/bin/zsh
# Regenerates Flights/Assets.xcassets/AppIcon.appiconset from tools/app_icon/*.swift.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
swiftc -o "$tmp/icon" tools/app_icon/jet.swift tools/app_icon/main.swift
"$tmp/icon" Flights/Assets.xcassets/AppIcon.appiconset
rm -rf "$tmp"
echo "Updated Flights/Assets.xcassets/AppIcon.appiconset"
