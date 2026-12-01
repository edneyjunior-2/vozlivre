import Foundation

/// Contextos de reunião salvos por assunto — "CRM Studio", "Fazenda Lagoa",
/// "Tributário" — para escolher em vez de reescrever toda vez.
///
/// Ficam como arquivos de texto em `Documentos/VozLivre/Perfis`, de propósito: dá
/// para editar num editor comum, colar um documento inteiro, fazer cópia de
/// segurança ou versionar. Guardar dentro do app esconderia justamente o conteúdo
/// que mais precisa ser revisado — briefing desatualizado faz o assistente sugerir
/// informação errada com toda a confiança.
public enum PerfisDeReuniao {

    public static var pasta: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("VozLivre/Perfis", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Nomes disponíveis, em ordem alfabética.
    public static func listar() -> [String] {
        let itens = (try? FileManager.default.contentsOfDirectory(atPath: pasta.path)) ?? []
        return itens
            .filter { $0.hasSuffix(".txt") }
            .map { String($0.dropLast(4)) }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    public static func carregar(_ nome: String) -> String? {
        try? String(contentsOf: arquivo(nome), encoding: .utf8)
    }

    @discardableResult
    public static func salvar(nome: String, texto: String) -> Bool {
        let limpo = nomeSeguro(nome)
        guard !limpo.isEmpty else { return false }
        do {
            try texto.write(to: arquivo(limpo), atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    public static func excluir(_ nome: String) {
        try? FileManager.default.removeItem(at: arquivo(nomeSeguro(nome)))
    }

    public static func existe(_ nome: String) -> Bool {
        FileManager.default.fileExists(atPath: arquivo(nomeSeguro(nome)).path)
    }

    private static func arquivo(_ nome: String) -> URL {
        pasta.appendingPathComponent("\(nome).txt")
    }

    /// Tira o que quebraria um nome de arquivo, preservando acento e espaço.
    private static func nomeSeguro(_ nome: String) -> String {
        nome.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: ".", with: "")
    }
}
