import Foundation
import FoundationModels

enum LocalSummaryError: LocalizedError, CustomStringConvertible {
    case indisponivel(String)
    case falhou(String)

    var errorDescription: String? { description }

    var description: String {
        switch self {
        case .indisponivel(let m): return "Resumo local indisponível — \(m)"
        case .falhou(let m):       return "Falha ao gerar resumo local: \(m)"
        }
    }
}

/// Gera o resumo 100% on-device, no Neural Engine, usando o Foundation Models da Apple
/// (Apple Intelligence). Grátis, offline, nada sai do Mac — mas é um modelo bem menor
/// que o Gemini, então o resumo (e o HTML gerado) tende a ser mais simples.
enum LocalSummaryGenerator {

    static var disponibilidade: SystemLanguageModel.Availability {
        SystemLanguageModel.default.availability
    }

    static var disponivel: Bool {
        if case .available = disponibilidade { return true }
        return false
    }

    static var motivoIndisponibilidade: String {
        guard case .unavailable(let motivo) = disponibilidade else { return "" }
        switch motivo {
        case .deviceNotEligible:
            return "este Mac não é compatível com a Apple Intelligence."
        case .appleIntelligenceNotEnabled:
            return "ative a Apple Intelligence em Ajustes do Sistema › Apple Intelligence e Siri."
        case .modelNotReady:
            return "o modelo ainda está sendo preparado/baixado — tente de novo em instantes."
        @unknown default:
            return "motivo desconhecido."
        }
    }

    static func gerar(transcricaoAula: String, transcricaoVoce: String) async throws -> String {
        guard disponivel else {
            throw LocalSummaryError.indisponivel(motivoIndisponibilidade)
        }

        let session = LanguageModelSession(instructions: SummaryPrompt.instrucoes)
        let prompt = SummaryPrompt.montar(transcricaoAula: transcricaoAula, transcricaoVoce: transcricaoVoce)

        do {
            let resposta = try await session.respond(to: prompt)
            return resposta.content
        } catch {
            throw LocalSummaryError.falhou(error.localizedDescription)
        }
    }
}
