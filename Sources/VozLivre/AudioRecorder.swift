@preconcurrency import AVFoundation

/// Captura de áudio do microfone via AVAudioEngine (AC3).
/// Acumula os buffers no formato nativo do microfone; a conversão para o formato
/// que o transcritor exige é feita depois (fora da thread de render, evitando o
/// crash conhecido do AVAudioConverter em tempo real).
/// Seguro entre tarefas: todo o estado compartilhado (buffers, nível, marcas de
/// tempo) é protegido pela trava interna, e o tap de áudio já roda em outra thread.
final class AudioRecorder: @unchecked Sendable {
    /// Recriado a cada gravação, de propósito.
    ///
    /// O AVAudioEngine fotografa o dispositivo de entrada no momento em que é criado.
    /// Como este app fica aberto por dias, trocar de microfone no meio (conectar
    /// AirPods, por exemplo) deixava o motor apontando para o aparelho antigo, com
    /// outra taxa de amostragem — 48 kHz do microfone interno contra 24 kHz dos
    /// AirPods — e nenhum áudio chegava. Criar na hora custa alguns milissegundos e
    /// garante que o microfone usado é o que está ativo agora.
    private var engine = AVAudioEngine()
    private var buffers: [AVAudioPCMBuffer] = []
    private let lock = NSLock()
    private(set) var inputFormat: AVAudioFormat?

    // Nível de voz atual (0…1) para o HUD desenhar a onda. Guardado numa propriedade
    // com trava em vez de callback: quem desenha já roda num timer próprio, então
    // basta ler o valor mais recente — nada atravessa a thread de áudio.
    private var nivel: Float = 0
    var nivelAtual: Float {
        lock.lock(); defer { lock.unlock() }
        return nivel
    }

    // Instante da última vez que houve voz de verdade (não ruído de sala). Serve
    // para medir quanto tempo a pessoa leva entre calar e tocar o atalho — o número
    // que decide se vale começar a transcrever antes do toque.
    private var ultimaVoz: Date?
    private var inicioDaGravacao: Date?
    private let limiarDeVoz: Float = 0.35

    /// Intervalo entre a última voz detectada e agora. `nil` se nunca houve voz.
    var silencioDesdeAUltimaVoz: TimeInterval? {
        lock.lock(); defer { lock.unlock() }
        return ultimaVoz.map { Date().timeIntervalSince($0) }
    }

    /// Cópia do que já foi capturado, sem interromper a gravação.
    ///
    /// Serve ao disparo antecipado: transcrever o que já existe enquanto a pessoa
    /// ainda não tocou o atalho. Devolve também o instante do corte, para depois
    /// saber se entrou voz nova.
    func espiar() -> (buffers: [AVAudioPCMBuffer], formato: AVAudioFormat, ate: Int)? {
        lock.lock(); defer { lock.unlock() }
        guard let formato = inputFormat, !buffers.isEmpty else { return nil }
        // Devolve QUANTOS blocos entraram no corte. Verificar depois pelo áudio que
        // veio a seguir é exato; verificar por horário depende de o medidor de volume
        // ter percebido a fala — e foi assim que texto acabou cortado.
        return (buffers, formato, buffers.count)
    }

    /// Chegou fala depois do bloco `indice`? É o que decide se a transcrição
    /// antecipada ainda cobre tudo ou precisa ser refeita.
    ///
    /// Olha o áudio em si, bloco a bloco, em vez de confiar no medidor de volume que
    /// alimenta a onda da tela. O limiar aqui é deliberadamente BAIXO: na dúvida, é
    /// muito melhor refazer a transcrição (custa tempo) do que entregar texto faltando
    /// pedaço (custa o que você falou).
    func houveFalaApos(_ indice: Int) -> Bool {
        lock.lock()
        let posteriores = buffers.count > indice ? Array(buffers[indice...]) : []
        lock.unlock()
        let limiarDeSeguranca: Float = 0.12
        for b in posteriores where b.nivelRMS() >= limiarDeSeguranca { return true }
        return false
    }

    var duracaoDaGravacao: TimeInterval {
        lock.lock(); defer { lock.unlock() }
        return inicioDaGravacao.map { Date().timeIntervalSince($0) } ?? 0
    }

    enum RecorderError: Error {
        case engineFalhou(String)
        case semAudio
    }

    /// Começa a gravar. Lança erro se o engine não iniciar.
    func iniciar() throws {
        lock.lock()
        buffers.removeAll(); nivel = 0
        ultimaVoz = nil; inicioDaGravacao = Date()
        lock.unlock()

        // Motor novo a cada gravação: é o que faz o app enxergar uma troca de
        // microfone que aconteceu depois que ele abriu.
        engine = AVAudioEngine()

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        inputFormat = format

        Diagnostico.registrar("iniciar: entrada \(format.sampleRate) Hz, \(format.channelCount) canal(is)")

        guard format.sampleRate > 0, format.channelCount > 0 else {
            Diagnostico.registrar("iniciar: FORMATO INVÁLIDO — nenhum microfone disponível")
            throw RecorderError.engineFalhou(
                "O microfone não respondeu. Se acabou de trocar de fone, tente de novo em um instante.")
        }

        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            // Copia o buffer (o original é reutilizado pelo engine).
            guard let copia = buffer.copiaProfunda() else { return }
            let medido = copia.nivelRMS()
            self.lock.lock()
            if self.buffers.isEmpty {
                Diagnostico.registrar(String(format: "áudio: primeiro bloco chegou (nível %.4f)", medido))
            }
            self.buffers.append(copia)
            // Sobe rápido (acompanha o ataque da fala), desce devagar (não pisca à toa).
            self.nivel = medido > self.nivel ? medido : self.nivel * 0.82 + medido * 0.18
            if medido >= self.limiarDeVoz { self.ultimaVoz = Date() }
            self.lock.unlock()
        }

        engine.prepare()
        do {
            try engine.start()
            Diagnostico.registrar("iniciar: motor rodando")
        } catch {
            input.removeTap(onBus: 0)
            Diagnostico.registrar("iniciar: MOTOR NÃO INICIOU — \(error.localizedDescription)")
            throw RecorderError.engineFalhou(error.localizedDescription)
        }
    }

    /// Para a gravação e devolve os buffers capturados.
    /// Tempo que o microfone fica aberto depois do comando de parar.
    ///
    /// O áudio não chega instantaneamente: entre o microfone e o app existe uma fila
    /// dentro do sistema, e por Bluetooth ela passa de 200 ms. Fechando na hora, tudo
    /// que estava nessa fila era jogado fora — e isso é exatamente a última palavra
    /// que a pessoa falou. O áudio salvo terminava com a fala em curso, sem silêncio
    /// nenhum no fim.
    ///
    /// Aqui custa um quinto de segundo; lá custava a última palavra de cada ditado.
    private let esperaParaDrenar: TimeInterval = 0.25

    func pararEColetar() async throws -> (buffers: [AVAudioPCMBuffer], format: AVAudioFormat) {
        // Deixa a fila do sistema entregar o que ainda está a caminho.
        try? await Task.sleep(nanoseconds: UInt64(esperaParaDrenar * 1_000_000_000))
        return try coletar()
    }

    /// A coleta em si, síncrona: a trava de acesso aos buffers não pode atravessar
    /// uma suspensão de tarefa, então a espera fica fora deste método.
    private func coletar() throws -> (buffers: [AVAudioPCMBuffer], format: AVAudioFormat) {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engine.reset()
        lock.lock(); let coletados = buffers; nivel = 0; lock.unlock()
        let quadros = coletados.reduce(0) { $0 + Int($1.frameLength) }
        let segundos = inputFormat.map { Double(quadros) / $0.sampleRate } ?? 0
        Diagnostico.registrar(String(format: "parar: %d blocos, %.1f s de áudio",
                                     coletados.count, segundos))
        guard let fmt = inputFormat, !coletados.isEmpty else {
            Diagnostico.registrar("parar: NENHUM ÁUDIO CAPTURADO — o microfone não entregou nada")
            throw RecorderError.semAudio
        }
        return (coletados, fmt)
    }
}

extension AVAudioPCMBuffer {
    /// Intensidade da fala neste buffer, normalizada em 0…1 para desenho.
    ///
    /// Usa RMS em decibéis porque volume percebido é logarítmico: em escala linear,
    /// fala normal mal sairia do chão e a onda pareceria morta.
    func nivelRMS() -> Float {
        let frames = Int(frameLength)
        guard frames > 0, let canais = floatChannelData else { return 0 }

        var soma: Float = 0
        let amostras = canais[0]
        for i in 0..<frames {
            let v = amostras[i]
            soma += v * v
        }
        let rms = sqrt(soma / Float(frames))
        guard rms > 0 else { return 0 }

        // -50 dB (silêncio de sala) … -5 dB (fala alta) → 0…1.
        let db = 20 * log10(rms)
        return min(max((db + 50) / 45, 0), 1)
    }

    /// Cópia independente do buffer, segura para guardar fora do callback do tap.
    func copiaProfunda() -> AVAudioPCMBuffer? {
        guard let copia = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameLength) else { return nil }
        copia.frameLength = frameLength
        let canais = Int(format.channelCount)
        let frames = Int(frameLength)
        if let src = floatChannelData, let dst = copia.floatChannelData {
            for c in 0..<canais {
                dst[c].update(from: src[c], count: frames)
            }
        } else if let src = int16ChannelData, let dst = copia.int16ChannelData {
            for c in 0..<canais {
                dst[c].update(from: src[c], count: frames)
            }
        } else {
            return nil
        }
        return copia
    }
}
