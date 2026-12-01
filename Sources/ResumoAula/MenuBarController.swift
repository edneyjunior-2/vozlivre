import AppKit

/// Monta o item na barra de menu, reflete o estado da gravação e liga tudo
/// (hotkey de iniciar/pausar + controller de gravação).
@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let controller = RecordingController()

    private var atalhoAtual: Atalho = AtalhosPreset.padrao
    private var ultimaMensagem = "Pronto. Clique em Iniciar Gravação antes da aula."
    private var timerUI: Timer?

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        carregarPreferencias()
        atualizarIcone()
        montarMenu()
        configurarController()
        configurarHotkey()
        pedirPermissoesIniciais()
        iniciarTimerUI()
    }

    // MARK: Setup

    private func carregarPreferencias() {
        let d = UserDefaults.standard
        guard let tipoStr = d.string(forKey: "atalhoTipo") else { return }
        let keyCode = UInt32(d.integer(forKey: "atalhoKeyCode"))
        let nome = d.string(forKey: "atalhoNome") ?? "Atalho"
        if tipoStr == "modificador" {
            atalhoAtual = Atalho(tipo: .modificador(keyCode: keyCode), nome: nome)
        } else {
            let mods = UInt32(d.integer(forKey: "atalhoModifiers"))
            if mods == 0 {
                atalhoAtual = Atalho(tipo: .tecla(keyCode: keyCode, modifiers: 0), nome: nome)
            }
        }
    }

    private func aplicarAtalho(_ atalho: Atalho) {
        atalhoAtual = atalho
        let d = UserDefaults.standard
        switch atalho.tipo {
        case .tecla(let keyCode, let modifiers):
            d.set("tecla", forKey: "atalhoTipo")
            d.set(Int(keyCode), forKey: "atalhoKeyCode")
            d.set(Int(modifiers), forKey: "atalhoModifiers")
        case .modificador(let keyCode):
            d.set("modificador", forKey: "atalhoTipo")
            d.set(Int(keyCode), forKey: "atalhoKeyCode")
        }
        d.set(atalho.nome, forKey: "atalhoNome")
        if HotkeyManager.shared.registrar(atalho) {
            ultimaMensagem = "Atalho definido: \(atalho.nome)"
        } else {
            ultimaMensagem = "Atalho \(atalho.nome) em uso pelo sistema — escolha outro."
        }
        montarMenu()
    }

    private func configurarController() {
        controller.onEstado = { [weak self] _ in
            self?.atualizarIcone()
            self?.montarMenu()
        }
        controller.onMensagem = { [weak self] msg in
            self?.ultimaMensagem = msg
            self?.montarMenu()
        }
    }

    private func configurarHotkey() {
        HotkeyManager.shared.onPressed = { [weak self] in self?.controller.atalhoPressionado() }
        if !HotkeyManager.shared.registrar(atalhoAtual) {
            ultimaMensagem = "Atalho \(atalhoAtual.nome) em uso pelo sistema — escolha outro."
        }
    }

    private func pedirPermissoesIniciais() {
        Task { _ = await Permissions.pedirMicrofone() }
        // Gravação de tela só é pedida quando o usuário clicar em "Iniciar Gravação",
        // pra não misturar dois prompts de permissão logo na primeira abertura.
    }

    private func iniciarTimerUI() {
        timerUI = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.atualizarIcone() }
        }
    }

    // MARK: Ícone

    private func atualizarIcone() {
        guard let button = statusItem.button else { return }
        button.image = NSImage(systemSymbolName: controller.state.symbolName,
                               accessibilityDescription: controller.state.descricao)
        switch controller.state {
        case .gravando, .pausado:
            button.title = " \(controller.tempoDecorridoTexto)"
        default:
            button.title = ""
        }
        button.toolTip = "ResumoAula — \(controller.state.descricao)"
    }

    // MARK: Menu

    private func montarMenu() {
        let menu = NSMenu()

        menu.addItem(NSMenuItem(title: "ResumoAula — \(controller.state.descricao)", action: nil, keyEquivalent: ""))
        let msgItem = NSMenuItem(title: ultimaMensagem, action: nil, keyEquivalent: "")
        msgItem.isEnabled = false
        menu.addItem(msgItem)
        menu.addItem(.separator())

        switch controller.state {
        case .ocioso:
            let item = NSMenuItem(title: "Iniciar Gravação", action: #selector(iniciar), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        case .gravando:
            let item = NSMenuItem(title: "Pausar", action: #selector(pausar), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
            let stop = NSMenuItem(title: "Parar e Gerar Resumo", action: #selector(parar), keyEquivalent: "")
            stop.target = self
            menu.addItem(stop)
        case .pausado:
            let item = NSMenuItem(title: "Retomar", action: #selector(retomar), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
            let stop = NSMenuItem(title: "Parar e Gerar Resumo", action: #selector(parar), keyEquivalent: "")
            stop.target = self
            menu.addItem(stop)
        case .gerandoResumo:
            let item = NSMenuItem(title: "Gerando resumo…", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }

        menu.addItem(.separator())

        // Modo de resumo (local no Neural Engine x nuvem via API do Gemini)
        let modoMenu = NSMenu()
        for m: ModoResumo in [.local, .nuvem] {
            let item = NSMenuItem(title: m.descricao, action: #selector(selecionarModoResumo(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = m.rawValue
            item.state = (controller.modoResumo == m) ? .on : .off
            modoMenu.addItem(item)
        }
        let modoRoot = NSMenuItem(title: "Gerar resumo: \(controller.modoResumo.descricao)", action: nil, keyEquivalent: "")
        modoRoot.submenu = modoMenu
        menu.addItem(modoRoot)

        menu.addItem(.separator())

        // Atalho
        let atalhoMenu = NSMenu()
        for preset in AtalhosPreset.todos {
            let item = NSMenuItem(title: preset.nome, action: #selector(selecionarAtalho(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = preset.nome
            item.state = (atalhoAtual.nome == preset.nome) ? .on : .off
            atalhoMenu.addItem(item)
        }
        let atalhoRoot = NSMenuItem(title: "Atalho iniciar/pausar (\(atalhoAtual.nome))", action: nil, keyEquivalent: "")
        atalhoRoot.submenu = atalhoMenu
        menu.addItem(atalhoRoot)

        let gravarItem = NSMenuItem(title: "Gravar novo atalho…", action: #selector(gravarNovoAtalho), keyEquivalent: "")
        gravarItem.target = self
        menu.addItem(gravarItem)

        menu.addItem(.separator())

        // Permissões
        let micOK = Permissions.microfoneAutorizado
        let micItem = NSMenuItem(title: micOK ? "✓ Microfone autorizado" : "⚠️ Autorizar microfone…",
                                 action: micOK ? nil : #selector(abrirMicrofone), keyEquivalent: "")
        micItem.target = self
        menu.addItem(micItem)

        let telaOK = Permissions.gravacaoTelaAutorizada
        let telaItem = NSMenuItem(title: telaOK ? "✓ Gravação de tela autorizada" : "⚠️ Autorizar gravação de tela…",
                                  action: telaOK ? nil : #selector(abrirGravacaoTela), keyEquivalent: "")
        telaItem.target = self
        menu.addItem(telaItem)

        let apiOK = APIKeyStore.configurada
        let apiItem = NSMenuItem(title: apiOK ? "✓ Chave da API configurada" : "⚠️ Configurar chave da API…",
                                 action: #selector(configurarAPIKey), keyEquivalent: "")
        apiItem.target = self
        menu.addItem(apiItem)

        let localOK = LocalSummaryGenerator.disponivel
        let localItem = NSMenuItem(title: localOK ? "✓ Resumo local (Neural Engine) pronto" : "⚠️ Resumo local indisponível",
                                   action: nil, keyEquivalent: "")
        localItem.isEnabled = false
        localItem.toolTip = localOK ? nil : LocalSummaryGenerator.motivoIndisponibilidade
        menu.addItem(localItem)

        menu.addItem(.separator())
        let abrirPastaItem = NSMenuItem(title: "Abrir pasta de resumos", action: #selector(abrirPasta), keyEquivalent: "")
        abrirPastaItem.target = self
        menu.addItem(abrirPastaItem)

        menu.addItem(.separator())
        let sair = NSMenuItem(title: "Sair", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(sair)

        statusItem.menu = menu
    }

    // MARK: Ações

    @objc private func iniciar() { controller.iniciar() }
    @objc private func pausar() { controller.pausar() }
    @objc private func retomar() { controller.retomar() }
    @objc private func parar() { controller.pararEGerarResumo() }

    @objc private func selecionarModoResumo(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let modo = ModoResumo(rawValue: raw) else { return }
        controller.modoResumo = modo
        ultimaMensagem = "Resumo passará a ser gerado: \(modo.descricao)"
        montarMenu()
    }

    @objc private func selecionarAtalho(_ sender: NSMenuItem) {
        guard let nome = sender.representedObject as? String,
              let preset = AtalhosPreset.todos.first(where: { $0.nome == nome }) else { return }
        aplicarAtalho(preset)
    }

    @objc private func gravarNovoAtalho() {
        ShortcutRecorder.shared.abrir { [weak self] atalho in
            self?.aplicarAtalho(atalho)
        }
    }

    @objc private func abrirMicrofone() { Permissions.abrirAjustesMicrofone() }
    @objc private func abrirGravacaoTela() { Permissions.abrirAjustesGravacaoTela() }
    @objc private func abrirPasta() { NSWorkspace.shared.open(SessionExporter.pasta) }

    @objc private func configurarAPIKey() {
        let alert = NSAlert()
        alert.messageText = "Chave da API do Google (Gemini)"
        alert.informativeText = "Cole sua chave. Ela fica guardada no Keychain do seu Mac. Crie uma em aistudio.google.com/apikey."
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        if let atual = APIKeyStore.chave { field.stringValue = atual }
        alert.accessoryView = field
        alert.addButton(withTitle: "Salvar")
        alert.addButton(withTitle: "Cancelar")
        NSApp.activate(ignoringOtherApps: true)
        let resposta = alert.runModal()
        if resposta == .alertFirstButtonReturn {
            let valor = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !valor.isEmpty {
                _ = APIKeyStore.salvar(valor)
                ultimaMensagem = "Chave da API salva."
                montarMenu()
            }
        }
    }
}
