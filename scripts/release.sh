#!/bin/sh
# Baut iPadLittleHelper zur Weitergabe: signiert mit "Developer ID Application",
# lässt App und DMG von Apple notarisieren und legt die fertige DMG nach build/release/.
#
# Nutzt dieselben Notarisierungs-Zugangsdaten wie Totalreflexion (Schlüsselbund-Profil "Totalreflexion").
# Einmalig, falls nicht vorhanden:
#   xcrun notarytool store-credentials "Totalreflexion" --apple-id <Apple-ID> --team-id 92TY4G7V4Z
#
# Zum Testen ohne Notarisierung: SKIP_NOTARIZE=1 ./scripts/release.sh
set -eu

TEAM_ID="${TEAM_ID:-92TY4G7V4Z}"
SIGN_IDENTITY="${SIGN_IDENTITY:-Developer ID Application: Harald Hochwald ($TEAM_ID)}"
NOTARY_PROFILE="${NOTARY_PROFILE:-Totalreflexion}"
SKIP_NOTARIZE="${SKIP_NOTARIZE:-0}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/release"
APP="$ROOT/build/iPadLittleHelper.app"

notarize() {
    if [ "$SKIP_NOTARIZE" = "1" ]; then
        echo "Notarisierung übersprungen: $1"
        return
    fi
    xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait
}

echo "==> Bauen und signieren"
(cd "$ROOT" && SIGN_ID="$SIGN_IDENTITY" ./build.sh)
codesign --verify --deep --strict "$APP"
VERSION="$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")"

rm -rf "$OUT"
mkdir -p "$OUT"

echo "==> App notarisieren"
ditto -c -k --keepParent "$APP" "$OUT/upload.zip"
notarize "$OUT/upload.zip"
[ "$SKIP_NOTARIZE" = "1" ] || xcrun stapler staple "$APP"
rm "$OUT/upload.zip"

echo "==> DMG erstellen"
STAGE="$OUT/dmg"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/iPadLittleHelper.app"
ln -s /Applications "$STAGE/Programme"
DMG="$OUT/iPadLittleHelper-$VERSION.dmg"
hdiutil create -quiet -volname "iPadLittleHelper $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
codesign --sign "$SIGN_IDENTITY" --timestamp "$DMG"
rm -rf "$STAGE"

echo "==> DMG notarisieren"
notarize "$DMG"
if [ "$SKIP_NOTARIZE" != "1" ]; then
    xcrun stapler staple "$DMG"
    spctl --assess --type open --context context:primary-signature --verbose "$DMG"
fi

echo "Fertig: $DMG"
