#!/bin/bash
# Prepara tudo que o VozLivre precisa e que não cabe no Git:
#   1. compila o whisper.cpp como biblioteca estática (com Metal)
#   2. baixa o modelo de transcrição e o de detecção de fala
# Roda uma vez só. Precisa de: cmake, git, curl e as ferramentas de linha de
# comando do Xcode.
set -e

PROJ="$(cd "$(dirname "$0")/.." && pwd)"
VERSAO_WHISPER="v1.9.1"
TRABALHO="$PROJ/.preparar"
LIB="$PROJ/Vendor/whisper-lib"
MODELOS="$PROJ/Vendor/whisper"

command -v cmake >/dev/null || { echo "❌ cmake não encontrado. Instale com: brew install cmake"; exit 1; }

echo "==> 1/3 Baixando o whisper.cpp $VERSAO_WHISPER…"
mkdir -p "$TRABALHO"
if [ ! -d "$TRABALHO/whispercpp" ]; then
  git clone --depth 1 --branch "$VERSAO_WHISPER" https://github.com/ggml-org/whisper.cpp "$TRABALHO/whispercpp"
fi

echo "==> 2/3 Compilando o motor como biblioteca (Metal embutido)…"
cd "$TRABALHO/whispercpp"
cmake -B build-static \
  -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON \
  -DBUILD_SHARED_LIBS=OFF \
  -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_TESTS=OFF \
  -DCMAKE_BUILD_TYPE=Release > /dev/null
cmake --build build-static -j"$(sysctl -n hw.ncpu)" --config Release > /dev/null

mkdir -p "$LIB/lib" "$LIB/include"
find build-static -name "*.a" ! -name "libcommon.a" ! -name "libparakeet.a" \
  -exec cp {} "$LIB/lib/" \;
cp include/whisper.h "$LIB/include/"
cp ggml/include/*.h "$LIB/include/"
# Os mesmos cabeçalhos precisam estar visíveis ao alvo C do SwiftPM.
cp "$LIB/include/"*.h "$PROJ/Sources/CWhisper/include/"

echo "==> 3/3 Baixando os modelos (~1 GB)…"
mkdir -p "$MODELOS"

# Baixa um arquivo e só o aceita se o SHA-256 bater. Revisão do Hugging Face fixa
# (não "main"), pra o arquivo não mudar por baixo dos hashes.
#   - curl --fail: erro HTTP (404, 429…) não vira um ".bin" com página de erro dentro
#   - baixa em ".part" e resume (-C -) se a rede cair; só vira o nome final no fim
#   - arquivo já existente com hash errado (download antigo quebrado) é baixado de novo
baixar() {
  local destino="$1" url="$2" sha_esperado="$3" descricao="$4"
  if [ -f "$destino" ] && [ "$(shasum -a 256 "$destino" | cut -d' ' -f1)" = "$sha_esperado" ]; then
    echo "    $descricao: já baixado e conferido."
    return
  fi
  rm -f "$destino"
  echo "    $descricao…"
  if ! curl -fL --retry 3 --retry-delay 2 -C - --progress-bar -o "$destino.part" "$url"; then
    echo "❌ Falha ao baixar $descricao. Rode o script de novo: ele continua de onde parou."
    exit 1
  fi
  if [ "$(shasum -a 256 "$destino.part" | cut -d' ' -f1)" != "$sha_esperado" ]; then
    rm -f "$destino.part"
    echo "❌ $descricao chegou corrompido (SHA-256 não confere). Rode o script de novo."
    exit 1
  fi
  mv "$destino.part" "$destino"
}

BASE="https://huggingface.co"
baixar "$MODELOS/ggml-large-v3-q5_0.bin" \
  "$BASE/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-large-v3-q5_0.bin" \
  "d75795ecff3f83b5faa89d1900604ad8c780abd5739fae406de19f23ecd98ad1" \
  "modelo de transcrição (large-v3 q5_0, 1,01 GB)"
baixar "$MODELOS/ggml-silero-v5.1.2.bin" \
  "$BASE/ggml-org/whisper-vad/resolve/9ffd54a1e1ee413ddf265af9913beaf518d1639b/ggml-silero-v5.1.2.bin" \
  "29940d98d42b91fbd05ce489f3ecf7c72f0a42f027e4875919a28fb4c04ea2cf" \
  "detector de fala (Silero, 885 KB)"

echo
echo "✅ Pronto. Agora rode: ./scripts/montar-e-instalar.sh"
