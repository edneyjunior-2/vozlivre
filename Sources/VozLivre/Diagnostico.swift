import AppKit
import Foundation

/// Registro técnico do que acontece em cada ditado, sempre ligado.
///
/// Diferente do histórico de ditados (que guarda o texto e é opcional), isto aqui
/// guarda só o funcionamento — dispositivo, formato, quantidade de áudio capturado,
/// erros. Existe porque houve mais de um problema em que "não funcionou" era tudo
/// que dava para saber, e sem isso o diagnóstico vira adivinhação.
enum Diagnostico {

    static var arquivo: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let pasta = docs.appendingPathComponent("VozLivre", isDirectory: true)
        try? FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        return pasta.appendingPathComponent("diagnostico.log")
    }

    private static let limiteDeBytes = 200_000   // ~2 mil linhas; corta o começo depois disso

    static func registrar(_ mensagem: String) {
        let agora = ISO8601DateFormatter()
        agora.timeZone = .current
        let linha = "\(agora.string(from: Date()))  \(mensagem)\n"

        let url = arquivo
        do {
            if !FileManager.default.fileExists(atPath: url.path) {
                try linha.write(to: url, atomically: true, encoding: .utf8)
                return
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            if let dados = linha.data(using: .utf8) { try handle.write(contentsOf: dados) }
        } catch {
            return
        }
        aparar()
    }

    /// Mantém o arquivo pequeno: descarta a metade mais antiga quando passa do limite.
    private static func aparar() {
        let url = arquivo
        guard let atributos = try? FileManager.default.attributesOfItem(atPath: url.path),
              let tamanho = atributos[.size] as? Int, tamanho > limiteDeBytes,
              let conteudo = try? String(contentsOf: url, encoding: .utf8) else { return }
        let linhas = conteudo.split(separator: "\n", omittingEmptySubsequences: false)
        let metade = linhas.suffix(linhas.count / 2).joined(separator: "\n")
        try? metade.write(to: url, atomically: true, encoding: .utf8)
    }

    static func revelarNoFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([arquivo])
    }
}
