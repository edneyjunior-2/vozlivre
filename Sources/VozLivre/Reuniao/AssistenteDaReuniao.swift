import NucleoVoz
import Foundation

/// Acompanha a reunião e sugere o que responder quando perguntam algo a você.
///
/// Só chama a API quando vale: um filtro de texto local descarta saudação, conversa
/// entre outras pessoas e comentário solto. Num teste com 14 falas, esse filtro pegou
/// as 6 perguntas reais e deixou passar 1 falso positivo — o suficiente para valer,
/// e barato o bastante para uma reunião inteira custar centavos.
@MainActor
final class AssistenteDaReuniao {

    /// (pergunta ouvida, sugestão de resposta) — chamado uma vez, no fim.
    var onDica: ((String, String) -> Void)?
    /// (pergunta, texto até agora) — chamado a cada pedaço que chega do modelo.
    ///
    /// Existe porque esperar a resposta inteira custa quase o dobro do tempo: medido
    /// em 21/10/2026, 1.984 ms para o texto completo contra 1.083 ms para a primeira
    /// palavra. Numa reunião, ver a frase se formando já permite começar a falar.
    var onDicaParcial: ((String, String) -> Void)?
    var onPensando: ((Bool) -> Void)?
    /// Avisado quando era pergunta para você e o briefing não tinha resposta.
    var onSemBase: ((String) -> Void)?
    var onErro: ((String) -> Void)?

    /// Quantas falas anteriores acompanham a pergunta, para a IA entender o assunto.
    private let tamanhoDoContexto = 12
    private var consultando = false
    private var ultimaConsulta = Date.distantPast
    /// Nunca mais de uma consulta a cada tantos segundos — evita rajada e conta alta.
    private let intervaloMinimo: TimeInterval = 6

    private let modelo = "gemini-3.6-flash"

    /// Decide se a fala merece uma sugestão e, se sim, pede uma.
    func considerar(_ fala: TranscricaoAoVivo.Fala, contexto: [TranscricaoAoVivo.Fala]) {
        guard fala.quem == .outros else { return }          // o que você diz não precisa de dica
        guard pareceDirigidaAVoce(fala.texto) else {
            Diagnostico.registrar("assistente: ignorou — não parece pergunta: \(fala.texto.prefix(45))")
            return
        }
        guard !consultando else {
            Diagnostico.registrar("assistente: ocupado, pulou uma")
            return
        }
        guard Date().timeIntervalSince(ultimaConsulta) >= intervaloMinimo else {
            Diagnostico.registrar("assistente: esperando o intervalo mínimo")
            return
        }
        consultando = true
        ultimaConsulta = Date()
        onPensando?(true)

        Task { @MainActor in
            defer { consultando = false; onPensando?(false) }

            // Peneira do meio e consulta rodam EM PARALELO, não em fila.
            //
            // A peneira leva ~380 ms e a primeira palavra da resposta ~1.080 ms;
            // em sequência, esses 380 ms entravam inteiros na espera. Disparando
            // juntos, o veredito quase sempre chega antes do primeiro pedaço de
            // texto, e a espera some.
            //
            // O preço é pagar algumas consultas que serão descartadas — centavos.
            // Nada é mostrado na tela antes do veredito chegar.
            let historico = contexto.suffix(3).map { "\($0.quem.rotulo): \($0.texto)" }
            vereditoDoFiltro = nil

            let filtro = Task { @MainActor [weak self] () -> Bool in
                let ok: Bool
                if ClassificadorJEV.configurado {
                    ok = await ClassificadorJEV.valeConsultar(fala.texto, contexto: historico)
                } else {
                    ok = await ClassificadorDePergunta.ehPerguntaParaMim(fala.texto, contexto: historico)
                }
                self?.vereditoDoFiltro = ok   // libera (ou não) o texto parcial
                return ok
            }
            Diagnostico.registrar("assistente: consultando — \(fala.texto.prefix(45))")

            do {
                async let veredito = filtro.value
                let dica = try await pedirSugestao(pergunta: fala.texto, contexto: contexto)
                guard await veredito else {
                    Diagnostico.registrar("assistente: filtro reprovou — sugestão descartada")
                    JanelaAoVivo.shared.estado.descartarEmAndamento(de: fala.texto)
                    return
                }
                let resposta = (dica ?? "").uppercased()
                if RespostaDaIA.ehSemBase(resposta) {
                    // Era pergunta para você, mas o briefing não cobre o assunto.
                    // Silêncio aqui é pior que nada: você não distingue "ninguém
                    // perguntou" de "perguntaram e eu não sei". A janela avisa.
                    Diagnostico.registrar("assistente: SEM BASE no briefing — \(fala.texto.prefix(45))")
                    JanelaAoVivo.shared.estado.descartarEmAndamento(de: fala.texto)
                    onSemBase?(fala.texto)
                } else if let dica, !dica.isEmpty, !RespostaDaIA.ehRecusa(resposta) {
                    Diagnostico.registrar("assistente: sugeriu — \(dica.prefix(45))")
                    onDica?(fala.texto, dica)
                } else {
                    Diagnostico.registrar("assistente: a IA respondeu IGNORAR")
                }
            } catch {
                Diagnostico.registrar("assistente: FALHOU — \(error.localizedDescription.prefix(70))")
                onErro?(error.localizedDescription)
            }
        }
    }


    /// Consulta o Claude, com a resposta chegando em pedaços.
    ///
    /// Modelo escolhido por medição (21/10/2026, mesmo briefing, 3 execuções):
    /// Haiku 4.5 entrega a primeira palavra em 656 ms, contra 1.012 ms do Haiku 5.5
    /// e 1.098 ms do Gemini 3.6 Flash. O 4.5 é o mais LENTO para terminar o texto
    /// (1.494 ms), mas isso não importa: a resposta se forma em ~340 ms e o que
    /// conta é quando dá para começar a ler.
    private func pedirAoClaude(chave: String, pergunta: String,
                               contexto: [TranscricaoAoVivo.Fala]) async throws -> String? {
        let historico = contexto.suffix(tamanhoDoContexto)
            .map { "\($0.quem.rotulo): \($0.texto)" }
            .joined(separator: "\n")

        let corpo: [String: Any] = [
            "model": modeloClaude,
            "max_tokens": 400,
            // Sem "temperature": o Haiku 5.5 recusa o parâmetro (está descontinuado
            // para ele) e devolve erro 400.
            "stream": true,
            "system": instrucaoDoSistema(),
            "messages": [["role": "user",
                          "content": "Reunião até agora:\n\(historico)\n\nÚltima fala: \"\(pergunta)\""]]
        ]
        guard let dados = try? JSONSerialization.data(withJSONObject: corpo),
              let url = URL(string: "https://api.anthropic.com/v1/messages") else {
            throw SummaryError.respostaInvalida
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(chave, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.timeoutInterval = 12
        req.httpBody = dados

        let (fluxo, resposta) = try await URLSession.shared.bytes(for: req)
        guard let http = resposta as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw SummaryError.redeFalhou("Claude respondeu \((resposta as? HTTPURLResponse)?.statusCode ?? 0)")
        }

        var acumulado = ""
        for try await linha in fluxo.lines where linha.hasPrefix("data: ") {
            guard let d = linha.dropFirst(6).data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  json["type"] as? String == "content_block_delta",
                  let delta = json["delta"] as? [String: Any],
                  let pedaco = delta["text"] as? String, !pedaco.isEmpty else { continue }
            acumulado += pedaco
            if vereditoDoFiltro == true, acumulado.count > 25,
               !RespostaDaIA.ehRecusa(acumulado) {
                onDicaParcial?(perguntaAtual, acumulado)
            }
        }
        let texto = acumulado.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !texto.isEmpty else { throw SummaryError.respostaInvalida }
        return texto
    }

    /// Peneira local, de graça. Só o que passa aqui chega a custar dinheiro.
    ///
    /// Erra em um caso conhecido: pergunta dirigida a outra pessoa pelo nome
    /// ("João, você consegue…") passa. Custa uma consulta desnecessária, não um erro
    /// visível — a IA responde IGNORAR e nada aparece.
    private func pareceDirigidaAVoce(_ texto: String) -> Bool {
        let s = texto.lowercased()

        // O "?" NÃO é mais obrigatório. Ao vivo, a transcrição corta a fala em
        // pedaços e a pergunta frequentemente chega sem a interrogação — era por
        // isso que o assistente ficava mudo numa reunião inteira.
        let interroga = s.contains("?")
        let segundaPessoa = ["você", "voce", "vocês", "voces", "seu ", "sua ", "teu ", "contigo",
                             "te pergunt", "pra você", "pra voce"]
            .contains { s.contains($0) }
        let aberta = ["o que", "qual", "quais", "como", "quant", "quando", "por que", "porque",
                      "me explica", "me fala", "me diz", "consegue", "poderia", "pode ",
                      "sabe se", "tem como", "dá pra", "da pra", "e aí", "certo"]
            .contains { s.contains($0) }
        let meuNome = Vocabulario.termosDoUsuario
            .filter { $0.count > 2 }
            .contains { s.contains($0.lowercased()) }

        // Trecho muito curto quase nunca carrega pergunta de verdade.
        guard s.split(separator: " ").count >= 4 else { return false }
        return interroga || segundaPessoa || aberta || meuNome
    }

    /// Modelo da Anthropic no assistente ao vivo.
    ///
    /// Escolhido por medição (21/10/2026, 6 perguntas sobre o mesmo briefing):
    /// o Haiku 5.5 começa a responder 200 ms depois do 4.5, mas TERMINA 212 ms
    /// antes — e, principalmente, acertou 12 de 12 contra 11 de 12.
    ///
    /// O ponto que decidiu: perguntado sobre faturamento, dado que NÃO existe no
    /// briefing, o 4.5 inventou ("estamos em validação de mercado, sem faturamento
    /// a reportar") enquanto o 5.5 respondeu "não tenho esse número aqui e prefiro
    /// não chutar". Numa reunião, uma invenção dessas sai pela boca do usuário como
    /// se fosse fato — custa muito mais que duzentos milissegundos.
    private let modeloClaude = "claude-haiku-5-5"

    /// A mesma instrução para os dois fornecedores, para a resposta não mudar de
    /// estilo conforme quem responde.
    private func instrucaoDoSistema() -> String {
        """
        Você acompanha uma reunião de trabalho e ajuda a pessoa que está usando o app.
        Escreva APENAS a frase que ela deve dizer em voz alta: até três frases curtas, \
        em português do Brasil. NÃO escreva cabeçalho, rótulo, aspas, explicação nem \
        marcação — só o texto falado. Comece pela resposta, sem rodeio nem saudação.

        Prefira conteúdo concreto — números, nomes, decisões — a generalidade. Se o \
        material de apoio tiver o dado, use o dado.
        Se a fala NÃO for uma pergunta dirigida a ela, responda exatamente: IGNORAR.
        Se FOR uma pergunta dirigida a ela, mas o material de apoio não tiver como \
        responder, responda exatamente: SEM_BASE. Não tente responder assim mesmo.
        Nunca invente número, prazo, nome ou valor que não esteja no contexto.

        \(BriefingDaReuniao.paraPrompt())
        """
    }

    private var perguntaAtual = ""
    /// `nil` enquanto a peneira ainda não respondeu. Nada vai para a tela nesse
    /// intervalo — mostrar e depois tirar seria pior que esperar.
    private var vereditoDoFiltro: Bool?

    private func pedirSugestao(pergunta: String,
                               contexto: [TranscricaoAoVivo.Fala]) async throws -> String? {
        perguntaAtual = pergunta

        // Claude Haiku 4.5 primeiro: entrega a primeira palavra em 656 ms contra
        // 1.098 ms do Gemini, com o mesmo briefing. Sem chave da Anthropic, segue
        // pelo Gemini, que também funciona.
        if let chaveClaude = APIKeyStore.chaveAnthropic, !chaveClaude.isEmpty {
            return try await pedirAoClaude(chave: chaveClaude, pergunta: pergunta, contexto: contexto)
        }
        guard let chave = APIKeyStore.chave, !chave.isEmpty else { throw SummaryError.semChave }

        let historico = contexto.suffix(tamanhoDoContexto)
            .map { "\($0.quem.rotulo): \($0.texto)" }
            .joined(separator: "\n")

        let instrucao = instrucaoDoSistema()

        let corpo: [String: Any] = [
            "systemInstruction": ["parts": [["text": instrucao]]],
            "contents": [["parts": [["text": """
            Reunião até agora:
            \(historico)

            Última fala: "\(pergunta)"
            """]]]],
            // Raciocínio interno DESLIGADO aqui, de propósito.
            //
            // Medido em 21/10/2026, mesma pergunta e mesmo contexto: com raciocínio,
            // 4.076 ms e 506 tokens gastos pensando; sem raciocínio, 1.627 ms e uma
            // resposta do mesmo tamanho e qualidade. Numa reunião, 2,4 segundos a
            // mais não compram nada — a resposta é de três frases, não um problema
            // a resolver.
            //
            // O raciocínio também era a causa de a sugestão aparecer cortada: ele
            // consumia a cota de saída e sobrava só o fim do texto.
            "generationConfig": [
                "maxOutputTokens": 600,
                "temperature": 0.3,
                "thinkingConfig": ["thinkingBudget": 0]
            ]
        ]

        // streamGenerateContent + SSE: os pedaços chegam conforme o modelo escreve.
        guard let url = URL(string:
            "https://generativelanguage.googleapis.com/v1beta/models/\(modelo):streamGenerateContent?alt=sse&key=\(chave)")
        else { throw SummaryError.respostaInvalida }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 12        // numa reunião, resposta atrasada não serve
        req.httpBody = try JSONSerialization.data(withJSONObject: corpo)

        let (fluxo, resposta) = try await URLSession.shared.bytes(for: req)
        guard let http = resposta as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw SummaryError.redeFalhou("resposta \((resposta as? HTTPURLResponse)?.statusCode ?? 0)")
        }

        var acumulado = ""
        for try await linha in fluxo.lines where linha.hasPrefix("data: ") {
            let corpo = linha.dropFirst(6)
            guard let dados = corpo.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: dados) as? [String: Any],
                  let candidatos = json["candidates"] as? [[String: Any]],
                  let conteudo = candidatos.first?["content"] as? [String: Any],
                  let partes = conteudo["parts"] as? [[String: Any]] else { continue }
            let pedaco = textoDasPartes(partes)
            guard !pedaco.isEmpty else { continue }
            acumulado += pedaco
            // Só mostra o parcial depois que já há frase suficiente para ler — texto
            // piscando letra a letra atrapalha mais do que ajuda.
            if vereditoDoFiltro == true, acumulado.count > 25,
               !RespostaDaIA.ehRecusa(acumulado) {
                onDicaParcial?(perguntaAtual, acumulado)
            }
        }
        let texto = acumulado.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !texto.isEmpty else { throw SummaryError.respostaInvalida }
        return texto
    }
}
