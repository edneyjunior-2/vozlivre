# Modo Reunião: transcrição longa confiável

status: pronto (falta instalar)
origem: reunião de 01/12/2026 (22 min). O Whisper com VAD embutido devolveu um único
trecho de 00:29 a 19:52 com uma frase; sem VAD, 50 linhas inventadas ("Vamos lá" ×24,
"Obrigado", "A CIDADE NO BRASIL").

## Problema

A reunião inteira vai numa chamada só de `whisper_full` com `vad = true`. O VAD do
whisper.cpp concatena toda a fala num único buffer e transcreve esse buffer: os
horários se perdem e um trecho ruim contamina o resto. Em áudio com ruído, o modelo
preenche com frases-fantasma típicas.

## Solução

1. O app roda o VAD sozinho (`whisper_vad_segments_from_samples`) e obtém os trechos de fala.
2. Junta trechos vizinhos em blocos de até ~28 s (pausa ≤ 2 s entre eles).
3. Transcreve cada bloco numa chamada própria, com `no_context`, horários ligados e VAD desligado.
4. Descarta segmento-fantasma: só pontuação/música; `no_speech` alto com confiança baixa;
   frase da lista de fantasmas conhecidas com confiança baixa.
5. Remove repetição seguida do mesmo texto.
6. A transcrição salva leva `[mm:ss]` em cada fala.

## Critérios de aceitação

1. Áudio de teste montado com as frases de `Testes/casos` separadas por silêncio e
   ruído: todas as frases aparecem, em ordem, com WER médio ≤ 8%.
   [auto: Sources/TesteTranscricaoLonga]
2. Os horários de cada frase caem a até 2 s do ponto em que ela foi inserida.
   [auto: Sources/TesteTranscricaoLonga]
3. Trechos de ruído puro (sem fala) não geram texto. [auto: Sources/TesteTranscricaoLonga]
4. Nenhuma linha se repete em sequência na saída. [auto: Sources/TesteTranscricaoLonga]
5. ⚠ A gravação de 01/12 (só ruído e uma frase) não gera mais "Vamos lá"/"Obrigado"
   em série. [manual: o áudio é privado e não vai para o git]
6. O ditado (frases curtas) não muda: a suíte `TesteRegressao` continua passando.
   [auto: Sources/TesteRegressao]

## Fora de escopo

Separar quem falou (diarização). Gravação de tela opcional (spec própria).
