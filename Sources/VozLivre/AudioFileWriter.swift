@preconcurrency import AVFoundation

/// Escreve buffers PCM num arquivo .wav em disco, incrementalmente — usado pra gravar
/// o áudio bruto (mic e sistema) enquanto a aula acontece, sem acumular tudo em memória.
final class AudioFileWriter {
    private var arquivo: AVAudioFile?
    private(set) var erro: Error?
    private(set) var temConteudo = false
    let url: URL

    init(url: URL) {
        self.url = url
    }

    func escrever(_ buffer: AVAudioPCMBuffer) {
        guard erro == nil else { return }

        if arquivo == nil {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: buffer.format.sampleRate,
                AVNumberOfChannelsKey: buffer.format.channelCount,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false
            ]
            do {
                arquivo = try AVAudioFile(forWriting: url,
                                          settings: settings,
                                          commonFormat: buffer.format.commonFormat,
                                          interleaved: buffer.format.isInterleaved)
            } catch {
                registrarFalha(error)
                return
            }
        }

        do {
            try arquivo?.write(from: buffer)
            temConteudo = true
        } catch {
            registrarFalha(error)
        }
    }

    /// Avisa na PRIMEIRA falha de escrita, não no fim.
    ///
    /// Antes o erro era só guardado e consultado ao encerrar. Numa reunião de uma
    /// hora com o disco cheio, isso significava gravar o tempo todo sem gravar nada
    /// e descobrir no final, com o áudio perdido. Agora quem está gravando fica
    /// sabendo enquanto ainda dá para resolver.
    private func registrarFalha(_ error: Error) {
        guard erro == nil else { return }   // só o primeiro; o resto seria enxurrada
        erro = error
        let descricao = error.localizedDescription
        // Copiados antes da tarefa: valores e closures Sendable atravessam com
        // segurança, `self` não.
        let aviso = onFalha
        Task { @MainActor in
            Diagnostico.registrar("gravação: FALHA AO ESCREVER — \(descricao)")
            aviso?(descricao)
        }
    }

    /// Chamado uma vez, assim que a escrita falha.
    var onFalha: (@Sendable (String) -> Void)?

    /// Fecha o arquivo, garantindo que o cabeçalho .wav fique correto ANTES de outro
    /// processo (o whisper-cli) tentar ler — sem isso, o arquivo fica com duração 0.
    func fechar() {
        arquivo = nil
    }
}
