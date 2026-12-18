#!/bin/zsh
# Builds and packages Modo.app (with the engine inside: Contents/Resources/engine).
#
# Signing, in order:  $SIGN_IDENTITY  →  "Developer ID Application" (to publish)  →  "Apple Development" (for yourself)  →  ad-hoc.
# With "Developer ID Application" the hardened runtime is used, which Apple requires for notarization.
set -e
cd "${0:A:h}"
swift build -c release
APP=Modo.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Modo "$APP/Contents/MacOS/Modo"
cp scripts/Info-Modo.plist "$APP/Contents/Info.plist"
cp scripts/Modo.icns "$APP/Contents/Resources/Modo.icns"   # to regenerate: swift scripts/make-icon.swift <dir> && iconutil -c icns <dir>/Modo.iconset -o scripts/Modo.icns
cp -R engine "$APP/Contents/Resources/engine"
cp -R Localization/en.lproj Localization/es.lproj "$APP/Contents/Resources/"   # app texts: English and Spanish (macOS picks the language)
chmod +x "$APP/Contents/Resources/engine/modo"

IDENTITIES=$(security find-identity -v -p codesigning 2>/dev/null || true)
IDENTITY="${SIGN_IDENTITY:-}"
[[ -n "$IDENTITY" ]] || IDENTITY=$(print -r -- "$IDENTITIES" | awk -F'"' '/Developer ID Application/ {print $2; exit}')
[[ -n "$IDENTITY" ]] || IDENTITY=$(print -r -- "$IDENTITIES" | awk -F'"' '/Apple Development/ {print $2; exit}')

if [[ "$IDENTITY" == Developer\ ID\ Application* ]]; then
  codesign --force --options runtime --timestamp --entitlements scripts/Modo.entitlements --sign "$IDENTITY" "$APP"
  echo "Firmado para publicar con: $IDENTITY"
elif [[ -n "$IDENTITY" ]]; then
  codesign --force --entitlements scripts/Modo.entitlements --sign "$IDENTITY" "$APP"
  echo "Firmado para uso personal con: $IDENTITY (no sirve para repartir: macOS avisará a quien la descargue)"
else
  codesign --force --sign - "$APP"
  echo "Firmado ad-hoc (sin certificado: macOS volverá a pedir permisos en cada compilación)"
fi
echo "✔ $PWD/$APP"
