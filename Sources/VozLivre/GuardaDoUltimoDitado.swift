import AVFoundation
import Foundation

/// Guarda o áudio do ditado mais recente, para quando algo sai errado e é preciso
/// ouvir o que o app realmente recebeu.
///
/// Sempre o mesmo arquivo, sobrescrito: é ferramenta de diagnóstico, não histórico.
/// Só grava quando o histórico de ditados está ligado — é a mesma decisão de
/// privacidade, tomada uma vez.
enum GuardaDoUltimoDitado {

    static var arquivo: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let pasta = docs.appendingPathComponent("VozLivre", isDirectory: true)
        try? FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        return pasta.appendingPathComponent("ultimo-ditado.wav")
    }

    /// Grava as amostras já convertidas (16 kHz mono) — exatamente o que o motor viu.
    static func salvar(_ amostras: [Float]) {
        guard let formato = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                          sampleRate: 16_000, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: formato,
                                            frameCapacity: AVAudioFrameCount(amostras.count)),
              let destino = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(amostras.count)
        amostras.withUnsafeBufferPointer { origem in
            if let base = origem.baseAddress { destino[0].update(from: base, count: amostras.count) }
        }
        let url = arquivo
        try? FileManager.default.removeItem(at: url)
        let escritor = AudioFileWriter(url: url)
        escritor.escrever(buffer)
        escritor.fechar()
    }
}
