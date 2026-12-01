# Modo Reunião: gravar a tela (opcional)

status: pronto (falta instalar)
origem: 01/12/2026 — o dono precisou gravar a tela de uma reunião e o app não fazia.

## Critérios de aceitação

1. Interruptor "Gravar também a tela (vídeo)" no cartão Modo Reunião, desligado por
   padrão, lembrado entre usos, travado durante a reunião. [manual: aparência]
2. Ligado: a reunião gera `ResumosDeAula/<data>_tela.mp4` com vídeo H.264, som do Mac
   e microfone numa faixa. [verificado 01/12 com programa à parte: som tocado pelo
   próprio processo — fora da captura do sistema — saiu no arquivo pelo microfone]
3. Pausa para o vídeo; retomar abre `_tela-2.mp4`. [verificado 01/12: 2 partes]
4. O vídeo não é apagado depois da transcrição (fica fora de `sessoes/`).
5. Falha no vídeo avisa e não interrompe o áudio que gera a ata.
6. Janelas do próprio VozLivre ficam fora do vídeo.
