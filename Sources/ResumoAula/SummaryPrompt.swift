/// Instruções e montagem do prompt compartilhadas pelos dois geradores de resumo
/// (local e nuvem), pra manter o mesmo padrão de resumo enxuto nos dois — agora em
/// HTML (não Markdown), pronto pra virar PDF, com diagrama mermaid quando fizer sentido.
enum SummaryPrompt {
    static let instrucoes = """
    Você cria resumos ENXUTOS de aulas gravadas via Zoom, para um estudante brasileiro \
    revisar rapidamente antes da prova.

    Regras de conteúdo:
    - NÃO transcreva nem reconte a fala. Resuma com suas próprias palavras.
    - Foque só no que é realmente importante: os principais pontos abordados, conceitos-chave \
    e definições citadas. Cite nomes, fórmulas, datas e números específicos quando aparecerem.
    - Seja direto e específico — nada de encher linguiça pra parecer mais completo.
    - Se pouca coisa relevante foi dita, o resumo deve ser curto mesmo. Não invente conteúdo \
    que não esteja implícito na transcrição.
    - Responda sempre em português do Brasil.

    Regras de formato — MUITO IMPORTANTE:
    - Sua resposta inteira deve ser um documento HTML completo e válido, começando com \
    <!DOCTYPE html> e terminando com </html>. Nada de texto fora das tags HTML.
    - Use CSS inline dentro de uma tag <style> no <head> — tipografia legível, bom espaçamento, \
    visual limpo (cores suaves, hierarquia clara com títulos). Pense em como ficaria bonito \
    impresso em PDF.
    - NÃO inclua tags <script>, links externos, imagens externas ou qualquer coisa que precise \
    de internet — exceto o diagrama mermaid descrito abaixo.
    - Se a aula tiver uma sequência clara de tópicos OU uma estrutura de conceitos \
    relacionados que se beneficie de visualização, inclua UM diagrama dentro de \
    <pre class="mermaid">...sintaxe mermaid aqui...</pre>, sempre no formato "graph TD" \
    (o mais confiável), com nós curtos tipo A[Texto] --> B[Texto]. Pra sequência \
    cronológica, encadeie os nós em ordem (A --> B --> C...). Pra mapa mental de conceitos \
    relacionados, ramifique a partir do tema central. Não use acentos ou caracteres especiais \
    dentro dos colchetes dos nós — só o texto simples. Só inclua o diagrama se genuinamente \
    ajudar a visualizar algo — muitas aulas não têm estrutura que justifique um, e nesse caso \
    não inclua nenhum.
    """

    static func montar(transcricaoAula: String, transcricaoVoce: String) -> String {
        """
        Transcrição bruta desta aula (gerada por reconhecimento de voz local — pode ter \
        pequenos erros, corrija o que for razoável inferir pelo contexto):

        === Áudio do sistema (professor, colegas, o que tocou na aula) ===
        \(transcricaoAula.isEmpty ? "(nada capturado)" : transcricaoAula)

        === Microfone (o próprio estudante) ===
        \(transcricaoVoce.isEmpty ? "(nada capturado)" : transcricaoVoce)

        Produza o resumo em HTML (conforme as regras de formato). Inclua uma seção só se \
        houver conteúdo real pra ela:

        <h2>Principais pontos da aula</h2>
        (lista dos assuntos e conceitos mais importantes — cada item, 1 a 2 linhas, específico)

        <h2>Tarefas e avisos</h2>
        (só se algo foi pedido ou avisado)

        <h2>Dúvidas em aberto</h2>
        (só se ficou alguma pergunta sem resposta)
        """
    }
}
