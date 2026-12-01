import Foundation

enum WhisperError: Error, CustomStringConvertible {
    case binarioNaoEncontrado
    case modeloNaoEncontrado
    case falhouExecucao(String)
    case saidaVazia

    var description: String {
        switch self {
        case .binarioNaoEncontrado: return "Motor de transcrição (whisper-cli) não encontrado no app."
        case .modeloNaoEncontrado:  return "Modelo de transcrição não encontrado no app."
        case .falhouExecucao(let m): return "Falha na transcrição: \(m)"
        case .saidaVazia: return "Nenhuma fala detectada."
        }
    }
}

/// Transcreve um arquivo de áudio usando o whisper.cpp embutido no app (roda 100% local,
/// mais preciso que o motor nativo da Apple para português — usa Metal/Accelerate do Mac).
enum WhisperEngine {
    private static var binario: URL? {
        Bundle.main.url(forResource: "whisper-cli", withExtension: nil)
    }
    private static var modelo: URL? {
        // Modelo comprimido (q5_0): 1,01 GB no lugar de 2,88 GB, com a MESMA taxa
        // de erro medida (3,8% em áudio limpo) e quase o dobro da velocidade de
        // carga. O antigo fica como reserva, para instalações que ainda o tenham.
        Bundle.main.url(forResource: "ggml-large-v3-q5_0", withExtension: "bin")
            ?? Bundle.main.url(forResource: "ggml-large-v3", withExtension: "bin")
    }

    static func transcrever(arquivoWav: URL, idioma: String = "pt") async throws -> String {
        guard let binario, FileManager.default.fileExists(atPath: binario.path) else {
            throw WhisperError.binarioNaoEncontrado
        }
        guard let modelo, FileManager.default.fileExists(atPath: modelo.path) else {
            throw WhisperError.modeloNaoEncontrado
        }

        let prefixoSaida = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let arquivoTxt = URL(fileURLWithPath: prefixoSaida.path + ".txt")
        defer { try? FileManager.default.removeItem(at: arquivoTxt) }

        let processo = Process()
        processo.executableURL = binario
        processo.arguments = [
            "-m", modelo.path,
            "-f", arquivoWav.path,
            "-l", idioma,
            "-nt",
            "-otxt",
            "-of", prefixoSaida.path,
            // Contexto em português ajuda bastante em falas curtas/isoladas, que são
            // o caso mais difícil pro Whisper (pouco contexto pra desambiguar).
            "--prompt", "Transcrição em português do Brasil, com pontuação normal."
        ]
        processo.standardOutput = FileHandle.nullDevice
        let pipeErro = Pipe()
        processo.standardError = pipeErro

        try await withCheckedThrowingContinuation { (continuacao: CheckedContinuation<Void, Error>) in
            processo.terminationHandler = { proc in
                if proc.terminationStatus == 0 {
                    continuacao.resume()
                } else {
                    let dados = pipeErro.fileHandleForReading.readDataToEndOfFile()
                    let msg = String(data: dados, encoding: .utf8) ?? "status \(proc.terminationStatus)"
                    continuacao.resume(throwing: WhisperError.falhouExecucao(msg))
                }
            }
            do {
                try processo.run()
            } catch {
                continuacao.resume(throwing: WhisperError.falhouExecucao(error.localizedDescription))
            }
        }

        let texto = (try? String(contentsOf: arquivoTxt, encoding: .utf8)) ?? ""
        let limpo = texto.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !limpo.isEmpty else { throw WhisperError.saidaVazia }
        return limpo
    }
}
