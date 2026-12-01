import Foundation

enum SummaryError: Error, CustomStringConvertible {
    case semChave
    case redeFalhou(String)
    case respostaInvalida

    var description: String {
        switch self {
        case .semChave: return "Configure sua chave da API do Google (Gemini) no menu antes de gerar o resumo."
        case .redeFalhou(let m): return "Falha ao gerar resumo: \(m)"
        case .respostaInvalida: return "Resposta inesperada da API do Gemini."
        }
    }
}

/// Envia a transcrição (só o texto, já processado localmente pelo Whisper) para a API
/// do Gemini (Google) e devolve um resumo em HTML, pronto pra virar PDF.
enum SummaryGenerator {
    private static let modelo = "gemini-2.5-flash"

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
            "generationConfig": ["maxOutputTokens": 4096]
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
              let texto = partes.first?["text"] as? String else {
            throw SummaryError.respostaInvalida
        }
        return texto
    }
}
