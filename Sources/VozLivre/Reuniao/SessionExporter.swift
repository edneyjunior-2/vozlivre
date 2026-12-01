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
    static func salvarTranscricao(_ sessao: SessaoExportada, parcial: Bool = false) throws -> URL {
        let texto = """
        # Transcrição da reunião — \(nomeBase(sessao.inicio))

        ## Áudio da reunião (as outras pessoas)

        \(sessao.transcricaoAula.isEmpty ? "(nada capturado)" : sessao.transcricaoAula)

        ## Sua fala (microfone)

        \(sessao.transcricaoVoce.isEmpty ? "(nada capturado)" : sessao.transcricaoVoce)
        """
        // Parcial (um canal falhou e o áudio foi guardado) leva outro nome: com
        // "_transcricao.md" a sessão sumiria do cartão "Recuperar" do painel.
        let sufixo = parcial ? "_transcricao-parcial.md" : "_transcricao.md"
        let url = pasta.appendingPathComponent("\(nomeBase(sessao.inicio))\(sufixo)")
        try texto.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Onde fica o vídeo da tela (opcional). Uma parte por trecho entre pausas:
    /// "_tela.mp4", depois "_tela-2.mp4", "_tela-3.mp4"…
    static func urlDoVideo(inicio: Date, parte: Int) -> URL {
        let sufixo = parte <= 1 ? "" : "-\(parte)"
        return pasta.appendingPathComponent("\(nomeBase(inicio))_tela\(sufixo).mp4")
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

// MARK: - Releitura de uma transcrição salva

extension SessionExporter {

    /// Desfaz o formato gravado por `salvarTranscricao`, devolvendo os dois canais.
    ///
    /// Necessário para gerar o resumo de novo sem regravar a reunião: a transcrição
    /// é a etapa cara, e ela já está em disco.
    static func separarTranscricao(_ texto: String) -> (aula: String, voz: String) {
        // Aceita o cabeçalho novo e o antigo: gravações feitas antes da renomeação
        // continuam podendo ser resumidas.
        let marcasAula = ["## Áudio da reunião (as outras pessoas)", "## Áudio da aula (sistema)"]
        let marcaVoz = "## Sua fala (microfone)"

        func limpar(_ trecho: Substring?) -> String {
            let s = (trecho.map(String.init) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return s == "(nada capturado)" ? "" : s
        }

        guard let inicioAula = marcasAula.compactMap({ texto.range(of: $0) }).first else {
            return ("", "")
        }
        if let inicioVoz = texto.range(of: marcaVoz) {
            return (limpar(texto[inicioAula.upperBound..<inicioVoz.lowerBound]),
                    limpar(texto[inicioVoz.upperBound...]))
        }
        return (limpar(texto[inicioAula.upperBound...]), "")
    }

    /// Recupera a data a partir do nome do arquivo (ex.: 2026-09-17_0903_transcricao.md),
    /// para o resumo regerado ficar com o mesmo nome-base da sessão original.
    static func dataDoNome(_ url: URL) -> Date? {
        let nome = url.deletingPathExtension().lastPathComponent
        let partes = nome.split(separator: "_")
        guard partes.count >= 2 else { return nil }
        let formatador = DateFormatter()
        formatador.dateFormat = "yyyy-MM-dd_HHmm"
        formatador.locale = Locale(identifier: "pt_BR")
        return formatador.date(from: "\(partes[0])_\(partes[1])")
    }

    /// Transcrições já salvas, da mais recente para a mais antiga.
    static func transcricoesSalvas() -> [URL] {
        let itens = (try? FileManager.default.contentsOfDirectory(
            at: pasta, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return itens
            .filter { $0.lastPathComponent.hasSuffix("_transcricao.md") }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                return da > db
            }
    }
}


// MARK: - Sessões em andamento e recuperação

extension SessionExporter {

    /// Onde o áudio bruto é gravado durante a reunião.
    ///
    /// Antes isso ia para a pasta temporária do sistema, com nome aleatório: se o app
    /// fechasse no meio, a reunião inteira se perdia — o áudio existia, mas ninguém
    /// jamais o encontraria. Aqui fica endereçável e recuperável.
    static var pastaDeSessoes: URL {
        let url = pasta.appendingPathComponent("sessoes", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func pastaDaSessao(inicio: Date) -> URL {
        let url = pastaDeSessoes.appendingPathComponent(nomeBasePublico(inicio), isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func nomeBasePublico(_ inicio: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd_HHmm"
        return f.string(from: inicio)
    }

    /// Gravações que ficaram para trás — o app fechou antes de transcrever.
    static func sessoesInterrompidas() -> [URL] {
        let itens = (try? FileManager.default.contentsOfDirectory(
            at: pastaDeSessoes, includingPropertiesForKeys: nil)) ?? []
        return itens.filter { pastaDaSessao in
            let aula = pastaDaSessao.appendingPathComponent("aula.wav")
            let voce = pastaDaSessao.appendingPathComponent("voce.wav")
            let temAudio = FileManager.default.fileExists(atPath: aula.path)
                || FileManager.default.fileExists(atPath: voce.path)
            // Já transcrita? Então não está pendente.
            let jaTranscrita = FileManager.default.fileExists(
                atPath: pasta.appendingPathComponent("\(pastaDaSessao.lastPathComponent)_transcricao.md").path)
            return temAudio && !jaTranscrita
        }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Quanto espaço as gravações pendentes estão ocupando.
    ///
    /// Áudio sem compressão a 48 kHz custa caro: cerca de 1,4 GB por hora de reunião,
    /// contando os dois canais. Por isso o áudio é apagado assim que a transcrição
    /// termina — só sobrevive o que ainda não foi aproveitado.
    static func espacoOcupadoPelasSessoes() -> Int64 {
        sessoesInterrompidas().reduce(0) { total, pastaDaSessao in
            let arquivos = (try? FileManager.default.contentsOfDirectory(
                at: pastaDaSessao, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            return total + arquivos.reduce(Int64(0)) { soma, f in
                soma + Int64((try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            }
        }
    }

    static func descartarSessao(_ pastaDaSessao: URL) {
        try? FileManager.default.removeItem(at: pastaDaSessao)
    }
}
