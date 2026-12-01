import Foundation

/// Lógica pura sobre o que a IA devolve no Modo Reunião.
///
/// Mora aqui, e não dentro do app, para poder ser testada sem abrir janela,
/// sem microfone e sem rede: é o tipo de regra que quebra em silêncio e só
/// aparece no meio de uma reunião de verdade.
public enum RespostaDaIA {

    /// Respostas de controle: não são texto para mostrar na tela.
    ///
    /// `IGNORAR` = a fala não era pergunta dirigida a você.
    /// `SEM_BASE` = era, mas o material de apoio não cobre o assunto.
    public static let palavrasDeRecusa = ["IGNORAR", "SEM_BASE"]

    /// Verdadeiro quando o texto é (ou ainda vai se tornar) uma recusa.
    ///
    /// O prefixo parcial conta: durante o streaming, `"SEM_B"` já vai virar
    /// `SEM_BASE`, e deixar isso piscar na janela mostraria a palavra-chave
    /// crua para o usuário.
    public static func ehRecusa(_ texto: String) -> Bool {
        let t = texto.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        for palavra in palavrasDeRecusa where t.hasPrefix(palavra) || palavra.hasPrefix(t) {
            return true
        }
        return false
    }

    /// Verdadeiro só quando a recusa é a de falta de material.
    public static func ehSemBase(_ texto: String) -> Bool {
        texto.uppercased().trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("SEM_BASE")
    }

    /// Extrai de uma resposta do Gemini sem texto o que explica por que ela
    /// veio assim. Sem isso, "resposta inesperada" vira adivinhação na próxima
    /// vez — bloqueio de segurança, corte por tokens e recitação chegam todos
    /// com a mesma cara e só se distinguem pelo `finishReason`.
    public static func motivoDaFalhaDoGemini(_ data: Data) -> String {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let erro = json?["error"] as? [String: Any],
           let msg = erro["message"] as? String {
            return "erro da API — \(msg.prefix(90))"
        }
        let candidato = (json?["candidates"] as? [[String: Any]])?.first
        let razao = candidato?["finishReason"] as? String ?? "sem finishReason"
        var partes = ["finishReason=\(razao)"]
        if let bloqueio = (json?["promptFeedback"] as? [String: Any])?["blockReason"] as? String {
            partes.append("blockReason=\(bloqueio)")
        }
        if razao == "MAX_TOKENS" {
            partes.append("(o raciocínio consumiu a cota antes do texto)")
        }
        if partes.count == 1 {
            let corpo = String(decoding: data.prefix(160), as: UTF8.self)
                .replacingOccurrences(of: "\n", with: " ")
            partes.append("corpo: \(corpo)")
        }
        return partes.joined(separator: " ")
    }
}
