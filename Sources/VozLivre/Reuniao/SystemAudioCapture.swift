@preconcurrency import ScreenCaptureKit
@preconcurrency import AVFoundation

/// Captura o áudio de saída do sistema (o som que o Zoom está tocando: professor,
/// colegas, tudo) via ScreenCaptureKit — sem precisar de driver de áudio virtual
/// e sem entrar na chamada como um "bot" visível para os outros participantes.
final class SystemAudioCapture: NSObject, @unchecked Sendable {
    private var stream: SCStream?
    private var fila: [AVAudioPCMBuffer] = []
    private let lock = NSLock()

    var isPaused = false
    var onErro: ((String) -> Void)?

    enum ErroCaptura: Error, CustomStringConvertible {
        case semTela
        case falhaAoIniciar(String)
        var description: String {
            switch self {
            case .semTela: return "Nenhuma tela disponível para capturar o áudio do sistema."
            case .falhaAoIniciar(let m): return "Áudio do sistema: \(m)"
            }
        }
    }

    /// Apps cujo som nunca faz parte de uma reunião: mensageiro, player de música,
    /// vídeo. Excluí-los evita que um áudio ouvido em paralelo vire fala na ata.
    static let appsForaDaReuniao: Set<String> = [
        "net.whatsapp.WhatsApp", "desktop.WhatsApp", "WhatsApp",
        "ru.keepcoder.Telegram", "org.telegram.desktop",
        "com.apple.MobileSMS",            // Mensagens
        "com.spotify.client",
        "com.apple.Music", "com.apple.TV", "com.apple.podcasts",
        "com.apple.QuickTimePlayerX",
        "org.videolan.vlc",
    ]

    func iniciar() async throws {
        lock.withLock { fila.removeAll() }
        isPaused = false

        let conteudo = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let tela = conteudo.displays.first else { throw ErroCaptura.semTela }

        // O ScreenCaptureKit, por padrão, entrega TODO o som que sai do Mac — inclusive
        // um áudio de WhatsApp ou uma música tocando ao lado da reunião, que entrariam
        // na transcrição como se alguém tivesse falado na chamada. Tiramos da captura
        // os apps que nunca são a reunião em si.
        let ignorados = conteudo.applications.filter {
            Self.appsForaDaReuniao.contains($0.bundleIdentifier)
        }
        if !ignorados.isEmpty {
            Diagnostico.registrar("captura: ignorando " + ignorados.map(\.applicationName).joined(separator: ", "))
        }
        let filtro = SCContentFilter(display: tela, excludingApplications: ignorados, exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48000
        config.channelCount = 2
        // Minimiza o custo do lado de vídeo — só queremos o áudio.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.showsCursor = false

        let novoStream = SCStream(filter: filtro, configuration: config, delegate: self)
        do {
            try novoStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: DispatchQueue(label: "com.edneyjunior.resumoaula.sysaudio"))
            try await novoStream.startCapture()
        } catch {
            throw ErroCaptura.falhaAoIniciar(error.localizedDescription)
        }
        stream = novoStream
    }

    /// Retira e devolve tudo que foi capturado desde a última chamada.
    func drenar() -> [AVAudioPCMBuffer] {
        lock.lock(); defer { lock.unlock() }
        let coletados = fila
        fila.removeAll()
        return coletados
    }

    func parar() async {
        try? await stream?.stopCapture()
        stream = nil
    }
}

extension SystemAudioCapture: SCStreamOutput {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, !isPaused, sampleBuffer.isValid else { return }
        guard let pcm = sampleBuffer.paraPCMBuffer() else { return }
        lock.lock()
        fila.append(pcm)
        lock.unlock()
    }
}

extension SystemAudioCapture: SCStreamDelegate {
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onErro?(error.localizedDescription)
    }
}

private extension CMSampleBuffer {
    /// Converte o CMSampleBuffer de áudio entregue pelo ScreenCaptureKit em AVAudioPCMBuffer,
    /// pronto para alimentar o AVAudioConverter/SpeechAnalyzer.
    func paraPCMBuffer() -> AVAudioPCMBuffer? {
        guard let formatoCM = formatDescription else { return nil }
        let formato = AVAudioFormat(cmAudioFormatDescription: formatoCM)

        let numeroDeAmostras = numSamples
        guard numeroDeAmostras > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: formato, frameCapacity: AVAudioFrameCount(numeroDeAmostras)) else {
            return nil
        }
        buffer.frameLength = AVAudioFrameCount(numeroDeAmostras)

        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            self,
            at: 0,
            frameCount: Int32(numeroDeAmostras),
            into: buffer.mutableAudioBufferList
        )
        guard status == noErr else { return nil }
        return buffer
    }
}
