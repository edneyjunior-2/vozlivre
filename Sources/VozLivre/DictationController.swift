import NucleoVoz
import AppKit
import AVFoundation

/// Orquestra o fluxo de ditado: atalho → gravar → transcrever → colar, atualizando o estado.
@MainActor
final class DictationController {

    private let recorder = AudioRecorder()
    private let engine: TranscriptionEngine = WhisperTranscriptionEngine()
    private(set) var gravando = false
    /// Transcrições ainda em andamento. Dá pra começar a falar de novo antes da
    /// anterior terminar; a que termina só pode devolver a UI ao "pronto" quando
    /// não há gravação nova nem outra transcrição na fila.
    private var transcricoesPendentes = 0

    // MARK: Disparo antecipado
    //
    // Começa a transcrever quando você para de falar, sem esperar o toque no atalho.
    // Medido em 255 ditados reais: a mediana entre calar e tocar é de 2,6 s, e a
    // transcrição leva 1,6 s — em 68% das vezes o texto fica pronto antes de a mão
    // chegar na tecla.
    //
    // Regra de correção: o resultado antecipado só é aproveitado se NENHUMA voz
    // entrou depois do corte. Se entrou, é descartado e tudo é transcrito de novo —
    // nunca se costura pedaço com pedaço, o que estragaria pontuação e fronteira de
    // palavra.

    /// Silêncio necessário para arriscar o disparo. Abaixo disso, pegaria pausa de vírgula.
    private let silencioParaAntecipar: TimeInterval = 0.7
    /// Fala mínima acumulada — não vale transcrever um "ahã".
    private let falaMinimaParaAntecipar: TimeInterval = 2.0

    private var timerAntecipacao: Timer?
    private var antecipando = false
    private var resultadoAntecipado: (texto: String, ate: Int)?

    /// Callbacks para a UI refletir o estado e mensagens.
    var onEstado: ((AppState) -> Void)?
    var onMensagem: ((String) -> Void)?

    var modo: ModoAtivacao {
        get {
            let raw = UserDefaults.standard.string(forKey: "modoAtivacao") ?? ModoAtivacao.pushToTalk.rawValue
            return ModoAtivacao(rawValue: raw) ?? .pushToTalk
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "modoAtivacao") }
    }

    // MARK: Hooks de atalho

    /// Pressionou o atalho.
    func atalhoPressionado() {
        switch modo {
        case .pushToTalk:
            iniciarGravacao()
        case .toggle:
            gravando ? finalizarGravacao() : iniciarGravacao()
        }
    }

    /// Soltou o atalho (só importa no push-to-talk).
    func atalhoSolto() {
        if modo == .pushToTalk { finalizarGravacao() }
    }

    /// Duplo toque no atalho: alterna direto, ignorando o modo configurado — não
    /// existe "segurar" quando o gatilho são dois toques.
    func alternarGravacao() {
        gravando ? finalizarGravacao() : iniciarGravacao()
    }

    // MARK: Fluxo

    private func iniciarGravacao() {
        guard !gravando else { return }

        // Verifica permissões antes de gravar.
        Diagnostico.registrar("ditado: atalho acionado")
        guard Permissions.microfoneAutorizado else {
            Diagnostico.registrar("ditado: BLOQUEADO — sem permissão de microfone")
            onMensagem?("Microfone bloqueado — autorize nos Ajustes do Sistema.")
            Task { _ = await Permissions.pedirMicrofone() }
            return
        }
        guard Permissions.acessibilidadeAutorizada else {
            onMensagem?("Acessibilidade desativada — necessária para colar o texto.")
            Permissions.pedirAcessibilidade()
            return
        }

        // Começa a carregar o modelo AGORA, junto com a gravação: a carga corre em
        // paralelo com a fala e some da espera, em vez de ser paga no fim.
        WhisperMotor.shared.preaquecer()

        do {
            try recorder.iniciar()
            gravando = true
            resultadoAntecipado = nil
            iniciarVigiaDeSilencio()
            Feedback.tocar(.comecou)
            if HUDPreferencia.ativo {
                VoiceHUD.shared.mostrarOuvindo { [weak recorder = self.recorder] in recorder?.nivelAtual ?? 0 }
            }
            onEstado?(.gravando)
        } catch {
            VoiceHUD.shared.esconder()
            onMensagem?("Não foi possível iniciar a gravação: \(error.localizedDescription)")
            onEstado?(.ocioso)
        }
    }

    /// Observa o silêncio durante a gravação e dispara a transcrição adiantada.
    private func iniciarVigiaDeSilencio() {
        pararVigiaDeSilencio()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.avaliarAntecipacao() }
        }
        RunLoop.main.add(timer, forMode: .common)
        timerAntecipacao = timer
    }

    private func pararVigiaDeSilencio() {
        timerAntecipacao?.invalidate()
        timerAntecipacao = nil
    }

    private func avaliarAntecipacao() {
        guard gravando, !antecipando else { return }

        // Se voltou a falar depois de um resultado antecipado, aquele texto não cobre
        // mais tudo — joga fora e deixa antecipar de novo na próxima pausa. Sem isto,
        // uma única pausa no meio gastava a chance do ditado inteiro.
        if let pronto = resultadoAntecipado, recorder.houveFalaApos(pronto.ate) {
            resultadoAntecipado = nil
        }
        guard resultadoAntecipado == nil else { return }
        guard let silencio = recorder.silencioDesdeAUltimaVoz, silencio >= silencioParaAntecipar else { return }
        guard recorder.duracaoDaGravacao >= falaMinimaParaAntecipar else { return }
        guard let espiada = recorder.espiar() else { return }

        antecipando = true
        let prompt = Vocabulario.prompt()
        Task { @MainActor in
            defer { antecipando = false }
            do {
                let amostras = try AudioParaWhisper.amostras16kMono(de: espiada.buffers,
                                                                    formato: espiada.formato)
                let texto = try await Task.detached(priority: .userInitiated) {
                    try WhisperMotor.shared.transcrever(amostras: amostras, prompt: prompt)
                }.value
                // Só guarda se a gravação ainda estiver de pé — senão o resultado
                // pertence a um ditado que já terminou.
                guard self.gravando else { return }
                self.resultadoAntecipado = (texto, espiada.ate)
                Diagnostico.registrar("antecipado: pronto e aguardando o toque")
            } catch {
                Diagnostico.registrar("antecipado: falhou (segue pelo caminho normal)")
            }
        }
    }

    private func finalizarGravacao() {
        guard gravando else { return }
        gravando = false
        Feedback.tocar(.parou)

        // Medido ANTES de parar o microfone: é o intervalo entre a última voz e o
        // toque no atalho — o tempo morto que um disparo antecipado aproveitaria.
        let reacao = recorder.silencioDesdeAUltimaVoz
        let duracaoDaFala = recorder.duracaoDaGravacao
        pararVigiaDeSilencio()

        // Aproveita a transcrição antecipada só se ela cobre TODO o áudio falado.
        let aproveitavel: String? = {
            guard let pronto = resultadoAntecipado else { return nil }
            guard !recorder.houveFalaApos(pronto.ate) else {
                Diagnostico.registrar("antecipado: descartado (chegou fala depois do corte)")
                return nil
            }
            return pronto.texto
        }()

        // A espera pelo áudio que ainda está a caminho torna isto assíncrono.
        Task { @MainActor in
            await self.concluirGravacao(reacao: reacao,
                                        duracaoDaFala: duracaoDaFala,
                                        aproveitavel: aproveitavel)
        }
    }

    /// Fecha o microfone (depois da espera de dreno), transcreve e insere o texto.
    private func concluirGravacao(reacao: TimeInterval?,
                                  duracaoDaFala: TimeInterval,
                                  aproveitavel: String?) async {
        let coletado: (buffers: [AVAudioPCMBuffer], format: AVAudioFormat)
        do {
            coletado = try await recorder.pararEColetar()
        } catch {
            VoiceHUD.shared.esconder()
            onMensagem?("Nenhuma fala capturada.")
            onEstado?(.ocioso)
            return
        }

        // Com o texto já pronto, não há o que esperar: insere na hora.
        if let aproveitavel {
            Diagnostico.registrar("antecipado: aproveitado (espera zero)")
            TextInjector.inserir(aproveitavel)
            DiarioDeDitados.anotar(duracaoDaFala: duracaoDaFala, reacao: reacao,
                                   transcricao: 0, texto: aproveitavel)
            onMensagem?("Inserido na hora: \(aproveitavel.prefix(32))…")
            VoiceHUD.shared.esconder()
            onEstado?(.ocioso)
            return
        }

        VoiceHUD.shared.mostrarTranscrevendo()
        onEstado?(.transcrevendo)
        // Tempo de parede de verdade: do fim da fala até o texto na tela. É o número
        // que o usuário sente — o cronômetro interno do motor ignora conversão de
        // áudio, carga e inserção do texto.
        let inicio = Date()
        transcricoesPendentes += 1
        Task {
            do {
                let texto = try await engine.transcrever(buffers: coletado.buffers,
                                                          inputFormat: coletado.format)
                TextInjector.inserir(texto)
                let decorrido = Date().timeIntervalSince(inicio)
                DiarioDeDitados.anotar(duracaoDaFala: duracaoDaFala,
                                       reacao: reacao,
                                       transcricao: decorrido,
                                       texto: texto)
                onMensagem?("Inserido em \(Int(decorrido * 1000)) ms: \(texto.prefix(32))…")
            } catch {
                Diagnostico.registrar("ditado: TRANSCRIÇÃO FALHOU — \(error)")
                onMensagem?("Transcrição falhou: \(error)")
            }
            transcricoesPendentes -= 1
            // Se uma gravação nova já começou, a pílula e o estado são dela: esconder
            // aqui deixaria o microfone aberto com a UI dizendo "pronto".
            if gravando {
                onEstado?(.gravando)
            } else if transcricoesPendentes > 0 {
                onEstado?(.transcrevendo)
            } else {
                VoiceHUD.shared.esconder()
                onEstado?(.ocioso)
            }
        }
    }
}


/// Liga/desliga a pílula flutuante com a onda de voz.
enum HUDPreferencia {
    private static let chave = "mostrarHUD"

    /// Ligada por padrão — é o sinal principal de "estou ouvindo" no modo mãos livres.
    static var ativo: Bool {
        get { UserDefaults.standard.object(forKey: chave) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: chave) }
    }
}
