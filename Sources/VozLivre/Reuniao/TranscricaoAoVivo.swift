import NucleoVoz
@preconcurrency import AVFoundation
import Foundation

/// Transcreve a reunião enquanto ela acontece, em blocos, para alimentar a janela
/// lateral.
///
/// Roda **em paralelo** à gravação em disco, nunca no lugar dela: recebe uma cópia
/// dos buffers e trabalha por conta própria. Se algo aqui falhar, a gravação e a ata
/// final seguem intactas — é de propósito, para poder testar o ao vivo sem arriscar
/// o que já funciona.
@MainActor
final class TranscricaoAoVivo {

    struct Fala: Identifiable, Equatable {
        let id = UUID()
        let quem: Quem
        let texto: String
        let quando: Date
    }

    enum Quem: Equatable {
        case outros      // canal do sistema
        case voce        // microfone

        var rotulo: String { self == .outros ? "Eles" : "Você" }
    }

    var onFala: ((Fala) -> Void)?

    /// Um bloco só vira transcrição depois de tanto silêncio — abaixo disso, cortaria
    /// no meio da frase a cada respiração.
    private let silencioParaFechar: TimeInterval = 0.8
    /// Teto de segurança: quem fala sem pausa não pode travar a tela.
    private let duracaoMaxima: TimeInterval = 18
    /// Abaixo disso não vale transcrever — é ruído ou um "uhum".
    private let duracaoMinima: TimeInterval = 1.2
    private let limiarDeVoz: Float = 0.02

    private var acumuladorOutros = Acumulador()
    private var acumuladorVoce = Acumulador()
    private var transcrevendo = false

    // MARK: Eco do alto-falante
    //
    // Sem fone, o som da reunião sai pelo alto-falante e volta pelo microfone. A
    // mesma frase entra nos dois canais e aparece duas vezes — uma como "Eles",
    // outra como "Você" —, e a ata final atribui a fala à pessoa errada.
    //
    // Enquanto o canal do sistema está falando (e por um instante depois, por causa
    // do atraso do Bluetooth), o microfone é ignorado. Perde-se a fala simultânea
    // real, que é rara; evita-se a duplicata, que com alto-falante é constante.
    private var sistemaFalouAte: Date?
    private let margemDeEco: TimeInterval = 0.4

    func reiniciar() {
        acumuladorOutros = Acumulador()
        acumuladorVoce = Acumulador()
    }

    /// Recebe a cópia dos buffers drenados pela gravação.
    func alimentar(outros: [AVAudioPCMBuffer], voce: [AVAudioPCMBuffer]) {
        for b in outros {
            acumuladorOutros.somar(b, limiar: limiarDeVoz)
            if b.nivelRMS() >= limiarDeVoz {
                sistemaFalouAte = Date().addingTimeInterval(margemDeEco)
            }
        }

        let ecoProvavel = (sistemaFalouAte.map { $0 > Date() }) ?? false
        if ecoProvavel {
            // Mantém o acumulador vivo (o tempo de silêncio continua correndo), só
            // não alimenta o canal com o que é quase certamente eco.
            if !voce.isEmpty { acumuladorVoce.registrarSilencio(de: voce) }
        } else {
            for b in voce { acumuladorVoce.somar(b, limiar: limiarDeVoz) }
        }
        avaliar()
    }

    /// Fecha o que estiver pendente — chamado quando a reunião termina.
    func encerrar() {
        fecharSePronto(&acumuladorOutros, quem: .outros, forcar: true)
        fecharSePronto(&acumuladorVoce, quem: .voce, forcar: true)
    }

    // MARK: Interno

    private func avaliar() {
        guard !transcrevendo else { return }   // uma por vez: o motor é serial
        fecharSePronto(&acumuladorOutros, quem: .outros, forcar: false)
        guard !transcrevendo else { return }
        fecharSePronto(&acumuladorVoce, quem: .voce, forcar: false)
    }

    private func fecharSePronto(_ acumulador: inout Acumulador, quem: Quem, forcar: Bool) {
        guard let formato = acumulador.formato else { return }
        let duracao = acumulador.duracao
        guard duracao >= duracaoMinima else {
            if forcar { acumulador.limpar() }
            return
        }
        let pausaSuficiente = acumulador.silencioAcumulado >= silencioParaFechar
        let longoDemais = duracao >= duracaoMaxima
        guard forcar || pausaSuficiente || longoDemais else { return }

        let buffers = acumulador.retirar()
        transcrever(buffers, formato: formato, quem: quem)
    }

    private func transcrever(_ buffers: [AVAudioPCMBuffer], formato: AVAudioFormat, quem: Quem) {
        transcrevendo = true
        Task { @MainActor in
            defer { transcrevendo = false }
            do {
                let amostras = try AudioParaWhisper.amostras16kMono(de: buffers, formato: formato)
                guard amostras.count > 16_000 else { return }   // < 1s
                let prompt = Vocabulario.prompt()
                let texto = try await Task.detached(priority: .userInitiated) {
                    try WhisperMotor.shared.transcrever(amostras: amostras, prompt: prompt)
                }.value
                let limpo = texto.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !limpo.isEmpty, !pareceAlucinacao(limpo) else { return }
                onFala?(Fala(quem: quem, texto: limpo, quando: Date()))
            } catch {
                // Silêncio de propósito: falha aqui não pode contaminar a gravação.
            }
        }
    }

    /// Texto que o modelo inventa quando recebe silêncio ou ruído.
    ///
    /// Em áudio sem fala, modelos Whisper preenchem o vazio com fórmulas de legenda
    /// de vídeo — "♪ Música animada ♪", "Legenda por…", "Inscreva-se no canal". No
    /// ditado isso já é barrado pelo detector de fala; aqui chega porque a janela ao
    /// vivo transcreve blocos curtos, em que o detector tem menos sinal para julgar.
    ///
    /// Barrado aqui, não entra na janela nem vira contexto para o assistente.
    private func pareceAlucinacao(_ texto: String) -> Bool {
        let s = texto.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        // Só símbolos musicais e pontuação — nenhuma letra.
        if s.rangeOfCharacter(from: .letters) == nil { return true }
        // Marcação de legenda entre colchetes ou notas musicais.
        if s.hasPrefix("♪") || s.hasPrefix("[") || s.hasPrefix("(") , s.count < 40 { return true }

        let formulas = ["legenda por", "legendas por", "inscreva-se", "ative o sininho",
                        "obrigado por assistir", "música animada", "musica animada",
                        "aplausos", "risos", "amara.org", "subtitles by", "transcrição por"]
        if formulas.contains(where: { s.contains($0) }), s.count < 60 { return true }
        return false
    }

    /// Junta buffers de um canal e sabe dizer quanto tempo faz que ninguém fala.
    private struct Acumulador {
        private(set) var buffers: [AVAudioPCMBuffer] = []
        private(set) var formato: AVAudioFormat?
        private(set) var silencioAcumulado: TimeInterval = 0

        var duracao: TimeInterval {
            guard let formato, formato.sampleRate > 0 else { return 0 }
            let quadros = buffers.reduce(0) { $0 + Int($1.frameLength) }
            return Double(quadros) / formato.sampleRate
        }

        mutating func somar(_ b: AVAudioPCMBuffer, limiar: Float) {
            if formato == nil { formato = b.format }
            guard b.format.sampleRate == formato?.sampleRate,
                  b.format.channelCount == formato?.channelCount,
                  let copia = b.copiaProfunda() else { return }
            let dur = Double(b.frameLength) / b.format.sampleRate
            if copia.nivelRMS() >= limiar {
                silencioAcumulado = 0
            } else {
                silencioAcumulado += dur
            }
            buffers.append(copia)
        }

        mutating func retirar() -> [AVAudioPCMBuffer] {
            let saida = buffers
            buffers = []
            silencioAcumulado = 0
            return saida
        }

        /// Conta o tempo como silêncio sem guardar o áudio — usado quando o que
        /// chegou é eco do alto-falante.
        mutating func registrarSilencio(de buffers: [AVAudioPCMBuffer]) {
            for b in buffers where b.format.sampleRate > 0 {
                silencioAcumulado += Double(b.frameLength) / b.format.sampleRate
            }
        }

        mutating func limpar() {
            buffers = []
            silencioAcumulado = 0
        }
    }
}
