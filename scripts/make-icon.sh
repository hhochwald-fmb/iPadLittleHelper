#!/bin/bash
# Erzeugt Resources/AppIcon.icns aus AppIcon.jpg (oder einem anderen Bild als erstem Argument).
set -euo pipefail
cd "$(dirname "$0")/.."
SRC="${1:-AppIcon.jpg}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

swift scripts/make-icon.swift "$SRC" "$TMP/icon-1024.png"
SET="$TMP/AppIcon.iconset"
mkdir -p "$SET"
for SIZE in 16 32 128 256 512; do
  sips -z $SIZE $SIZE "$TMP/icon-1024.png" --out "$SET/icon_${SIZE}x${SIZE}.png" >/dev/null
  DOUBLE=$((SIZE * 2))
  sips -z $DOUBLE $DOUBLE "$TMP/icon-1024.png" --out "$SET/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
done
mkdir -p Resources
iconutil -c icns "$SET" -o Resources/AppIcon.icns
cp "$TMP/icon-1024.png" Resources/AppIcon-1024.png
echo "✅ Resources/AppIcon.icns erzeugt"
