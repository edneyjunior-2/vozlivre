import AppKit

/// Desde o macOS 15.4 a Apple travou o acesso direto ao MediaRemote pra apps comuns
/// (erro "Operation not permitted") — só binários do próprio sistema têm a entitlement
/// necessária. O contorno usado pela comunidade (projeto open-source mediaremote-adapter,
/// BSD-3-Clause) é rodar o `/usr/bin/perl` do sistema — que TEM a permissão — carregando
/// um framework auxiliar embutido no app. Veja Vendor/mediaremote-adapter/.
struct MediaInfo {
    var titulo: String
    var artista: String
    var album: String
    var artwork: NSImage?
    var tocando: Bool
}

enum MediaRemoteCommand: Int {
    case play = 0
    case pause = 1
    case togglePlayPause = 2
    case nextTrack = 4
    case previousTrack = 5
}

final class MediaRemoteBridge: @unchecked Sendable {
    static let shared = MediaRemoteBridge()

    private let perl = "/usr/bin/perl"
    private let scriptPath: String?
    private let frameworkPath: String?

    private(set) var disponivel = false
    private var processoStream: Process?

    // Estado acumulado do stream: mensagens "diff" só trazem os campos que mudaram,
    // então precisa mesclar por cima do estado anterior (não substituir).
    private var estadoAcumulado: [String: Any] = [:]
    private var callbackAtualizacao: (@Sendable (MediaInfo?) -> Void)?

    private init() {
        scriptPath = Bundle.main.path(forResource: "mediaremote-adapter", ofType: "pl")
        frameworkPath = Bundle.main.privateFrameworksPath.map { "\($0)/MediaRemoteAdapter.framework" }
        disponivel = scriptPath != nil && frameworkPath != nil
            && FileManager.default.fileExists(atPath: frameworkPath ?? "")
    }

    /// Inicia o stream contínuo em segundo plano; chama `onAtualizacao` a cada mudança.
    /// O processo fica rodando indefinidamente (é assim que o adaptador funciona).
    func iniciarStream(onAtualizacao: @escaping @Sendable (MediaInfo?) -> Void) {
        guard disponivel, let scriptPath, let frameworkPath else { return }
        guard processoStream == nil else { return }
        callbackAtualizacao = onAtualizacao

        let processo = Process()
        processo.executableURL = URL(fileURLWithPath: perl)
        processo.arguments = [scriptPath, frameworkPath, "stream", "--no-artwork"]

        let pipe = Pipe()
        processo.standardOutput = pipe
        processo.standardError = FileHandle.nullDevice

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            guard let self else { return }
            let dados = handle.availableData
            guard !dados.isEmpty, let texto = String(data: dados, encoding: .utf8) else { return }
            for linha in texto.split(separator: "\n") {
                guard let linhaDados = linha.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: linhaDados) as? [String: Any],
                      let payload = json["payload"] as? [String: Any] else { continue }

                if json["diff"] as? Bool ?? false {
                    for (chave, valor) in payload { self.estadoAcumulado[chave] = valor }
                } else {
                    self.estadoAcumulado = payload
                }

                let info = Self.parsear(self.estadoAcumulado)
                let callback = self.callbackAtualizacao
                DispatchQueue.main.async { callback?(info) }
            }
        }

        do {
            try processo.run()
            processoStream = processo
        } catch {
            // Sem stream disponível — o app simplesmente não mostra controles de mídia.
        }
    }

    func enviarComando(_ comando: MediaRemoteCommand) {
        guard disponivel, let scriptPath, let frameworkPath else { return }
        let processo = Process()
        processo.executableURL = URL(fileURLWithPath: perl)
        processo.arguments = [scriptPath, frameworkPath, "send", String(comando.rawValue)]
        processo.standardOutput = FileHandle.nullDevice
        processo.standardError = FileHandle.nullDevice
        try? processo.run()
    }

    private static func parsear(_ payload: [String: Any]) -> MediaInfo? {
        guard let titulo = payload["title"] as? String, !titulo.isEmpty else { return nil }
        let artista = payload["artist"] as? String ?? ""
        let album = payload["album"] as? String ?? ""
        let tocando = payload["playing"] as? Bool ?? false
        return MediaInfo(titulo: titulo, artista: artista, album: album, artwork: nil, tocando: tocando)
    }
}
