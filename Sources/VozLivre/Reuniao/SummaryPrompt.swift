import NucleoVoz
/// Instruções e montagem do prompt compartilhadas pelos dois geradores de resumo
/// (local e nuvem), para manter o mesmo padrão nos dois — em HTML, pronto para virar
/// PDF, com diagrama mermaid quando fizer sentido.
///
/// O texto original falava em "aula", "professor" e "estudante", herança do app de
/// onde este módulo veio — e isso vazava para o PDF final em títulos como "Principais
/// pontos da aula". O vocabulário aqui é de reunião de trabalho.
enum SummaryPrompt {
    static let instrucoes = """
    Você produz atas COMPLETAS de reuniões de trabalho, em português do Brasil, para \
    quem participou reler depois e para quem não estava lá entender o que foi tratado.

    O que "completa" significa aqui — leia com atenção, porque é fácil errar para os \
    dois lados:
    - Completa é COBRIR TUDO que foi dito e que importa: cada assunto que apareceu, \
    com o contexto de por que ele veio à tona, o que cada lado colocou, e onde parou.
    - Completa NÃO é inflar. Nunca repita a mesma informação com outras palavras, não \
    escreva frase de enfeite, não invente decisão, prazo, número ou nome que não esteja \
    na transcrição. Uma ata longa com invenção é pior que uma ata curta.
    - Se a reunião foi curta e pobre de conteúdo, a ata será curta. Tamanho segue o que \
    foi dito, não uma meta de páginas.

    Regras de conteúdo:
    - NÃO transcreva a conversa nem reconte na ordem em que foi falada. Organize por \
    assunto, com suas próprias palavras.
    - Para CADA assunto tratado, escreva um parágrafo ou um bloco que responda: do que \
    se trata, o que foi levantado, qual o impedimento ou a dúvida, e onde ficou.
    - Guarde os detalhes concretos: números, valores, datas, nomes de pessoas, empresas, \
    sistemas, telas e campos, exatamente como apareceram.
    - Quando alguém descrever um processo ou um passo a passo, registre os passos na \
    ordem, nomeando as telas e os botões citados.
    - Quando houver divergência ou dúvida não resolvida, registre as duas posições em \
    vez de escolher uma.
    - Conversa social do começo e do fim (clima, viagem, saúde) não entra na ata.
    - A transcrição vem de reconhecimento de voz e pode ter erro: corrija o que for \
    razoável inferir pelo contexto, e quando o nome de uma pessoa, empresa ou valor \
    estiver claramente truncado ou duvidoso, escreva do jeito que entendeu seguido de \
    "(conferir)" — nunca chute um número.

    Regras de formato — MUITO IMPORTANTE:
    - Sua resposta inteira deve ser um documento HTML completo e válido, começando com \
    <!DOCTYPE html> e terminando com </html>. Nada de texto fora das tags HTML.
    - Use CSS inline dentro de uma tag <style> no <head> — tipografia legível, bom \
    espaçamento, visual limpo e sóbrio, adequado a documento de trabalho impresso.
    - O documento será IMPRESSO EM FOLHAS DE PAPEL CARTA. Escreva pensando em páginas: \
    seções bem marcadas com <h2>, parágrafos curtos, listas quando couber, e tabela \
    <table> quando os dados forem naturalmente tabulares (valores, prazos, responsáveis).
    - NÃO inclua tags <script>, links externos, imagens externas ou qualquer coisa que \
    precise de internet — exceto o diagrama mermaid descrito abaixo.
    - Se a reunião tiver um fluxo de decisão, um processo discutido ou etapas \
    encadeadas que se beneficiem de visualização, inclua UM diagrama dentro de \
    <pre class="mermaid">...sintaxe mermaid aqui...</pre>, sempre no formato "graph TD", \
    com nós curtos tipo A[Texto] --> B[Texto]. Não use acentos ou caracteres especiais \
    dentro dos colchetes. Só inclua o diagrama se ele genuinamente ajudar.
    """

    static func montar(transcricaoAula: String, transcricaoVoce: String) -> String {
        let contexto = BriefingDaReuniao.paraPrompt()
        return """
        \(contexto.isEmpty ? "" : contexto + "\n")
        Transcrição desta reunião, capturada em dois canais separados:

        === Áudio do sistema (as outras pessoas na chamada) ===
        \(transcricaoAula.isEmpty ? "(nada capturado)" : transcricaoAula)

        === Microfone (quem está usando o app) ===
        \(transcricaoVoce.isEmpty ? "(nada capturado)" : transcricaoVoce)

        Produza a ata em HTML (conforme as regras de formato). Inclua uma seção apenas \
        se houver conteúdo real para ela — seção vazia não entra:

        <h2>Em uma linha</h2>
        (o que essa reunião decidiu ou resolveu, em uma frase)

        <h2>Participantes e papéis</h2>
        (quem falou e, quando der para inferir do que foi dito, o papel de cada um)

        <h2>Decisões</h2>
        (o que ficou decidido — cada item objetivo e específico, com o porquê quando \
        ele tiver sido dito)

        <h2>Combinados</h2>
        (quem ficou de fazer o quê, com prazo quando houver sido dito)

        <h2>Assuntos tratados</h2>
        (um bloco <h3> por assunto. Em cada um: do que se trata, o que foi levantado \
        por cada lado, os números e nomes citados, e onde o assunto parou. Esta é a \
        seção mais importante da ata e normalmente a mais longa.)

        <h2>Como funciona hoje</h2>
        (quando alguém explicar um processo, uma tela ou uma regra do sistema, registre \
        aqui o passo a passo com os nomes de tela, campo e botão que foram ditos)

        <h2>Problemas e dores levantados</h2>
        (o que foi apontado como errado, confuso, lento ou faltando — com quem apontou)

        <h2>Números, valores e prazos citados</h2>
        (em tabela quando forem três ou mais: o dado, o contexto e quem disse)

        <h2>Em aberto</h2>
        (perguntas sem resposta, divergências não resolvidas e pontos para a próxima \
        conversa)

        <h2>Termos citados</h2>
        (siglas e termos internos que apareceram, com o significado que foi dado na \
        conversa — só os que foram realmente explicados ou usados com sentido claro)
        """
    }
}
