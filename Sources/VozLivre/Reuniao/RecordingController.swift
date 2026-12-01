import NucleoVoz
import AppKit
@preconcurrency import AVFoundation

enum ModoResumo: String {
    case local
    case nuvem

    var descricao: String {
        switch self {
        case .local: return "Local (Neural Engine)"
        case .nuvem: return "Nuvem (API do Gemini)"
        }
    }
}

enum EstadoDaReuniao {
    case ocioso
    case gravando
    case pausado
    case gerandoResumo

    var symbolName: String {
        switch self {
        case .ocioso:        return "graduationcap"
        case .gravando:      return "graduationcap.fill"
        case .pausado:       return "pause.circle.fill"
        case .gerandoResumo: return "hourglass"
        }
    }

    var descricao: String {
        switch self {
        case .ocioso:        return "Pronto"
        case .gravando:      return "Gravando…"
        case .pausado:       return "Pausado"
        case .gerandoResumo: return "Gerando resumo…"
        }
    }
}

/// Orquestra a sessão inteira: liga a captura de mic + áudio do sistema, grava os dois
/// em arquivos .wav enquanto a aula acontece, trata pausa/retomada e, ao parar, transcreve
/// tudo com o Whisper local e pede o resumo (local ou na nuvem, conforme escolhido).
@MainActor
final class RecordingController {
    private let mic = MicCapture()
    private let sistema = SystemAudioCapture()
    /// Vídeo da tela, só quando a opção está ligada (padrão: desligada).
    private let tela = GravadorDeTela()
    private var gravandoTela = false
    private var partesDoVideo = 0
    /// Operações de vídeo em fila: cada uma espera a anterior terminar. Sem isso,
    /// pausar→retomar rápido sobrepunha um parar e um iniciar, e um vídeo podia
    /// ficar sem fechar ou gravar durante a pausa (revisão de 01/12/2026).
    private var filaDoVideo: Task<Void, Never>?

    @discardableResult
    private func enfileirarVideo(_ op: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let anterior = filaDoVideo
        let t = Task { @MainActor in
            await anterior?.value
            await op()
        }
        filaDoVideo = t
        return t
    }

    private var escritorAula: AudioFileWriter?
    private var escritorVoce: AudioFileWriter?
    private var pastaSessao: URL?

    private var alimentacaoTask: Task<Void, Never>?
    private var inicioSessao: Date?
    private var acumuladoPausado: TimeInterval = 0
    private var inicioPausaAtual: Date?

    private(set) var state: EstadoDaReuniao = .ocioso {
        didSet { onEstado?(state) }
    }
    var onEstado: ((EstadoDaReuniao) -> Void)?
    var onMensagem: ((String) -> Void)?
    /// Cópia dos buffers já gravados, para a transcrição ao vivo. Opcional: sem
    /// ninguém escutando, nada muda no fluxo de gravação.
    var onBuffersAoVivo: (([AVAudioPCMBuffer], [AVAudioPCMBuffer]) -> Void)?

    var modoResumo: ModoResumo {
        get {
            // Padrão em NUVEM, igual ao que o painel exibe. Já foram dois lugares com
            // padrões diferentes — o painel dizia "Nuvem" e o motor rodava "Local" —
            // e o resumo falhava sem explicação. Uma definição só, aqui.
            let raw = UserDefaults.standard.string(forKey: "modoResumo") ?? ModoResumo.nuvem.rawValue
            return ModoResumo(rawValue: raw) ?? .nuvem
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "modoResumo") }
    }

    /// Opção do painel "Gravar também a tela (vídeo)". Lida ao começar cada reunião.
    static var gravarTelaLigado: Bool {
        get { UserDefaults.standard.bool(forKey: "gravarTelaNaReuniao") }
        set { UserDefaults.standard.set(newValue, forKey: "gravarTelaNaReuniao") }
    }

    init() {
        sistema.onErro = { [weak self] msg in
            Task { @MainActor in self?.onMensagem?("Áudio do sistema interrompido: \(msg)") }
        }
        tela.onErro = { [weak self] msg in
            Task { @MainActor in self?.onMensagem?("⚠️ O vídeo da tela parou (o áudio segue gravando): \(msg)") }
        }
    }

    var tempoDecorridoTexto: String {
        guard let inicio = inicioSessao else { return "00:00" }
        var total = Date().timeIntervalSince(inicio) - acumuladoPausado
        if let p = inicioPausaAtual { total -= Date().timeIntervalSince(p) }
        total = max(0, total)
        let m = Int(total) / 60, s = Int(total) % 60
        return String(format: "%02d:%02d", m, s)
    }

    /// Ação do atalho global: começa, pausa ou retoma, dependendo do estado atual.
    func atalhoPressionado() {
        switch state {
        case .ocioso:        iniciar()
        case .gravando:      pausar()
        case .pausado:       retomar()
        case .gerandoResumo: break
        }
    }

    func iniciar() {
        guard state == .ocioso else { return }

        guard Permissions.microfoneAutorizado else {
            onMensagem?("Microfone bloqueado — autorize nos Ajustes do Sistema.")
            Task { _ = await Permissions.pedirMicrofone() }
            return
        }
        guard Permissions.gravacaoTelaAutorizada else {
            onMensagem?("Gravação de tela bloqueada — necessária para captar o áudio da aula.")
            Permissions.pedirGravacaoTela()
            return
        }

        Task {
            do {
                // Pasta previsível dentro de Documentos, não a temporária do sistema:
                // é o que permite recuperar a reunião se o app fechar no meio.
                let agora = Date()
                let pasta = SessionExporter.pastaDaSessao(inicio: agora)
                pastaSessao = pasta
                escritorAula = AudioFileWriter(url: pasta.appendingPathComponent("aula.wav"))
                escritorVoce = AudioFileWriter(url: pasta.appendingPathComponent("voce.wav"))
                // Falha de escrita precisa aparecer na hora: numa reunião longa, saber
                // só no fim significa ter perdido tudo.
                escritorAula?.onFalha = { [weak self] msg in
                    Task { @MainActor in
                        self?.onMensagem?("⚠️ PAROU DE GRAVAR o áudio da reunião: \(msg)")
                    }
                }
                escritorVoce?.onFalha = { [weak self] msg in
                    Task { @MainActor in
                        self?.onMensagem?("⚠️ PAROU DE GRAVAR a sua voz: \(msg)")
                    }
                }

                try mic.iniciar()
                try await sistema.iniciar()

                inicioSessao = agora
                acumuladoPausado = 0
                inicioPausaAtual = nil
                state = .gravando
                onMensagem?("Gravando a reunião…")
                iniciarLoopDeAlimentacao()

                // O vídeo vem por último e nunca derruba a gravação: o áudio é o que
                // gera a ata, o vídeo é extra.
                gravandoTela = Self.gravarTelaLigado
                partesDoVideo = 0
                tela.recomecar()
                if gravandoTela {
                    enfileirarVideo { [weak self] in
                        // Só começa se ainda estiver gravando quando chegar a vez.
                        guard let self, self.state == .gravando else { return }
                        await self.iniciarParteDoVideo()
                    }
                }
            } catch {
                mic.parar()
                await sistema.parar()
                onMensagem?("Não foi possível iniciar a gravação: \(error.localizedDescription)")
                state = .ocioso
            }
        }
    }

    func pausar() {
        guard state == .gravando else { return }
        mic.isPaused = true
        sistema.isPaused = true
        inicioPausaAtual = Date()
        state = .pausado
        onMensagem?("Pausado — clique em Retomar para continuar.")
        // Pausa vale para o vídeo também: o que acontece na pausa não fica gravado.
        if gravandoTela { enfileirarVideo { [tela] in await tela.parar() } }
    }

    func retomar() {
        guard state == .pausado else { return }
        mic.isPaused = false
        sistema.isPaused = false
        if let p = inicioPausaAtual { acumuladoPausado += Date().timeIntervalSince(p) }
        inicioPausaAtual = nil
        state = .gravando
        onMensagem?("Gravando a reunião…")
        if gravandoTela {
            enfileirarVideo { [weak self] in
                guard let self, self.state == .gravando else { return }
                await self.iniciarParteDoVideo()
            }
        }
    }

    private func iniciarParteDoVideo() async {
        guard let inicio = inicioSessao else { return }
        partesDoVideo += 1
        do {
            try await tela.iniciar(destino: SessionExporter.urlDoVideo(inicio: inicio, parte: partesDoVideo))
        } catch {
            onMensagem?("⚠️ Vídeo da tela não começou (o áudio está gravando): \(error.localizedDescription)")
        }
    }

    func pararEGerarResumo() {
        guard state == .gravando || state == .pausado else { return }
        let inicio = inicioSessao ?? Date()
        state = .gerandoResumo
        onMensagem?("Finalizando gravação…")

        alimentacaoTask?.cancel()
        alimentacaoTask = nil

        Task {
            mic.parar()
            await sistema.parar()
            alimentarPendentes()
            if gravandoTela {
                // Espera tudo que estava na fila (um início pendente inclusive) e para.
                await enfileirarVideo { [tela] in await tela.parar() }.value
                let videos = tela.arquivos.filter { FileManager.default.fileExists(atPath: $0.path) }
                if let primeiro = videos.first {
                    onMensagem?(videos.count == 1
                        ? "Vídeo salvo: \(primeiro.lastPathComponent)"
                        : "Vídeo salvo em \(videos.count) partes: \(primeiro.lastPathComponent)…")
                }
            }

            escritorAula?.fechar()
            escritorVoce?.fechar()
            if let erro = escritorAula?.erro { onMensagem?("Aviso: falha ao gravar áudio da aula — \(erro)") }
            if let erro = escritorVoce?.erro { onMensagem?("Aviso: falha ao gravar áudio do microfone — \(erro)") }

            let arquivoAula = escritorAula?.temConteudo == true ? escritorAula?.url : nil
            let arquivoVoce = escritorVoce?.temConteudo == true ? escritorVoce?.url : nil
            let pasta = pastaSessao
            escritorAula = nil
            escritorVoce = nil
            // Se a transcrição FALHAR (não confundir com silêncio), o áudio fica na
            // pasta da sessão para o "Recuperar" do painel. Apagar aqui era perder a
            // reunião inteira por causa de um erro do motor.
            // Começa guardando: só libera depois que a transcrição completa estiver
            // gravada em disco.
            var manterAudio = true
            defer { if let pasta, !manterAudio { try? FileManager.default.removeItem(at: pasta) } }

            do {
                onMensagem?("Transcrevendo com Whisper (local)…")
                // Um canal de cada vez: cada um carrega o WAV inteiro na memória
                // (~1,4 GB por hora de reunião), e o motor já é serial.
                let (aula, falhouAula) = await transcreverOuVazio(arquivoAula)
                let (voz, falhouVoz) = await transcreverOuVazio(arquivoVoce)
                let falhou = falhouAula || falhouVoz
                if falhou {
                    onMensagem?("⚠️ A transcrição falhou em parte. O áudio foi guardado — use “Recuperar” no painel.")
                }

                let sessao = SessaoExportada(inicio: inicio, transcricaoAula: aula, transcricaoVoce: voz)
                let caminhoTranscricao = try SessionExporter.salvarTranscricao(sessao, parcial: falhou)
                manterAudio = falhou
                // Com o texto salvo, o áudio bruto não serve mais — e ele custa cerca
                // de 1,4 GB por hora de reunião. Some aqui, não no fim de tudo: se o
                // resumo falhar depois, a transcrição (que é o caro) já está a salvo.
                if let pastaSessao, !manterAudio { SessionExporter.descartarSessao(pastaSessao) }
                let modo = modoResumo
                onMensagem?("Transcrição salva (\(caminhoTranscricao.lastPathComponent)). Gerando resumo \(modo == .local ? "local" : "na nuvem")…")

                let resumoHTML = try await Self.gerarResumo(aula: aula, voz: voz, modo: modo) { [weak self] aviso in
                    self?.onMensagem?(aviso)
                }

                onMensagem?("Resumo gerado. Convertendo em PDF…")
                do {
                    let dadosPDF = try await PDFGenerator.gerar(htmlDoResumo: resumoHTML)
                    let caminhoResumo = try SessionExporter.salvarResumoPDF(dadosPDF, inicio: inicio)
                    onMensagem?("Resumo pronto: \(caminhoResumo.lastPathComponent)")
                    NSWorkspace.shared.open(caminhoResumo)
                } catch {
                    // O resumo em si foi gerado com sucesso — não perde o conteúdo só
                    // porque a conversão pra PDF falhou.
                    let caminhoHTML = try SessionExporter.salvarResumoHTMLDeEmergencia(resumoHTML, inicio: inicio)
                    onMensagem?("PDF falhou (\(error)) — resumo salvo como HTML: \(caminhoHTML.lastPathComponent)")
                    NSWorkspace.shared.open(caminhoHTML)
                }
            } catch {
                // Falha na transcrição ou na geração do resumo em si — deixa um arquivo
                // de erro bem visível, pra nunca sobrar só a transcrição sem explicação.
                let mensagemErro = "# Resumo não gerado\n\nA transcrição foi salva normalmente, mas a geração do resumo falhou:\n\n```\n\(error)\n```\n\nVerifique a chave da API (menu do app) ou o modo selecionado (Local/Nuvem)."
                if let caminhoErro = try? SessionExporter.salvarResumoHTMLDeEmergencia(mensagemErro, inicio: inicio) {
                    NSWorkspace.shared.open(caminhoErro)
                }
                onMensagem?("\(error)")
            }
            state = .ocioso
            inicioSessao = nil
        }
    }

    /// Gera o resumo no modo pedido, caindo para a nuvem quando o modelo local não
    /// está pronto.
    ///
    /// O modelo da Apple pode estar ainda baixando na primeira vez. Antes, isso
    /// derrubava o resumo inteiro depois de uma reunião de uma hora já transcrita —
    /// o pior momento possível para falhar. Agora, se houver chave, ele termina pela
    /// nuvem e avisa o que fez.
    static func gerarResumo(aula: String,
                            voz: String,
                            modo: ModoResumo,
                            aviso: @escaping (String) -> Void) async throws -> String {
        if modo == .local {
            if LocalSummaryGenerator.disponivel {
                return try await LocalSummaryGenerator.gerar(transcricaoAula: aula, transcricaoVoce: voz)
            }
            guard APIKeyStore.chave?.isEmpty == false else {
                throw NSError(domain: "VozLivre", code: 1, userInfo: [NSLocalizedDescriptionKey:
                    "O modelo local ainda não está pronto neste Mac e não há chave da API para usar a nuvem."])
            }
            aviso("Modelo local ainda não está pronto — gerando o resumo pela nuvem.")
        }
        return try await SummaryGenerator.gerar(transcricaoAula: aula, transcricaoVoce: voz)
    }

    /// Transcreve uma gravação que ficou para trás (o app fechou antes de terminar)
    /// e gera a ata a partir dela.
    static func recuperarSessao(_ pastaDaSessao: URL,
                                modo: ModoResumo,
                                aviso: @escaping (String) -> Void) async throws -> URL {
        let aula = pastaDaSessao.appendingPathComponent("aula.wav")
        let voce = pastaDaSessao.appendingPathComponent("voce.wav")
        // Resolvidos antes de qualquer trabalho assíncrono: valores simples
        // atravessam tarefas sem risco, closures não.
        let temAula = FileManager.default.fileExists(atPath: aula.path)
        let temVoce = FileManager.default.fileExists(atPath: voce.path)
        guard temAula || temVoce else {
            throw NSError(domain: "VozLivre", code: 3, userInfo: [NSLocalizedDescriptionKey:
                "Não encontrei áudio nessa gravação."])
        }

        aviso("Transcrevendo a gravação recuperada… isso leva alguns minutos.")
        // Silêncio vira texto vazio; ERRO interrompe a recuperação sem apagar o áudio.
        func transcrever(_ url: URL) async throws -> String {
            do { return try await WhisperMotor.shared.transcreverArquivo(url) }
            catch WhisperMotor.MotorError.vazio { return "" }
            catch TranscriptionError.vazio { return "" }
        }
        let a = temAula ? try await transcrever(aula) : ""
        let v = temVoce ? try await transcrever(voce) : ""
        guard !a.isEmpty || !v.isEmpty else {
            throw NSError(domain: "VozLivre", code: 4, userInfo: [NSLocalizedDescriptionKey:
                "A gravação não tinha fala reconhecível."])
        }

        let inicio = SessionExporter.dataDoNome(pastaDaSessao) ?? Date()
        let sessao = SessaoExportada(inicio: inicio, transcricaoAula: a, transcricaoVoce: v)
        _ = try SessionExporter.salvarTranscricao(sessao)
        SessionExporter.descartarSessao(pastaDaSessao)

        aviso("Transcrição salva. Gerando a ata…")
        let html = try await gerarResumo(aula: a, voz: v, modo: modo, aviso: aviso)
        do {
            let pdf = try await PDFGenerator.gerar(htmlDoResumo: html)
            return try SessionExporter.salvarResumoPDF(pdf, inicio: inicio)
        } catch {
            return try SessionExporter.salvarResumoHTMLDeEmergencia(html, inicio: inicio)
        }
    }

    /// Gera o resumo a partir de uma transcrição já salva em disco.
    ///
    /// Existe porque a transcrição é a parte cara: uma reunião de uma hora leva
    /// dezenas de minutos para transcrever. Se o resumo falhar depois disso, seria
    /// absurdo exigir a reunião de novo — basta reprocessar o arquivo.
    static func gerarResumoDeArquivo(_ url: URL,
                                     modo: ModoResumo,
                                     aviso: @escaping (String) -> Void) async throws -> URL {
        let texto = try String(contentsOf: url, encoding: .utf8)
        let (aula, voz) = SessionExporter.separarTranscricao(texto)
        guard !aula.isEmpty || !voz.isEmpty else {
            throw NSError(domain: "VozLivre", code: 2, userInfo: [NSLocalizedDescriptionKey:
                "Não consegui ler a transcrição desse arquivo."])
        }
        aviso("Gerando resumo a partir de \(url.lastPathComponent)…")
        let html = try await gerarResumo(aula: aula, voz: voz, modo: modo, aviso: aviso)
        let inicio = SessionExporter.dataDoNome(url) ?? Date()
        do {
            let pdf = try await PDFGenerator.gerar(htmlDoResumo: html)
            return try SessionExporter.salvarResumoPDF(pdf, inicio: inicio)
        } catch {
            return try SessionExporter.salvarResumoHTMLDeEmergencia(html, inicio: inicio)
        }
    }

    /// Texto do canal e se houve ERRO (silêncio de verdade não é erro).
    private func transcreverOuVazio(_ arquivo: URL?) async -> (String, falhou: Bool) {
        guard let arquivo else { return ("", false) }
        do {
            // Usa o motor embutido no app (modelo já residente) em vez de abrir um
            // processo externo por arquivo — numa reunião de uma hora isso é a
            // diferença entre ~24 e ~70 minutos de espera pelo resumo.
            return (try await WhisperMotor.shared.transcreverArquivo(arquivo), false)
        } catch WhisperMotor.MotorError.vazio {
            return ("", false)
        } catch TranscriptionError.vazio {
            return ("", false)
        } catch {
            onMensagem?("Aviso: \(error)")
            Diagnostico.registrar("reunião: transcrição falhou em \(arquivo.lastPathComponent): \(error)")
            return ("", true)
        }
    }

    private func iniciarLoopDeAlimentacao() {
        alimentacaoTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                self.alimentarPendentes()
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
    }

    private func alimentarPendentes() {
        // Drena UMA vez e reaproveita: o disco continua recebendo tudo exatamente
        // como antes, e o ao vivo recebe a mesma leva. Se o ao vivo falhar, a
        // gravação não sente.
        let doMic = mic.drenar()
        let doSistema = sistema.drenar()
        for buffer in doMic { escritorVoce?.escrever(buffer) }
        for buffer in doSistema { escritorAula?.escrever(buffer) }
        onBuffersAoVivo?(doSistema, doMic)
    }
}
