#!/bin/zsh
# Builds Modo-<version>.dmg, ready to upload to GitHub Releases.
#
#   ./make-dmg.sh                              → .dmg signed with whatever certificate is available (for testing)
#   NOTARY_PROFILE=modo-notary ./make-dmg.sh   → also notarizes it with Apple and staples the ticket (for publishing)
#
# Notarizing needs a "Developer ID Application" certificate and your credentials stored ONCE (you, with your own password):
#   xcrun notarytool store-credentials "modo-notary" --apple-id "YOUR_APPLE_ID" --team-id "YOUR_TEAM_ID"
# (it asks for an app-specific password, created at account.apple.com → Sign-In and Security)
set -e
cd "${0:A:h}"
./build-app.sh

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" scripts/Info-Modo.plist)
DMG="Modo-$VERSION.dmg"
STAGE=$(mktemp -d)
cp -R Modo.app "$STAGE/Modo.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "Modo" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"

IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application/ {print $2; exit}')}"
[[ -n "$IDENTITY" ]] && codesign --force --timestamp --sign "$IDENTITY" "$DMG"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  echo "Enviando a Apple para notarizar (tarda unos minutos)…"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
  echo "✔ Notarizado: $PWD/$DMG"
else
  echo "✔ $PWD/$DMG (sin notarizar: solo para probar; para publicar usa NOTARY_PROFILE)"
fi
