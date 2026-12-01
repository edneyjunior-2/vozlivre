# Ata em PDF: paginar de verdade e ganhar profundidade

status: no-ar (instalado 28/10/2026)
origem: 28/10/2026 — "o resumo em PDF está vindo com apenas 1 página"

## Problema

Duas causas somadas, medidas nos PDFs já gerados em ~/Documents/ResumosDeAula:

1. O PDF não pagina. `WKWebView.createPDF` com `WKPDFConfiguration()` padrão
   devolve UMA página do tamanho do conteúdo inteiro. Medido:
   27/10 = 816x1351 pt, 07/10 = 816x2209 pt, 21/10 = 816x1056 pt.
   Nada é perdido, mas o documento vira um rolo e todo visualizador mostra
   "1 página".
2. O prompt manda fazer ata "ENXUTA", proíbe "encher linguiça" e o teto de
   saída é 4096 tokens. Então o conteúdo também é curto.

## Critérios de aceitação

1. ⚠ Um HTML longo (equivalente a 3+ páginas) vira um PDF com 3 ou mais
   páginas, cada uma do tamanho de papel carta (612x792 pt, tolerância de 2pt).
   Crítico: é a regressão que já existe hoje em silêncio e ninguém percebeu
   porque o conteúdo não some, só deixa de paginar.
   [auto: Sources/TestePDF/main.swift]

2. Um HTML curto continua virando um PDF de 1 página carta — paginar não pode
   inflar documento pequeno. [auto: Sources/TestePDF/main.swift]

3. Títulos de seção não ficam órfãos no pé da página, e blocos não são
   partidos no meio quando cabem inteiros. [manual: é aparência de página]

4. A ata passa a cobrir cada assunto com contexto, o que foi dito e onde
   parou, além de decisões e números. Profundidade vem de cobrir MAIS do que
   foi dito, nunca de inflar o que foi dito — a proibição de inventar continua
   valendo e é mais importante que o tamanho. [manual: é julgamento de texto]

5. O teto de saída comporta a ata mais longa sem cortar no meio.
   [auto: Sources/TestePDF/main.swift verifica o valor configurado]

## Fora de escopo

Mudar o visual da ata (fontes, cores). Só paginação e profundidade.
