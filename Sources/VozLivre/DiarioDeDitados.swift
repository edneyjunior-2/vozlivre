import AppKit
import Foundation

/// Registro local do que acontece em cada ditado, para decidir com dado em vez de
/// memória.
///
/// Existe por dois motivos concretos:
/// 1. **Vocabulário** — as palavras que o motor erra aparecem no próprio histórico,
///    sem depender de alguém parar de trabalhar para anotar.
/// 2. **Disparo antecipado** — só vale construir se o intervalo entre a pessoa parar
///    de falar e tocar o atalho for maior que o tempo que o app leva para processar.
///    Esse intervalo é medido aqui.
///
/// Fica desligado por padrão: guardar tudo que foi ditado é decisão do usuário.
/// O arquivo nunca sai do Mac.
enum DiarioDeDitados {

    private static let chaveAtivo = "diarioAtivo"

    static var ativo: Bool {
        get { UserDefaults.standard.bool(forKey: chaveAtivo) }
        set { UserDefaults.standard.set(newValue, forKey: chaveAtivo) }
    }

    static var arquivo: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let pasta = docs.appendingPathComponent("VozLivre", isDirectory: true)
        try? FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        return pasta.appendingPathComponent("diario.tsv")
    }

    private static let cabecalho =
        "quando\tfala_s\treacao_ms\ttranscricao_ms\tpalavras\ttexto\n"

    /// Anota um ditado. Silencioso: se o registro falhar, o ditado não pode quebrar.
    ///
    /// - Parameters:
    ///   - duracaoDaFala: quanto tempo o microfone ficou aberto.
    ///   - reacao: intervalo entre a última voz detectada e o toque para parar.
    ///     É o número que decide o disparo antecipado — se for menor que o tempo de
    ///     transcrição, antecipar não ganha nada.
    ///   - transcricao: quanto o motor levou.
    static func anotar(duracaoDaFala: TimeInterval,
                       reacao: TimeInterval?,
                       transcricao: TimeInterval,
                       texto: String) {
        guard ativo else { return }

        let limpo = texto
            .replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        let formatador = ISO8601DateFormatter()
        formatador.timeZone = .current
        let linha = [
            formatador.string(from: Date()),
            String(format: "%.1f", duracaoDaFala),
            reacao.map { String(format: "%.0f", $0 * 1000) } ?? "",
            String(format: "%.0f", transcricao * 1000),
            String(limpo.split(separator: " ").count),
            limpo
        ].joined(separator: "\t") + "\n"

        let url = arquivo
        do {
            if !FileManager.default.fileExists(atPath: url.path) {
                try cabecalho.write(to: url, atomically: true, encoding: .utf8)
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            if let dados = linha.data(using: .utf8) { try handle.write(contentsOf: dados) }
        } catch {
            // De propósito em silêncio: o histórico é secundário ao ditado funcionar.
        }
    }

    static var quantidadeDeLinhas: Int {
        guard let conteudo = try? String(contentsOf: arquivo, encoding: .utf8) else { return 0 }
        return max(0, conteudo.split(separator: "\n").count - 1)
    }

    static func apagar() {
        try? FileManager.default.removeItem(at: arquivo)
    }

    static func revelarNoFinder() {
        let url = FileManager.default.fileExists(atPath: arquivo.path)
            ? arquivo : arquivo.deletingLastPathComponent()
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}