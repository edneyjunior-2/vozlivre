import Foundation

struct SessaoExportada {
    let inicio: Date
    let transcricaoAula: String
    let transcricaoVoce: String
}

/// Salva a transcrição bruta e o resumo final em ~/Documents/ResumosDeAula.
enum SessionExporter {
    static var pasta: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let pasta = docs.appendingPathComponent("ResumosDeAula", isDirectory: true)
        try? FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        return pasta
    }

    private static func nomeBase(_ inicio: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd_HHmm"
        return f.string(from: inicio)
    }

    @discardableResult
    static func salvarTranscricao(_ sessao: SessaoExportada) throws -> URL {
        let texto = """
        # Transcrição — \(nomeBase(sessao.inicio))

        ## Áudio da aula (sistema)

        \(sessao.transcricaoAula.isEmpty ? "(nada capturado)" : sessao.transcricaoAula)

        ## Sua fala (microfone)

        \(sessao.transcricaoVoce.isEmpty ? "(nada capturado)" : sessao.transcricaoVoce)
        """
        let url = pasta.appendingPathComponent("\(nomeBase(sessao.inicio))_transcricao.md")
        try texto.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @discardableResult
    static func salvarResumoPDF(_ dadosPDF: Data, inicio: Date) throws -> URL {
        let url = pasta.appendingPathComponent("\(nomeBase(inicio))_resumo.pdf")
        try dadosPDF.write(to: url, options: .atomic)
        return url
    }

    /// Usado só quando a geração do PDF falha — pelo menos o texto do resumo não se perde.
    @discardableResult
    static func salvarResumoHTMLDeEmergencia(_ html: String, inicio: Date) throws -> URL {
        let url = pasta.appendingPathComponent("\(nomeBase(inicio))_resumo.html")
        try html.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
