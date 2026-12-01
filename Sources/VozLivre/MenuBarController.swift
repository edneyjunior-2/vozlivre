import NucleoVoz
import AppKit

/// Estados visuais do app, refletidos no ícone da barra de menu (AC2).
enum AppState {
    case ocioso
    case gravando
    case transcrevendo

    var symbolName: String {
        switch self {
        case .ocioso:        return "mic"
        case .gravando:      return "mic.fill"
        case .transcrevendo: return "ellipsis"
        }
    }

    var descricao: String {
        switch self {
        case .ocioso:        return "Pronto"
        case .gravando:      return "Gravando…"
        case .transcrevendo: return "Transcrevendo…"
        }
    }
}

/// Monta o item na barra de menu, reflete o estado e liga tudo (hotkey + ditado).
@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let dictation = DictationController()
    private let estado = EstadoDoApp()
    private let reuniao = RecordingController()
    private var timerDaReuniao: Timer?
    private let aoVivo = TranscricaoAoVivo()
    private let assistente = AssistenteDaReuniao()
    private lazy var painel = PainelController(estado: estado)

    private var atalhoAtual: Atalho = AtalhosPreset.padrao
    private var ultimaMensagem = "Pronto"
    private var timerPisca: Timer?

    /// Mostra no menu cada tecla modificadora detectada — só pra depurar teclado.
    private var diagnosticoLigado: Bool {
        get { UserDefaults.standard.bool(forKey: "diagnosticoTeclas") }
        set { UserDefaults.standard.set(newValue, forKey: "diagnosticoTeclas") }
    }

    private(set) var state: AppState = .ocioso {
        didSet { atualizarIcone() }
    }

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        carregarPreferencias()
        configurarPainel()
        atualizarIcone()
        configurarInicioAutomatico()
        montarMenu()
        configurarDitado()
        configurarHotkey()
        pedirPermissoesIniciais()

        // Prepara o motor logo na abertura. A PRIMEIRA carga de cada execução paga a
        // compilação dos shaders da GPU (~7s); pagá-la aqui, em segundo plano, evita
        // que ela caia justamente no primeiro ditado do usuário. Depois disso, o
        // modelo é solto por ociosidade e as recargas custam ~0,4s.
        WhisperMotor.shared.preaquecer()
    }

    // MARK: Setup

    private func carregarPreferencias() {
        let d = UserDefaults.standard

        // Migração única para o modo mãos livres. Quem já usava o app tinha um atalho
        // de "segurar" salvo, e sem isso a nova experiência não chegaria nele. Roda
        // uma vez só — depois disso a escolha do menu manda.
        if !d.bool(forKey: "migrouMaosLivres") {
            d.set(true, forKey: "migrouMaosLivres")
            atalhoAtual = AtalhosPreset.padrao
            persistirAtalho(atalhoAtual)
            return
        }

        guard let tipoStr = d.string(forKey: "atalhoTipo") else { return }
        let keyCode = UInt32(d.integer(forKey: "atalhoKeyCode"))
        let nome = d.string(forKey: "atalhoNome") ?? "Atalho"
        switch tipoStr {
        case "duploToque":
            atalhoAtual = Atalho(tipo: .duploToque(keyCode: keyCode), nome: nome)
        case "modificador":
            atalhoAtual = Atalho(tipo: .modificador(keyCode: keyCode), nome: nome)
        default:
            let mods = UInt32(d.integer(forKey: "atalhoModifiers"))
            // Somente tecla única: ignora combinações salvas por versões antigas (mantém o padrão).
            if mods == 0 {
                atalhoAtual = Atalho(tipo: .tecla(keyCode: keyCode, modifiers: 0), nome: nome)
            }
        }
    }

    /// Grava o atalho nas preferências, sem registrar nem mexer na UI.
    private func persistirAtalho(_ atalho: Atalho) {
        let d = UserDefaults.standard
        switch atalho.tipo {
        case .tecla(let keyCode, let modifiers):
            d.set("tecla", forKey: "atalhoTipo")
            d.set(Int(keyCode), forKey: "atalhoKeyCode")
            d.set(Int(modifiers), forKey: "atalhoModifiers")
        case .modificador(let keyCode):
            d.set("modificador", forKey: "atalhoTipo")
            d.set(Int(keyCode), forKey: "atalhoKeyCode")
        case .duploToque(let keyCode):
            d.set("duploToque", forKey: "atalhoTipo")
            d.set(Int(keyCode), forKey: "atalhoKeyCode")
        }
        d.set(atalho.nome, forKey: "atalhoNome")
    }

    /// Aplica e persiste um atalho (vindo de preset ou do gravador), registrando-o de imediato.
    private func aplicarAtalho(_ atalho: Atalho) {
        atalhoAtual = atalho
        persistirAtalho(atalho)
        if HotkeyManager.shared.registrar(atalho) {
            ultimaMensagem = "Atalho definido: \(atalho.nome)"
        } else {
            ultimaMensagem = "Atalho \(atalho.nome) em uso pelo sistema — escolha outro."
        }
        montarMenu()
    }

    private func configurarDitado() {
        dictation.onEstado = { [weak self] estado in
            self?.state = estado
            self?.montarMenu()
        }
        dictation.onMensagem = { [weak self] msg in
            self?.ultimaMensagem = msg
            self?.montarMenu()
        }
    }

    private func configurarHotkey() {
        HotkeyManager.shared.onPressed = { [weak self] in self?.dictation.atalhoPressionado() }
        HotkeyManager.shared.onReleased = { [weak self] in self?.dictation.atalhoSolto() }
        HotkeyManager.shared.onToqueDuplo = { [weak self] in self?.dictation.alternarGravacao() }
        // Diagnóstico: mostra no menu qualquer tecla modificadora detectada globalmente,
        // mesmo que não seja a configurada — ajuda a identificar o que um teclado incomum
        // (ex.: Bluetooth) está realmente enviando. Desligado por padrão, senão cada toque
        // apaga a mensagem útil ("Inserido: …").
        HotkeyManager.shared.onEventoQualquerModificador = { [weak self] codigo, pressionado in
            guard let self, self.diagnosticoLigado else { return }
            self.ultimaMensagem = "Detectado: código \(codigo) — \(pressionado ? "pressionado" : "solto")"
            self.montarMenu()
        }
        if !HotkeyManager.shared.registrar(atalhoAtual) {
            ultimaMensagem = "Atalho \(atalhoAtual.nome) em uso pelo sistema — escolha outro."
            montarMenu()
        }
    }

    private func pedirPermissoesIniciais() {
        Task { _ = await Permissions.pedirMicrofone() }
        if !Permissions.acessibilidadeAutorizada {
            Permissions.pedirAcessibilidade()
        }
    }

    /// Na primeira execução, liga o "abrir junto com o Mac" (uma vez só).
    private func configurarInicioAutomatico() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "loginConfigurado") else { return }
        d.set(true, forKey: "loginConfigurado")
        do {
            try LoginItem.definir(true)
        } catch {
            ultimaMensagem = "Início automático: \(error)"
        }
    }

    // MARK: Ícone

    private func atualizarIcone() {
        guard let button = statusItem.button else { return }
        button.image = NSImage(systemSymbolName: state.symbolName,
                               accessibilityDescription: state.descricao)
        button.toolTip = "VozLivre — \(state.descricao)"
        atualizarPisca(button)
    }

    /// Pisca o ícone enquanto está ouvindo. No modo mãos livres nada fica segurado,
    /// então o ícone é a única confirmação contínua de que o microfone está aberto.
    private func atualizarPisca(_ button: NSStatusBarButton) {
        timerPisca?.invalidate()
        timerPisca = nil
        button.alphaValue = 1.0

        guard case .gravando = state else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { _ in
            MainActor.assumeIsolated {
                button.alphaValue = button.alphaValue > 0.6 ? 0.3 : 1.0
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        timerPisca = timer
    }

    // MARK: Menu

    /// Atualiza o que o painel mostra. Mantém o nome antigo porque é chamado de
    /// muitos pontos do fluxo; o que mudou foi o destino — antes montava um NSMenu,
    /// agora alimenta a interface em SwiftUI.
    private func montarMenu() {
        estado.estadoAtual = state
        estado.mensagem = ultimaMensagem
        estado.nomeDoAtalho = atalhoAtual.nome
        estado.atalhoEhDuploToque = atalhoAtual.forcaToggle
        estado.presets = AtalhosPreset.todos.map(\.nome)
        estado.atualizarContagens()
    }

    /// Liga os botões do painel às ações que já existiam no menu.
    private func configurarPainel() {
        statusItem.menu = nil
        if let botao = statusItem.button {
            botao.target = self
            botao.action = #selector(cliqueNoIcone)
        }
        estado.aoGravarNovoAtalho = { [weak self] in
            self?.painel.fechar()
            self?.gravarNovoAtalho()
        }
        estado.aoSelecionarPreset = { [weak self] nome in
            guard let preset = AtalhosPreset.todos.first(where: { $0.nome == nome }) else { return }
            self?.aplicarAtalho(preset)
        }
        estado.aoEditarVocabulario = { [weak self] in
            self?.painel.fechar()
            self?.editarVocabulario()
        }
        // --- Reunião ao vivo (caminho paralelo: nunca interfere na gravação) ---
        reuniao.onBuffersAoVivo = { [weak self] doSistema, doMic in
            guard let self, self.estado.aoVivoLigado else { return }
            self.aoVivo.alimentar(outros: doSistema, voce: doMic)
        }
        aoVivo.onFala = { [weak self] fala in
            guard let self else { return }
            let quadro = JanelaAoVivo.shared.estado
            quadro.acrescentar(fala)
            if quadro.assistenteLigado {
                self.assistente.considerar(fala, contexto: quadro.falas)
            }
        }
        JanelaAoVivo.shared.estado.onPausarRetomar = { [weak self] in
            self?.reuniao.atalhoPressionado()
        }
        JanelaAoVivo.shared.estado.onEncerrar = { [weak self] in
            self?.reuniao.pararEGerarResumo()
        }
        assistente.onDicaParcial = { pergunta, parcial in
            JanelaAoVivo.shared.estado.emAndamento(pergunta: pergunta, texto: parcial)
        }
        assistente.onDica = { pergunta, dica in
            JanelaAoVivo.shared.estado.acrescentar(dica: dica, para: pergunta)
        }
        assistente.onSemBase = { pergunta in
            JanelaAoVivo.shared.estado.acrescentarSemBase(para: pergunta)
        }
        assistente.onPensando = { pensando in
            JanelaAoVivo.shared.estado.pensando = pensando
        }
        assistente.onErro = { [weak self] msg in
            self?.estado.mensagemDaReuniao = "Assistente: \(msg.prefix(60))"
        }

        // --- Modo Reunião ---
        reuniao.onEstado = { [weak self] novo in
            guard let self else { return }
            self.estado.estadoDaReuniao = novo
            self.acompanharDuracao(novo)
            self.acompanharAoVivo(novo)
            self.montarMenu()
        }
        reuniao.onMensagem = { [weak self] msg in
            self?.estado.mensagemDaReuniao = msg
            self?.montarMenu()
        }
        estado.aoIniciarReuniao = { [weak self] in self?.reuniao.iniciar() }
        estado.aoPausarOuRetomar = { [weak self] in self?.reuniao.atalhoPressionado() }
        estado.aoEncerrarReuniao = { [weak self] in self?.reuniao.pararEGerarResumo() }
        estado.aoRegerarResumo = { [weak self] url in
            guard let self else { return }
            // O painel FICA ABERTO de propósito: fechá-lo escondia o progresso e,
            // pior, escondia a mensagem de erro — de fora parecia que o botão não
            // fazia nada.
            self.estado.estadoDaReuniao = .gerandoResumo
            self.estado.mensagemDaReuniao = "Lendo \(url.lastPathComponent)…"
            Task { @MainActor in
                do {
                    let saida = try await RecordingController.gerarResumoDeArquivo(
                        url, modo: self.reuniao.modoResumo) { aviso in
                            Task { @MainActor in self.estado.mensagemDaReuniao = aviso }
                        }
                    self.estado.mensagemDaReuniao = "Resumo pronto: \(saida.lastPathComponent)"
                    NSWorkspace.shared.open(saida)
                } catch {
                    // Falta de chave tem conserto imediato: abre o campo para colar.
                    // Qualquer outro motivo vai para o alerta com detalhe em disco.
                    if case SummaryError.semChave = error {
                        self.estado.mensagemDaReuniao = "Falta a chave da API."
                        self.pedirChaveDaAPI()
                    } else {
                        self.relatarFalhaDoResumo(error, origem: url)
                    }
                }
                self.estado.estadoDaReuniao = .ocioso
                self.montarMenu()
            }
        }

        estado.aoSalvarPerfil = { [weak self] in
            guard let self else { return }
            self.painel.fechar()
            let alerta = NSAlert()
            alerta.messageText = "Salvar este contexto como perfil"
            alerta.informativeText = "Fica em Documentos/VozLivre/Perfis como arquivo de texto — "
                + "dá para editar fora do app e reaproveitar nas próximas reuniões."
            let campo = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
            campo.placeholderString = "ex.: Fazenda Lagoa"
            campo.stringValue = self.estado.perfilEmUso
            alerta.accessoryView = campo
            alerta.addButton(withTitle: "Salvar")
            alerta.addButton(withTitle: "Cancelar")
            NSApp.activate(ignoringOtherApps: true)
            if alerta.runModal() == .alertFirstButtonReturn {
                let nome = campo.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !nome.isEmpty {
                    PerfisDeReuniao.salvar(nome: nome, texto: BriefingDaReuniao.texto)
                    self.estado.perfilEmUso = nome
                    self.estado.mensagemDaReuniao = "Perfil “\(nome)” salvo."
                }
            }
            self.montarMenu()
        }

        estado.aoDefinirChaveDoJEV = { [weak self] in
            self?.painel.fechar()
            self?.pedirChave(titulo: "Chave do Jev (TypeSafe)",
                             explicacao: "Usada só para decidir, durante a reunião, se uma fala é "
                                 + "pergunta dirigida a você — antes de gastar uma consulta à IA. "
                                 + "Sem ela, o app usa o modelo do próprio Mac.",
                             atual: APIKeyStore.chaveJEV) { valor in
                APIKeyStore.salvarJEV(valor)
            }
        }

        estado.aoRecuperarSessao = { [weak self] url in
            guard let self else { return }
            self.estado.estadoDaReuniao = .gerandoResumo
            self.estado.mensagemDaReuniao = "Recuperando \(url.lastPathComponent)…"
            Task { @MainActor in
                do {
                    let saida = try await RecordingController.recuperarSessao(
                        url, modo: self.reuniao.modoResumo) { aviso in
                            Task { @MainActor in self.estado.mensagemDaReuniao = aviso }
                        }
                    self.estado.mensagemDaReuniao = "Recuperado: \(saida.lastPathComponent)"
                    NSWorkspace.shared.open(saida)
                } catch {
                    self.relatarFalhaDoResumo(error, origem: url)
                }
                self.estado.estadoDaReuniao = .ocioso
                self.montarMenu()
            }
        }
        estado.aoDescartarSessao = { [weak self] url in
            let alerta = NSAlert()
            alerta.messageText = "Descartar esta gravação?"
            alerta.informativeText = "O áudio de \(url.lastPathComponent) some para sempre."
            alerta.addButton(withTitle: "Descartar")
            alerta.addButton(withTitle: "Cancelar")
            alerta.alertStyle = .warning
            NSApp.activate(ignoringOtherApps: true)
            if alerta.runModal() == .alertFirstButtonReturn {
                SessionExporter.descartarSessao(url)
            }
            self?.montarMenu()
        }

        estado.aoDefinirChaveDaAPI = { [weak self] in
            self?.painel.fechar()
            self?.pedirChaveDaAPI()
        }

        estado.aoMudarLogin = { [weak self] ligado in
            do {
                try LoginItem.definir(ligado)
                self?.ultimaMensagem = ligado ? "Vai abrir junto com o Mac." : "Não abre mais no login."
            } catch {
                self?.ultimaMensagem = "\(error)"
            }
            self?.montarMenu()
        }
    }

    /// Abre e fecha a janela ao vivo junto com a reunião.
    private func acompanharAoVivo(_ novo: EstadoDaReuniao) {
        let quadro = JanelaAoVivo.shared.estado
        quadro.gravando = (novo == .gravando)
        quadro.pausado = (novo == .pausado)

        guard estado.aoVivoLigado else { return }
        switch novo {
        case .gravando:
            if !JanelaAoVivo.shared.estaVisivel {
                quadro.limpar()
                aoVivo.reiniciar()
                JanelaAoVivo.shared.mostrar()
            }
        case .pausado:
            break
        case .gerandoResumo, .ocioso:
            // Encerrar a reunião fecha a janela, venha o comando do widget ou do
            // painel. Antes eu só parava de transcrever e deixava a janela aberta.
            aoVivo.encerrar()
            JanelaAoVivo.shared.esconder()
            BriefingDaReuniao.aoEncerrarReuniao()
        }
    }

    /// Mantém o cronômetro da reunião correndo enquanto ela está ativa.
    private func acompanharDuracao(_ novo: EstadoDaReuniao) {
        timerDaReuniao?.invalidate()
        timerDaReuniao = nil
        guard novo == .gravando || novo == .pausado else {
            estado.duracaoDaReuniao = 0
            return
        }
        let inicio = Date().addingTimeInterval(-estado.duracaoDaReuniao)
        let t = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                self.estado.duracaoDaReuniao = Date().timeIntervalSince(inicio)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timerDaReuniao = t
    }

    /// Mostra a falha do resumo onde é impossível não ver, e deixa o detalhe em
    /// disco para investigar depois.
    ///
    /// Uma falha silenciosa aqui é especialmente cruel: a transcrição custou dezenas
    /// de minutos e o usuário fica sem saber se o botão sequer funcionou.
    private func relatarFalhaDoResumo(_ erro: Error, origem: URL) {
        let detalhe = (erro as NSError).localizedDescription
        estado.mensagemDaReuniao = "Falhou: \(detalhe)"

        let registro = origem.deletingLastPathComponent()
            .appendingPathComponent(origem.deletingPathExtension().lastPathComponent + "_erro.txt")
        let conteudo = """
        Falha ao gerar o resumo
        Quando: \(Date())
        Arquivo: \(origem.path)
        Modo: \(reuniao.modoResumo.descricao)
        Erro: \(detalhe)
        Detalhe técnico: \(String(describing: erro))
        """
        try? conteudo.write(to: registro, atomically: true, encoding: .utf8)

        let alerta = NSAlert()
        alerta.messageText = "Não consegui gerar o resumo"
        alerta.informativeText = detalhe + "\n\nA transcrição continua salva — dá para tentar de novo."
        alerta.alertStyle = .warning
        alerta.addButton(withTitle: "Ver detalhes")
        alerta.addButton(withTitle: "Fechar")
        NSApp.activate(ignoringOtherApps: true)
        if alerta.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.activateFileViewerSelecting([registro])
        }
    }

    /// Pede a chave da API do Gemini, usada só pelo resumo em nuvem.
    private func pedirChaveDaAPI() {
        pedirChave(titulo: "Chave da API do Gemini",
                   explicacao: "Usada apenas para gerar o resumo da reunião no modo Nuvem.",
                   atual: APIKeyStore.chave) { APIKeyStore.salvar($0) }
    }

    /// Campo de chave reaproveitado pelas duas (Gemini e Jev) — toda chave fica no
    /// Chaveiro do macOS, nunca em arquivo.
    private func pedirChave(titulo: String,
                            explicacao: String,
                            atual: String?,
                            aoSalvar: @escaping (String) -> Void) {
        let alerta = NSAlert()
        alerta.messageText = titulo
        alerta.informativeText = explicacao + "\n\nFica guardada no Chaveiro do seu Mac."
        let campo = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        campo.placeholderString = "cole a chave aqui"
        campo.stringValue = atual ?? ""
        alerta.accessoryView = campo
        alerta.addButton(withTitle: "Salvar")
        alerta.addButton(withTitle: "Cancelar")
        NSApp.activate(ignoringOtherApps: true)
        if alerta.runModal() == .alertFirstButtonReturn {
            let valor = campo.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            aoSalvar(valor)
            estado.mensagemDaReuniao = valor.isEmpty ? "Chave removida." : "Chave salva no Chaveiro."
        }
        montarMenu()
    }

    @objc private func cliqueNoIcone() {
        guard let botao = statusItem.button else { return }
        painel.alternar(ancoradoEm: botao)
    }

    // MARK: Ações

    @objc private func selecionarModo(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let m = ModoAtivacao(rawValue: raw) else { return }
        dictation.modo = m
        montarMenu()
    }

    @objc private func selecionarAtalho(_ sender: NSMenuItem) {
        guard let nome = sender.representedObject as? String,
              let preset = AtalhosPreset.todos.first(where: { $0.nome == nome }) else { return }
        aplicarAtalho(preset)
    }

    @objc private func gravarNovoAtalho() {
        // Desliga o atalho atual enquanto o gravador está aberto: senão, tocar
        // Caps Lock 2x pra regravar o mesmo atalho também disparava um ditado de
        // verdade, que ficava gravando depois que a janela fechava.
        HotkeyManager.shared.desregistrar()
        var capturado: Atalho?
        ShortcutRecorder.shared.abrir { atalho in capturado = atalho }   // modal: volta só ao fechar
        if let capturado {
            aplicarAtalho(capturado)
        } else if !HotkeyManager.shared.registrar(atalhoAtual) {
            ultimaMensagem = "Atalho \(atalhoAtual.nome) em uso pelo sistema — escolha outro."
            montarMenu()
        }
    }

    @objc private func editarVocabulario() {
        VocabularioWindow.shared.abrir { [weak self] in
            let quantos = Vocabulario.termosDoUsuario.count
            self?.ultimaMensagem = quantos == 0
                ? "Vocabulário limpo — usando a lista padrão."
                : "Vocabulário salvo: \(quantos) termo\(quantos == 1 ? "" : "s")."
            self?.montarMenu()
        }
    }

    @objc private func alternarHUD() {
        HUDPreferencia.ativo.toggle()
        if !HUDPreferencia.ativo { VoiceHUD.shared.esconder() }
        ultimaMensagem = HUDPreferencia.ativo ? "Onda de voz ligada." : "Onda de voz desligada."
        montarMenu()
    }

    @objc private func alternarSom() {
        Feedback.ativo.toggle()
        ultimaMensagem = Feedback.ativo ? "Aviso sonoro ligado." : "Aviso sonoro desligado."
        montarMenu()
    }

    @objc private func alternarDiario() {
        DiarioDeDitados.ativo.toggle()
        ultimaMensagem = DiarioDeDitados.ativo
            ? "Histórico ligado — fica em Documentos/VozLivre, só no seu Mac."
            : "Histórico desligado."
        montarMenu()
    }

    @objc private func abrirDiario() {
        DiarioDeDitados.revelarNoFinder()
    }

    @objc private func apagarDiario() {
        let alerta = NSAlert()
        alerta.messageText = "Apagar o histórico de ditados?"
        alerta.informativeText = "Some com \(DiarioDeDitados.quantidadeDeLinhas) registros. Não dá pra desfazer."
        alerta.addButton(withTitle: "Apagar")
        alerta.addButton(withTitle: "Cancelar")
        alerta.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        if alerta.runModal() == .alertFirstButtonReturn {
            DiarioDeDitados.apagar()
            ultimaMensagem = "Histórico apagado."
        }
        montarMenu()
    }

    @objc private func alternarDiagnostico() {
        diagnosticoLigado.toggle()
        ultimaMensagem = diagnosticoLigado ? "Diagnóstico ligado — aperte uma tecla." : "Pronto"
        montarMenu()
    }

    @objc private func abrirMicrofone() { Permissions.abrirAjustesMicrofone() }
    @objc private func abrirAcessibilidade() { Permissions.abrirAjustesAcessibilidade() }

    @objc private func alternarLogin() {
        do {
            try LoginItem.definir(!LoginItem.ativo)
            ultimaMensagem = LoginItem.ativo ? "Vai abrir junto com o Mac." : "Não abre mais no login."
        } catch {
            ultimaMensagem = "\(error)"
        }
        montarMenu()
    }
}
