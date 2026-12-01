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
final class GravadorDeTela: NSObject, @unchecked Sendable {
    private var stream: SCStream?
    private var saida: SCRecordingOutput?
    private var aoTerminar: CheckedContinuation<Void, Never>?
    private let lock = NSLock()

    /// Arquivos gravados nesta reunião (um por trecho entre pausas).
    private(set) var arquivos: [URL] = []
    var onErro: ((String) -> Void)?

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
        config.captureMicrophone = true

        let rc = SCRecordingOutputConfiguration()
        rc.outputURL = destino
        rc.outputFileType = .mp4
        rc.videoCodecType = .h264

        let novaSaida = SCRecordingOutput(configuration: rc, delegate: self)
        let novoStream = SCStream(filter: filtro, configuration: config, delegate: self)
        try novoStream.addRecordingOutput(novaSaida)
        try await novoStream.startCapture()

        lock.withLock {
            stream = novoStream
            saida = novaSaida
            arquivos.append(destino)
        }
    }

    /// Para e espera o arquivo ser fechado (até 10 s), para o .mp4 não ficar truncado.
    func parar() async {
        guard let s = lock.withLock({ stream }) else { return }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            lock.withLock { aoTerminar = c }
            Task {
                try? await s.stopCapture()
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                self.liberarEspera()   // rede de segurança se o aviso de fim não vier
            }
        }
        lock.withLock {
            stream = nil
            saida = nil
        }
    }

    func recomecar() { lock.withLock { arquivos.removeAll() } }

    private func liberarEspera() {
        let c: CheckedContinuation<Void, Never>? = lock.withLock {
            let atual = aoTerminar
            aoTerminar = nil
            return atual
        }
        c?.resume()
    }
}

extension GravadorDeTela: SCRecordingOutputDelegate {
    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        liberarEspera()
    }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        onErro?(error.localizedDescription)
        liberarEspera()
    }
}

extension GravadorDeTela: SCStreamDelegate {
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onErro?(error.localizedDescription)
        liberarEspera()
    }
}
