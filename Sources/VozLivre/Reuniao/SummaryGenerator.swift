import Foundation
import NucleoVoz

enum SummaryError: LocalizedError, CustomStringConvertible {
    case semChave
    case redeFalhou(String)
    case respostaInvalida

    /// Sem isto, o sistema mostra "SummaryError error 0" em vez da explicação.
    var errorDescription: String? { description }

    var description: String {
        switch self {
        case .semChave:
            return "Configure a chave da API do Gemini no painel (aba Reunião) antes de gerar o resumo."
        case .redeFalhou(let m): return "Falha ao gerar resumo: \(m)"
        case .respostaInvalida: return "Resposta inesperada da API do Gemini."
        }
    }
}

/// Envia a transcrição (só o texto, já processado localmente pelo Whisper) para a API
/// do Gemini (Google) e devolve um resumo em HTML, pronto pra virar PDF.
/// Junta todas as partes de texto que o modelo devolveu.
///
/// Os modelos recentes do Gemini respondem em várias `parts`, e algumas carregam
/// raciocínio interno (`thought`) em vez da resposta. Ler só a primeira trazia um
/// fragmento solto — foi assim que a sugestão do assistente apareceu na tela como
/// ", ready to speak.".
///
/// NÃO apara espaços nas bordas, de propósito: com a resposta chegando em pedaços,
/// aparar cada pedaço colava as palavras da emenda — a sugestão apareceu na tela
/// como "Nósgarantimos". Quem monta o texto final é que apara, uma vez só.
func textoDasPartes(_ partes: [[String: Any]]) -> String {
    partes
        .filter { ($0["thought"] as? Bool) != true }
        .compactMap { $0["text"] as? String }
        .joined()
}

enum SummaryGenerator {
    /// O Google aposenta modelos e passa a responder 404 para os antigos — foi o
    /// que derrubou o resumo de uma reunião já transcrita. Se isso repetir, a
    /// mensagem de erro do próprio Google diz qual usar no lugar.
    private static let modelo = "gemini-3.6-flash"

    static func gerar(transcricaoAula: String, transcricaoVoce: String) async throws -> String {
        guard let apiKey = APIKeyStore.chave, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SummaryError.semChave
        }

        let prompt = SummaryPrompt.montar(transcricaoAula: transcricaoAula, transcricaoVoce: transcricaoVoce)

        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(modelo):generateContent?key=\(apiKey)") else {
            throw SummaryError.respostaInvalida
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let corpo: [String: Any] = [
            "systemInstruction": ["parts": [["text": SummaryPrompt.instrucoes]]],
            "contents": [["parts": [["text": prompt]]]],
            "generationConfig": ["maxOutputTokens": 16384]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: corpo)

        let (data, resposta) = try await URLSession.shared.data(for: request)

        guard let http = resposta as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let mensagem = String(data: data, encoding: .utf8) ?? "status desconhecido"
            throw SummaryError.redeFalhou(mensagem)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidatos = json["candidates"] as? [[String: Any]],
              let conteudo = candidatos.first?["content"] as? [String: Any],
              let partes = conteudo["parts"] as? [[String: Any]],
              case let texto = textoDasPartes(partes), !texto.isEmpty else {
            // "Resposta inesperada" sozinho não diz nada e transforma a próxima
            // falha em adivinhação. Bloqueio de segurança, corte por tokens e
            // recitação chegam todos assim e só se distinguem pelo finishReason.
            Diagnostico.registrar("Gemini sem texto: " + RespostaDaIA.motivoDaFalhaDoGemini(data))
            throw SummaryError.respostaInvalida
        }
        return texto.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
