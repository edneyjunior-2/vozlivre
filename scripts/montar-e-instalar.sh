#!/bin/bash
# Monta o VozLivre.app, assina, instala em /Applications e abre na barra de menu.
#
# A assinatura usa a sua identidade de desenvolvedor Apple. Para descobrir a sua:
#   security find-identity -v -p codesigning
# e então exporte antes de rodar:
#   export VOZLIVRE_IDENTITY="Apple Development: Seu Nome (XXXXXXXXXX)"
#
# Sem conta de desenvolvedor: crie nas Chaves um certificado autoassinado de
# assinatura de código chamado "VozLivre Local" (Acesso às Chaves → Assistente de
# Certificado → Criar um Certificado, tipo "Assinatura de Código"). O script o usa
# sozinho. Com assinatura estável, o macOS mantém Microfone e Acessibilidade
# entre reinstalações.
#
# Sem nada disso, o script assina localmente (ad-hoc): funciona, mas cada
# reinstalação muda a assinatura e o macOS passa a ignorar as permissões dadas
# (a chave continua ligada nos Ajustes, mas não vale). Aí é preciso:
#   tccutil reset Accessibility com.edneyjunior.vozlivre
#   tccutil reset Microphone com.edneyjunior.vozlivre
set -e

PROJ="$(cd "$(dirname "$0")/.." && pwd)"
APP="VozLivre.app"
BUILD_DIR="$PROJ/build"
APP_PATH="$BUILD_DIR/$APP"
if [ -n "$VOZLIVRE_IDENTITY" ]; then
  IDENTITY="$VOZLIVRE_IDENTITY"
elif security find-identity -v -p codesigning 2>/dev/null | grep -q '"VozLivre Local"'; then
  IDENTITY="VozLivre Local"
else
  IDENTITY="-"   # ad-hoc
  echo "⚠️  Assinando ad-hoc: as permissões do macOS podem resetar a cada instalação."
fi

cd "$PROJ"

echo "==> 1/6 Compilando (release)…"
swift build -c release --product VozLivre

echo "==> 2/6 Montando $APP…"
rm -rf "$APP_PATH"
mkdir -p "$APP_PATH/Contents/MacOS"
mkdir -p "$APP_PATH/Contents/Resources"
cp "$PROJ/.build/release/VozLivre" "$APP_PATH/Contents/MacOS/VozLivre"
cp "$PROJ/Info.plist" "$APP_PATH/Contents/Info.plist"
cp "$PROJ/assets/AppIcon.icns" "$APP_PATH/Contents/Resources/AppIcon.icns"

echo "==> 3/6 Embutindo os modelos (motor agora é biblioteca dentro do app)…"
# Modelo comprimido (q5_0): 1,01 GB no lugar de 2,88 GB, mesma taxa de erro medida.
cp "$PROJ/Vendor/whisper/ggml-large-v3-q5_0.bin" "$APP_PATH/Contents/Resources/ggml-large-v3-q5_0.bin"
# Detector de fala: sem ele o Whisper preenche silêncio com frases inventadas.
cp "$PROJ/Vendor/whisper/ggml-silero-v5.1.2.bin" "$APP_PATH/Contents/Resources/ggml-silero-v5.1.2.bin"
# Modo Reunião: o PDF do resumo renderiza diagramas com mermaid.
cp "$PROJ/Vendor/mermaid/mermaid.min.js" "$APP_PATH/Contents/Resources/mermaid.min.js"
# Amostra usada pela verificação de saúde para testar o reconhecimento.
cp "$PROJ/Vendor/amostra-saude.wav" "$APP_PATH/Contents/Resources/amostra-saude.wav"

echo "==> 4/6 Assinando (binário embutido + app)…"
codesign --force --sign "$IDENTITY" --timestamp=none "$APP_PATH"
codesign --verify --verbose "$APP_PATH"

# Portão de qualidade: mede a transcrição em áudios de referência e aborta se
# piorou. Existe porque toda regressão deste projeto foi descoberta em uso real.
# Para pular numa emergência: PULAR_TESTES=1 ./scripts/montar-e-instalar.sh
# Regras do Modo Reunião: lógica pura, roda em menos de um segundo e não precisa
# de áudio nem de rede. Vem antes da suíte de transcrição por ser a mais barata.
if [ -z "$PULAR_TESTES" ]; then
  echo "==> Conferindo a paginação da ata em PDF…"
  swift build -c release --product TestePDF > /dev/null 2>&1
  if ! "$PROJ/.build/release/TestePDF"; then
    echo "❌ A ata em PDF parou de paginar. Instalação abortada."
    echo "   Se for proposital: PULAR_TESTES=1 ./scripts/montar-e-instalar.sh"
    exit 1
  fi

  echo "==> Conferindo as regras do Modo Reunião…"
  swift build -c release --product TesteReuniao > /dev/null 2>&1
  if ! "$PROJ/.build/release/TesteReuniao"; then
    echo "❌ Uma regra do Modo Reunião quebrou. Instalação abortada."
    echo "   Se for proposital: PULAR_TESTES=1 ./scripts/montar-e-instalar.sh"
    exit 1
  fi
fi

if [ -z "$PULAR_TESTES" ] && [ -f "$PROJ/Testes/casos/casos.tsv" ]; then
  echo "==> Conferindo a transcrição longa do Modo Reunião…"
  swift build -c release --product TesteTranscricaoLonga > /dev/null 2>&1
  # pipefail: sem ele o código de saída seria o do `tail`, e o portão nunca fecharia.
  if ! ( set -o pipefail; "$PROJ/.build/release/TesteTranscricaoLonga" \
      "$PROJ/Vendor/whisper/ggml-large-v3-q5_0.bin" \
      "$PROJ/Vendor/whisper/ggml-silero-v5.1.2.bin" \
      "$PROJ/Testes/casos" 2>/dev/null | tail -12 ); then
    echo "❌ A transcrição longa piorou (frase sumiu, horário errado ou ruído virou texto). Instalação abortada."
    echo "   Se for proposital: PULAR_TESTES=1 ./scripts/montar-e-instalar.sh"
    exit 1
  fi

  echo "==> Verificando qualidade da transcrição…"
  swift build -c release --product TesteRegressao > /dev/null 2>&1
  if ! ( set -o pipefail; "$PROJ/.build/release/TesteRegressao" \
       "$PROJ/Vendor/whisper/ggml-large-v3-q5_0.bin" \
       "$PROJ/Vendor/whisper/ggml-silero-v5.1.2.bin" \
       "$PROJ/Testes/casos" 2>/dev/null | tail -14 ); then
    echo "❌ A transcrição piorou. Instalação abortada."
    echo "   Se for proposital: PULAR_TESTES=1 ./scripts/montar-e-instalar.sh"
    exit 1
  fi
fi

echo "==> 5/6 Instalando em /Applications…"
# Encerra QUALQUER instância antiga (qualquer caminho), evitando duplicatas órfãs.
pkill -f "VozLivre.app/Contents/MacOS/VozLivre" 2>/dev/null || true
sleep 1
rm -rf "/Applications/$APP"
cp -R "$APP_PATH" "/Applications/$APP"

echo "==> 6/6 Abrindo na barra de menu…"
open "/Applications/$APP"

echo "✅ Pronto. Procure o ícone de microfone na barra de menu (canto superior direito)."
