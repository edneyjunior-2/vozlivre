@preconcurrency import AVFoundation

/// Captura contínua do microfone via AVAudioEngine, com suporte a pausa.
/// Enquanto `isPaused` estiver ligado, os buffers recebidos são descartados
/// (não ficam acumulados em memória durante o intervalo/break da aula).
final class MicCapture {
    private let engine = AVAudioEngine()
    private var fila: [AVAudioPCMBuffer] = []
    private let lock = NSLock()

    var isPaused = false

    enum ErroCaptura: Error, CustomStringConvertible {
        case engineFalhou(String)
        var description: String {
            switch self {
            case .engineFalhou(let m): return "Microfone: \(m)"
            }
        }
    }

    func iniciar() throws {
        lock.lock(); fila.removeAll(); lock.unlock()
        isPaused = false

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw ErroCaptura.engineFalhou("formato de entrada inválido (microfone indisponível?)")
        }

        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            guard let self, !self.isPaused else { return }
            guard let copia = buffer.copiaProfunda() else { return }
            self.lock.lock()
            self.fila.append(copia)
            self.lock.unlock()
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw ErroCaptura.engineFalhou(error.localizedDescription)
        }
    }

    /// Retira e devolve tudo que foi capturado desde a última chamada.
    func drenar() -> [AVAudioPCMBuffer] {
        lock.lock(); defer { lock.unlock() }
        let coletados = fila
        fila.removeAll()
        return coletados
    }

    func parar() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}

// A extensão `copiaProfunda()` vive em AudioRecorder.swift — é a mesma para o ditado
// e para a reunião, então fica num lugar só.
