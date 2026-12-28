#!/bin/sh
# Draws the app icon and packs it. Needs only Xcode's swift and macOS' iconutil.
# Usage: scripts/icon.sh [output.icns]   (default: .build/AppIcon.icns)
set -eu
here=$(cd "$(dirname "$0")" && pwd)
out=${1:-"$here/../.build/AppIcon.icns"}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$(dirname "$out")"
xcrun swift "$here/icon.swift" "$work/AppIcon.iconset"
iconutil --convert icns --output "$out" "$work/AppIcon.iconset"
echo "$out"
