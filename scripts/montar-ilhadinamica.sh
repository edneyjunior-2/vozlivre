#!/bin/bash
# Monta o IlhaDinamica.app, assina, instala em /Applications e abre.
set -e

PROJ="$(cd "$(dirname "$0")/.." && pwd)"
APP="IlhaDinamica.app"
BUILD_DIR="$PROJ/build"
APP_PATH="$BUILD_DIR/$APP"
IDENTITY="Apple Development: Edney Viana Paixao Junior (5R52S8LYZL)"

cd "$PROJ"

echo "==> 1/5 Compilando (release)…"
swift build -c release --product IlhaDinamica

echo "==> 2/6 Montando $APP…"
rm -rf "$APP_PATH"
mkdir -p "$APP_PATH/Contents/MacOS"
mkdir -p "$APP_PATH/Contents/Resources"
mkdir -p "$APP_PATH/Contents/Frameworks"
cp "$PROJ/.build/release/IlhaDinamica" "$APP_PATH/Contents/MacOS/IlhaDinamica"
cp "$PROJ/Info-IlhaDinamica.plist" "$APP_PATH/Contents/Info.plist"

echo "==> 3/6 Embutindo o MediaRemoteAdapter (contorno do bloqueio do macOS 15.4+)…"
cp -R "$PROJ/Vendor/mediaremote-adapter/MediaRemoteAdapter.framework" "$APP_PATH/Contents/Frameworks/"
cp "$PROJ/Vendor/mediaremote-adapter/mediaremote-adapter.pl" "$APP_PATH/Contents/Resources/"
cp "$PROJ/Vendor/mediaremote-adapter/LICENSE-mediaremote-adapter.txt" "$APP_PATH/Contents/Resources/"

echo "==> 4/6 Assinando (framework aninhado + app)…"
codesign --force --sign "$IDENTITY" --timestamp=none "$APP_PATH/Contents/Frameworks/MediaRemoteAdapter.framework"
codesign --force --sign "$IDENTITY" --timestamp=none "$APP_PATH"
codesign --verify --verbose "$APP_PATH"

echo "==> 5/6 Instalando em /Applications…"
pkill -f "IlhaDinamica.app/Contents/MacOS/IlhaDinamica" 2>/dev/null || true
sleep 1
rm -rf "/Applications/$APP"
cp -R "$APP_PATH" "/Applications/$APP"

echo "==> 6/6 Abrindo…"
open "/Applications/$APP"

echo "✅ Pronto. A pílula deve aparecer flutuando no topo-centro da tela."
