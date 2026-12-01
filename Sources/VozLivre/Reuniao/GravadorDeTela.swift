@preconcurrency import ScreenCaptureKit
import AVFoundation
import AppKit

/// Grava um vídeo da tela durante a reunião — só quando o usuário liga a opção.
///
/// Um arquivo .mp4 com a tela, o som do Mac (os outros participantes) e o
/// microfone. É independente da gravação de áudio que alimenta a transcrição: se
/// o vídeo falhar, a reunião continua sendo gravada e transcrita normalmente.
///
/// As janelas do próprio VozLivre (dicas ao vivo, painel) ficam fora do vídeo.
///
/// Quem chama deve SERIALIZAR `iniciar`/`parar` (o `RecordingController` usa uma
/// fila de tarefas). Mesmo assim, cada `parar` retira o seu stream de forma atômica
/// e só espera o fim do SEU arquivo, para um início e uma parada sobrepostos nunca
/// deixarem um vídeo sem fechar.
final class GravadorDeTela: NSObject, @unchecked Sendable {
    private var stream: SCStream?
    private var saida: SCRecordingOutput?
    /// Uma espera por gravação, casada pelo próprio `SCRecordingOutput`.
    private var esperas: [ObjectIdentifier: CheckedContinuation<Void, Never>] = [:]
    private var _arquivos: [URL] = []
    private let lock = NSLock()

    var onErro: ((String) -> Void)?

    /// Arquivos gravados nesta reunião (um por trecho entre pausas).
    var arquivos: [URL] { lock.withLock { _arquivos } }
    var gravando: Bool { lock.withLock { stream != nil } }

    func iniciar(destino: URL) async throws {
        let conteudo = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let principal = CGMainDisplayID()
        guard let tela = conteudo.displays.first(where: { $0.displayID == principal }) ?? conteudo.displays.first else {
            throw SystemAudioCapture.ErroCaptura.semTela
        }
        let euMesmo = conteudo.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filtro = SCContentFilter(display: tela, excludingApplications: euMesmo, exceptingWindows: [])

        let config = SCStreamConfiguration()
        // Resolução em pontos (1x): legível para rever a reunião, e cerca de um
        // quarto do tamanho de arquivo do Retina.
        config.width = tela.width
        config.height = tela.height
        config.minimumFrameInterval = CMTime(value: 1, timescale: 15)
        config.showsCursor = true
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48000
        config.channelCount = 2
        config.captureMicrophone = true   // entra misturado ao som do Mac (testado em 01/12/2026)

        let rc = SCRecordingOutputConfiguration()
        rc.outputURL = destino
        rc.outputFileType = .mp4
        rc.videoCodecType = .h264

        let novaSaida = SCRecordingOutput(configuration: rc, delegate: self)
        let novoStream = SCStream(filter: filtro, configuration: config, delegate: self)
        try novoStream.addRecordingOutput(novaSaida)
        try await novoStream.startCapture()

        // Se havia um stream antigo (não deveria, com a fila), ele é parado em vez de
        // ficar órfão gravando.
        let antigo: (SCStream, SCRecordingOutput)? = lock.withLock {
            let a = stream.flatMap { s in saida.map { (s, $0) } }
            stream = novoStream
            saida = novaSaida
            _arquivos.append(destino)
            return a
        }
        if let antigo { await encerrar(antigo.0, antigo.1) }
    }

    /// Para e espera o arquivo ser fechado (até 10 s), para o .mp4 não ficar truncado.
    func parar() async {
        // Retira o stream ATÔMICAMENTE no início: um `iniciar` concorrente grava o
        // seu sem ser apagado por esta parada.
        let atual: (SCStream, SCRecordingOutput)? = lock.withLock {
            let a = stream.flatMap { s in saida.map { (s, $0) } }
            stream = nil
            saida = nil
            return a
        }
        guard let atual else { return }
        await encerrar(atual.0, atual.1)
    }

    func recomecar() { lock.withLock { _arquivos.removeAll() } }

    private func encerrar(_ s: SCStream, _ out: SCRecordingOutput) async {
        let chave = ObjectIdentifier(out)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            lock.withLock { esperas[chave] = c }
            Task {
                try? await s.stopCapture()
                // Rede de segurança se o aviso de fim não vier: libera só ESTA espera.
                // `out` fica retido aqui de propósito: sem isso o endereço (a chave)
                // poderia ser reaproveitado por outra gravação e liberada cedo.
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                withExtendedLifetime(out) { self.liberar(chave) }
            }
        }
    }

    private func liberar(_ chave: ObjectIdentifier) {
        let c = lock.withLock { esperas.removeValue(forKey: chave) }
        c?.resume()
    }
}

extension GravadorDeTela: SCRecordingOutputDelegate {
    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        liberar(ObjectIdentifier(recordingOutput))
    }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        onErro?(error.localizedDescription)
        liberar(ObjectIdentifier(recordingOutput))
    }
}

extension GravadorDeTela: SCStreamDelegate {
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onErro?(error.localizedDescription)
        // Stream que caiu sozinho sai do estado: a próxima parada não fica 10 s
        // esperando um fim que não vem.
        lock.withLock {
            if self.stream === stream {
                self.stream = nil
                self.saida = nil
            }
        }
    }
}
