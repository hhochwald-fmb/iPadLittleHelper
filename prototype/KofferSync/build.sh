#!/bin/bash
# Baut KofferSync.app – braucht nur Xcode oder die Command Line Tools (xcode-select --install)
set -euo pipefail
cd "$(dirname "$0")"

APP="build/KofferSync.app"
SDK="$(xcrun --sdk macosx --show-sdk-path)"

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/tmp

for ARCH in arm64 x86_64; do
  echo "→ kompiliere für $ARCH …"
  xcrun swiftc -O -parse-as-library \
    -sdk "$SDK" -target "$ARCH-apple-macos13.0" \
    -o "build/tmp/KofferSync-$ARCH" Sources/*.swift
done

lipo -create build/tmp/KofferSync-arm64 build/tmp/KofferSync-x86_64 -output "$APP/Contents/MacOS/KofferSync"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP"
rm -rf build/tmp

echo "✅ Fertig: $(pwd)/$APP"
echo "   Tipp: nach /Programme ziehen und mit Rechtsklick › Öffnen starten."
