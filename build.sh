#!/bin/bash
# Baut iPadLittleHelper.app als Universal Binary (Apple Silicon + Intel).
# Braucht nur die Command Line Tools (xcode-select --install), kein Xcode.
set -euo pipefail
cd "$(dirname "$0")"

NAME="iPadLittleHelper"
APP="build/$NAME.app"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
SIGN_ID="${SIGN_ID:--}"   # Ad-hoc; für Developer ID: SIGN_ID="Developer ID Application: …" ./build.sh

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
if command -v swiftlint >/dev/null 2>&1; then
  echo "→ SwiftLint …"
  swiftlint lint --quiet || true
else
  echo "warning: SwiftLint nicht installiert - brew install swiftlint"
fi

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/tmp

for ARCH in arm64 x86_64; do
  echo "→ kompiliere für $ARCH …"
  xcrun swiftc -O -parse-as-library -swift-version 5 \
    -sdk "$SDK" -target "$ARCH-apple-macos13.0" \
    -module-name "$NAME" \
    -o "build/tmp/$NAME-$ARCH" Sources/$NAME/*.swift
done

lipo -create "build/tmp/$NAME-arm64" "build/tmp/$NAME-x86_64" -output "$APP/Contents/MacOS/$NAME"
cp Info.plist "$APP/Contents/Info.plist"
if [ -f Resources/AppIcon.icns ]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
else
  echo "warning: Resources/AppIcon.icns fehlt - ./scripts/make-icon.sh ausführen"
fi
if [ "$SIGN_ID" = "-" ]; then
    codesign --force --options runtime --sign - "$APP"
else
    codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP"
fi
rm -rf build/tmp

echo "✅ Fertig: $(pwd)/$APP"
lipo -archs "$APP/Contents/MacOS/$NAME" | sed 's/^/   Architekturen: /'
echo "   Tipp: nach /Programme ziehen und beim ersten Start mit Rechtsklick › Öffnen starten."
