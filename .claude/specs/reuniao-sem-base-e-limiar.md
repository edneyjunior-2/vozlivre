# Modo Reunião: avisar quando falta base, e medir o limiar do JEV

status: no-ar (sem git neste diretório; limiar do JEV aguarda rotulagem)
origem: teste ao vivo de 27/10/2026, 1h47 de reunião real, 0 dicas entregues

## Problema

Na reunião de 27/10 o assistente processou ~25 perguntas e não entregou nenhuma
dica. Nenhuma falha técnica: o briefing carregado era "CRM Studio — prazos e
advocacia" e a reunião era sobre saldos e pagamentos, então a IA seguiu a regra
"sem base → IGNORAR". Correto, porém invisível: na tela, "não houve pergunta" e
"não sei responder" são o mesmo silêncio.

## Critérios de aceitação

1. A IA distingue dois motivos de não responder: `IGNORAR` (a fala não era
   pergunta dirigida ao usuário) e `SEM_BASE` (era, mas o material de apoio não
   cobre). [auto: Sources/TesteMeeting/main.swift]

2. Em `SEM_BASE`, a janela ao vivo mostra a pergunta com a nota "sem material de
   apoio sobre isso", em estilo apagado. Em `IGNORAR`, nada aparece.
   [manual: é aparência de janela]

3. Nenhuma das duas palavras-chave vaza como texto de dica, nem no streaming
   parcial. [auto: Sources/TesteMeeting/main.swift]

4. ⚠ Quando a resposta do Gemini não tiver texto, o diagnóstico registra o
   `finishReason` e o início do corpo, em vez de só "Resposta inesperada".
   Crítico porque sem isso a próxima falha volta a ser adivinhação.
   [auto: Sources/TesteMeeting/main.swift]

5. O limiar do JEV só muda de 0,88 se uma suíte com os casos reais do log de
   27/10 mostrar ganho. Sem medição, fica em 0,88.
   [auto: Sources/TesteMeeting/main.swift]

## Fora de escopo

Trocar o briefing é ação do usuário, não do código.
