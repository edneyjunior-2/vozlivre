#!/bin/bash
# Gera um .dmg pronto pra distribuir (arrastar-pra-Aplicativos) a partir do
# IlhaDinamica.app já montado em build/.
set -e

PROJ="$(cd "$(dirname "$0")/.." && pwd)"
APP="IlhaDinamica.app"
APP_PATH="$PROJ/build/$APP"
DMG_STAGING="$PROJ/build/dmg-staging"
DMG_PATH="$PROJ/build/IlhaDinamica.dmg"

if [ ! -d "$APP_PATH" ]; then
    echo "❌ $APP_PATH não existe — rode scripts/montar-ilhadinamica.sh primeiro."
    exit 1
fi

echo "==> 1/3 Preparando pasta de montagem…"
rm -rf "$DMG_STAGING" "$DMG_PATH"
mkdir -p "$DMG_STAGING"
cp -R "$APP_PATH" "$DMG_STAGING/"
ln -s /Applications "$DMG_STAGING/Aplicativos"

echo "==> 2/3 Criando o .dmg…"
hdiutil create -volname "Ilha Dinâmica" \
    -srcfolder "$DMG_STAGING" \
    -ov -format UDZO \
    "$DMG_PATH"

echo "==> 3/3 Limpando…"
rm -rf "$DMG_STAGING"

echo "✅ Pronto: $DMG_PATH"
echo "   Arraste esse arquivo pro Finder e mande via AirDrop."
