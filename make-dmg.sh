#!/bin/zsh
# Crea Modo-<versión>.dmg listo para subir a GitHub Releases.
#
#   ./make-dmg.sh                          → .dmg firmado con lo que haya (para probar)
#   NOTARY_PROFILE=modo-notary ./make-dmg.sh   → además lo notariza con Apple y le pega el sello (para publicar)
#
# Para notarizar hace falta el certificado «Developer ID Application» y guardar tus credenciales UNA vez (tú, con tu contraseña):
#   xcrun notarytool store-credentials "modo-notary" --apple-id "TU_APPLE_ID" --team-id "TU_TEAM_ID"
# (te pide una contraseña específica de app, que se crea en account.apple.com → Inicio de sesión y seguridad)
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
