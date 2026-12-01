#!/bin/bash
# Monta o ResumoAula.app, assina, instala em /Applications e abre na barra de menu.
set -e

PROJ="$(cd "$(dirname "$0")/.." && pwd)"
APP="ResumoAula.app"
BUILD_DIR="$PROJ/build"
APP_PATH="$BUILD_DIR/$APP"
IDENTITY="Apple Development: Edney Viana Paixao Junior (5R52S8LYZL)"

cd "$PROJ"

echo "==> 1/6 Compilando (release)…"
swift build -c release --product ResumoAula

echo "==> 2/6 Montando $APP…"
rm -rf "$APP_PATH"
mkdir -p "$APP_PATH/Contents/MacOS"
mkdir -p "$APP_PATH/Contents/Resources"
cp "$PROJ/.build/release/ResumoAula" "$APP_PATH/Contents/MacOS/ResumoAula"
cp "$PROJ/Info-ResumoAula.plist" "$APP_PATH/Contents/Info.plist"

echo "==> 3/6 Embutindo o motor de transcrição (Whisper local) e o mermaid.js…"
cp "$PROJ/Vendor/whisper/whisper-cli" "$APP_PATH/Contents/Resources/whisper-cli"
cp "$PROJ/Vendor/whisper/ggml-large-v3-q5_0.bin" "$APP_PATH/Contents/Resources/ggml-large-v3-q5_0.bin"
chmod +x "$APP_PATH/Contents/Resources/whisper-cli"
cp "$PROJ/Vendor/mermaid/mermaid.min.js" "$APP_PATH/Contents/Resources/mermaid.min.js"

echo "==> 4/6 Assinando (binário embutido + app)…"
codesign --force --sign "$IDENTITY" --timestamp=none "$APP_PATH/Contents/Resources/whisper-cli"
codesign --force --sign "$IDENTITY" --timestamp=none "$APP_PATH"
codesign --verify --verbose "$APP_PATH"

echo "==> 5/6 Instalando em /Applications…"
pkill -f "ResumoAula.app/Contents/MacOS/ResumoAula" 2>/dev/null || true
sleep 1
rm -rf "/Applications/$APP"
cp -R "$APP_PATH" "/Applications/$APP"

echo "==> 6/6 Abrindo na barra de menu…"
open "/Applications/$APP"

echo "✅ Pronto. Procure o ícone (capelo de formatura) na barra de menu (canto superior direito)."
echo "   Também disponível para AirDrop em: $APP_PATH"
