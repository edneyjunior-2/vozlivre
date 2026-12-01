import Foundation
import FoundationModels

/// Decide, no próprio Mac, se uma fala é mesmo uma pergunta dirigida a você.
///
/// É a peneira do meio do funil. A primeira peneira é texto puro e deixa passar
/// coisa demais — "Ela apaga o pantone. Como ela é uma luz de reflexão…" passa só
/// por conter "como", e não é pergunta nenhuma. A terceira peneira é a API, que
/// custa dinheiro e tempo de rede.
///
/// Este estágio fica no meio porque roda no chip, de graça e em alguns décimos de
/// segundo: filtra o falso positivo antes de ele virar chamada paga.
///
/// Se o modelo local não estiver disponível neste Mac, a classificação devolve
/// `true` e o fluxo segue como antes — degradar para "consulta mais" é melhor que
/// deixar o assistente mudo.
@MainActor
enum ClassificadorDePergunta {

    static var disponivel: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    private static let instrucao = """
    Você lê uma fala capturada de uma reunião e responde se ela é uma pergunta \
    dirigida à pessoa que está usando o aplicativo.

    Responda APENAS com uma palavra:
    SIM  — se alguém está perguntando algo a ela e espera resposta.
    NAO  — se é afirmação, conversa entre outras pessoas, pergunta dirigida a \
    outro alguém pelo nome, saudação, ou pensamento em voz alta.

    Na dúvida entre os dois, responda SIM.
    """

    /// Classifica a fala. Devolve `true` quando vale consultar a IA de verdade.
    static func ehPerguntaParaMim(_ fala: String, contexto: [String]) async -> Bool {
        guard disponivel else { return true }   // sem modelo local, não barra nada

        let anteriores = contexto.suffix(3).joined(separator: "\n")
        let entrada = anteriores.isEmpty
            ? "Fala: \"\(fala)\""
            : "Ditas antes:\n\(anteriores)\n\nFala a classificar: \"\(fala)\""

        do {
            let sessao = LanguageModelSession(instructions: instrucao)
            let resposta = try await sessao.respond(to: entrada)
            let texto = resposta.content.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let sim = texto.hasPrefix("SIM")
            Diagnostico.registrar("classificador local: \(sim ? "SIM" : "NAO") — \(fala.prefix(40))")
            return sim
        } catch {
            // Falhou? Deixa passar. O estágio seguinte decide, e o pior caso é uma
            // consulta a mais — nunca um assistente que emudece.
            Diagnostico.registrar("classificador local: indisponível, deixando passar")
            return true
        }
    }
}
