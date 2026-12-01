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

enum AppState {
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

    private var escritorAula: AudioFileWriter?
    private var escritorVoce: AudioFileWriter?
    private var pastaSessao: URL?

    private var alimentacaoTask: Task<Void, Never>?
    private var inicioSessao: Date?
    private var acumuladoPausado: TimeInterval = 0
    private var inicioPausaAtual: Date?

    private(set) var state: AppState = .ocioso {
        didSet { onEstado?(state) }
    }
    var onEstado: ((AppState) -> Void)?
    var onMensagem: ((String) -> Void)?

    var modoResumo: ModoResumo {
        get {
            let raw = UserDefaults.standard.string(forKey: "modoResumo") ?? ModoResumo.local.rawValue
            return ModoResumo(rawValue: raw) ?? .local
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "modoResumo") }
    }

    init() {
        sistema.onErro = { [weak self] msg in
            Task { @MainActor in self?.onMensagem?("Áudio do sistema interrompido: \(msg)") }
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
                let pasta = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
                pastaSessao = pasta
                escritorAula = AudioFileWriter(url: pasta.appendingPathComponent("aula.wav"))
                escritorVoce = AudioFileWriter(url: pasta.appendingPathComponent("voce.wav"))

                try mic.iniciar()
                try await sistema.iniciar()

                inicioSessao = Date()
                acumuladoPausado = 0
                inicioPausaAtual = nil
                state = .gravando
                onMensagem?("Gravando a aula…")
                iniciarLoopDeAlimentacao()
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
    }

    func retomar() {
        guard state == .pausado else { return }
        mic.isPaused = false
        sistema.isPaused = false
        if let p = inicioPausaAtual { acumuladoPausado += Date().timeIntervalSince(p) }
        inicioPausaAtual = nil
        state = .gravando
        onMensagem?("Gravando a aula…")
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

            escritorAula?.fechar()
            escritorVoce?.fechar()
            if let erro = escritorAula?.erro { onMensagem?("Aviso: falha ao gravar áudio da aula — \(erro)") }
            if let erro = escritorVoce?.erro { onMensagem?("Aviso: falha ao gravar áudio do microfone — \(erro)") }

            let arquivoAula = escritorAula?.temConteudo == true ? escritorAula?.url : nil
            let arquivoVoce = escritorVoce?.temConteudo == true ? escritorVoce?.url : nil
            let pasta = pastaSessao
            escritorAula = nil
            escritorVoce = nil
            defer { if let pasta { try? FileManager.default.removeItem(at: pasta) } }

            do {
                onMensagem?("Transcrevendo com Whisper (local)…")
                async let aulaTask = transcreverOuVazio(arquivoAula)
                async let vozTask = transcreverOuVazio(arquivoVoce)
                let (aula, voz) = await (aulaTask, vozTask)

                let sessao = SessaoExportada(inicio: inicio, transcricaoAula: aula, transcricaoVoce: voz)
                let caminhoTranscricao = try SessionExporter.salvarTranscricao(sessao)
                let modo = modoResumo
                onMensagem?("Transcrição salva (\(caminhoTranscricao.lastPathComponent)). Gerando resumo \(modo == .local ? "local" : "na nuvem")…")

                let resumoHTML: String
                switch modo {
                case .local:
                    resumoHTML = try await LocalSummaryGenerator.gerar(transcricaoAula: aula, transcricaoVoce: voz)
                case .nuvem:
                    resumoHTML = try await SummaryGenerator.gerar(transcricaoAula: aula, transcricaoVoce: voz)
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

    private func transcreverOuVazio(_ arquivo: URL?) async -> String {
        guard let arquivo else { return "" }
        do {
            return try await WhisperEngine.transcrever(arquivoWav: arquivo)
        } catch {
            onMensagem?("Aviso: \(error)")
            return ""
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
        for buffer in mic.drenar() {
            escritorVoce?.escrever(buffer)
        }
        for buffer in sistema.drenar() {
            escritorAula?.escrever(buffer)
        }
    }
}
