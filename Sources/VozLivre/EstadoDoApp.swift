import NucleoVoz
import AppKit
import SwiftUI

/// Fonte de verdade que o painel SwiftUI observa.
///
/// Guarda só estado de apresentação e encaminha as ações para quem sabe executá-las
/// (o `MenuBarController`), através das closures abaixo. Assim a interface não
/// precisa conhecer HotkeyManager, Permissions ou o motor de transcrição.
@MainActor
final class EstadoDoApp: ObservableObject {

    // Estado exibido
    @Published var estadoAtual: AppState = .ocioso
    @Published var mensagem: String = "Pronto"
    @Published var nomeDoAtalho: String = ""
    @Published var atalhoEhDuploToque: Bool = true
    @Published var presets: [String] = []
    @Published var termosDoUsuario: Int = 0
    @Published var ditadosRegistrados: Int = 0
    @Published var microfoneOK: Bool = false
    @Published var acessibilidadeOK: Bool = false
    /// Guarda contra laço: `atualizarContagens()` reescreve este valor a partir do
    /// sistema, e sem a trava o `didSet` tentaria gravar de volta a cada leitura.
    private var sincronizandoDoSistema = false

    @Published var abreComOMac: Bool = LoginItem.ativo {
        didSet {
            guard !sincronizandoDoSistema, abreComOMac != oldValue else { return }
            aoMudarLogin?(abreComOMac)
        }
    }

    // Modo Reunião
    @Published var estadoDaReuniao: EstadoDaReuniao = .ocioso
    @Published var mensagemDaReuniao: String = "Pronto"
    @Published var duracaoDaReuniao: TimeInterval = 0
    @Published var gravacaoTelaOK: Bool = false
    @Published var temChaveDaAPI: Bool = false
    @Published var temChaveDoJEV: Bool = false

    /// Contexto da reunião. Ligado direto ao armazenamento: o que você digita já
    /// vale para a próxima consulta, sem precisar salvar.
    /// `@Published` com `didSet` que grava, em vez de propriedade computada que
    /// chamava `objectWillChange.send()` no setter.
    ///
    /// A versão anterior publicava a mudança de DENTRO do ciclo de desenho da tela:
    /// o Toggle atualizava, o setter notificava, o SwiftUI reentrava na atualização
    /// e o app morria com falha de acesso à memória ao abrir a aba Reunião.
    @Published var briefing: String = BriefingDaReuniao.texto {
        didSet { BriefingDaReuniao.texto = briefing }
    }
    @Published var perfis: [String] = []
    @Published var perfilEmUso: String = ""

    var aoSalvarPerfil: (() -> Void)?

    func carregarPerfil(_ nome: String) {
        guard let texto = PerfisDeReuniao.carregar(nome) else { return }
        BriefingDaReuniao.texto = texto
        perfilEmUso = nome
        objectWillChange.send()
    }

    func salvarPerfil() { aoSalvarPerfil?() }

    func excluirPerfil(_ nome: String) {
        PerfisDeReuniao.excluir(nome)
        if perfilEmUso == nome { perfilEmUso = "" }
        perfis = PerfisDeReuniao.listar()
        objectWillChange.send()
    }

    func abrirPastaDePerfis() {
        NSWorkspace.shared.activateFileViewerSelecting([PerfisDeReuniao.pasta])
    }

    @Published var lembrarBriefing: Bool = BriefingDaReuniao.lembrarEntreReunioes {
        didSet { BriefingDaReuniao.lembrarEntreReunioes = lembrarBriefing }
    }

    var reuniaoAtiva: Bool {
        estadoDaReuniao == .gravando || estadoDaReuniao == .pausado
    }

    @Published var modeloLocalPronto: Bool = false
    @Published var transcricoesSalvas: [URL] = []
    @Published var sessoesInterrompidas: [URL] = []
    @Published var espacoDasGravacoes: Int64 = 0

    // Verificação de saúde
    @Published var itensDeSaude: [VerificacaoDeSaude.Item] = []
    @Published var verificandoSaude = false
    @Published var passoDaVerificacao = ""

    /// Roda a verificação completa. Demora alguns segundos: testa de verdade, não
    /// apenas consulta estados.
    func verificarSaude() {
        guard !verificandoSaude else { return }
        verificandoSaude = true
        itensDeSaude = []
        Task { @MainActor in
            let resultado = await VerificacaoDeSaude.executar { [weak self] passo in
                self?.passoDaVerificacao = passo
            }
            self.itensDeSaude = resultado
            self.passoDaVerificacao = ""
            self.verificandoSaude = false
        }
    }

    /// Mesma chave e mesmo padrão que o RecordingController usa — eram dois padrões
    /// diferentes, o painel dizia uma coisa e o motor fazia outra.
    @Published var modoDoResumo: ModoResumo =
        ModoResumo(rawValue: UserDefaults.standard.string(forKey: "modoResumo") ?? "") ?? .nuvem {
        didSet { UserDefaults.standard.set(modoDoResumo.rawValue, forKey: "modoResumo") }
    }

    var gravando: Bool { if case .gravando = estadoAtual { return true }; return false }

    // Preferências simples, lidas e escritas direto
    @Published var hudAtivo: Bool = HUDPreferencia.ativo {
        didSet {
            HUDPreferencia.ativo = hudAtivo
            if !hudAtivo { VoiceHUD.shared.esconder() }
        }
    }
    @Published var somAtivo: Bool = Feedback.ativo {
        didSet { Feedback.ativo = somAtivo }
    }
    @Published var diarioAtivo: Bool = DiarioDeDitados.ativo {
        didSet { DiarioDeDitados.ativo = diarioAtivo }
    }
    @Published var diagnosticoAtivo: Bool = UserDefaults.standard.bool(forKey: "diagnosticoTeclas") {
        didSet { UserDefaults.standard.set(diagnosticoAtivo, forKey: "diagnosticoTeclas") }
    }

    /// Transcrição ao vivo durante a reunião. Ligada por padrão, mas o fluxo de
    /// gravação funciona igual com ela desligada.
    @Published var aoVivoLigado: Bool =
        (UserDefaults.standard.object(forKey: "aoVivoLigado") as? Bool ?? true) {
        didSet { UserDefaults.standard.set(aoVivoLigado, forKey: "aoVivoLigado") }
    }

    /// Gravar também um vídeo da tela durante a reunião. Desligado por padrão:
    /// só grava a tela quando o usuário pede.
    @Published var gravarTela: Bool = RecordingController.gravarTelaLigado {
        didSet { RecordingController.gravarTelaLigado = gravarTela }
    }

    func alternarJanelaAoVivo() { JanelaAoVivo.shared.alternar() }

    // Ações, preenchidas por quem monta o app
    var aoGravarNovoAtalho: (() -> Void)?
    var aoSelecionarPreset: ((String) -> Void)?
    var aoEditarVocabulario: (() -> Void)?
    var aoMudarLogin: ((Bool) -> Void)?
    var aoAtualizar: (() -> Void)?

    // Ações do Modo Reunião
    var aoIniciarReuniao: (() -> Void)?
    var aoPausarOuRetomar: (() -> Void)?
    var aoEncerrarReuniao: (() -> Void)?
    var aoDefinirChaveDaAPI: (() -> Void)?
    var aoDefinirChaveDoJEV: (() -> Void)?
    var aoRegerarResumo: ((URL) -> Void)?
    var aoRecuperarSessao: ((URL) -> Void)?
    var aoDescartarSessao: ((URL) -> Void)?

    // MARK: Ações da interface

    func gravarNovoAtalho() { aoGravarNovoAtalho?() }
    func selecionarPreset(_ nome: String) { aoSelecionarPreset?(nome) }
    func editarVocabulario() { aoEditarVocabulario?() }

    func definirHUD(_ ligado: Bool) {
        HUDPreferencia.ativo = ligado
        if !ligado { VoiceHUD.shared.esconder() }
        objectWillChange.send()
    }

    func definirSom(_ ligado: Bool) {
        Feedback.ativo = ligado
        objectWillChange.send()
    }

    func definirDiagnostico(_ ligado: Bool) {
        UserDefaults.standard.set(ligado, forKey: "diagnosticoTeclas")
        objectWillChange.send()
    }

    func definirLogin(_ ligado: Bool) {
        aoMudarLogin?(ligado)
    }

    func definirDiario(_ ligado: Bool) {
        DiarioDeDitados.ativo = ligado
        mensagem = ligado
            ? "Histórico ligado — fica em Documentos/VozLivre."
            : "Histórico desligado."
        atualizarContagens()
    }

    func abrirDiario() { DiarioDeDitados.revelarNoFinder() }

    func apagarDiario() {
        let alerta = NSAlert()
        alerta.messageText = "Apagar o histórico de ditados?"
        alerta.informativeText = "Some com \(DiarioDeDitados.quantidadeDeLinhas) registros. Não dá para desfazer."
        alerta.addButton(withTitle: "Apagar")
        alerta.addButton(withTitle: "Cancelar")
        alerta.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        if alerta.runModal() == .alertFirstButtonReturn {
            DiarioDeDitados.apagar()
            mensagem = "Histórico apagado."
        }
        atualizarContagens()
    }

    func iniciarReuniao() { aoIniciarReuniao?() }
    func pausarOuRetomar() { aoPausarOuRetomar?() }
    func encerrarReuniao() { aoEncerrarReuniao?() }
    func definirChaveDaAPI() { aoDefinirChaveDaAPI?() }
    func definirChaveDoJEV() { aoDefinirChaveDoJEV?() }
    func regerarResumo(_ url: URL) { aoRegerarResumo?(url) }
    func recuperarSessao(_ url: URL) { aoRecuperarSessao?(url) }
    func descartarSessao(_ url: URL) { aoDescartarSessao?(url) }
    func abrirAjustesGravacaoTela() { Permissions.abrirAjustesGravacaoTela() }
    func abrirPastaDosResumos() {
        NSWorkspace.shared.activateFileViewerSelecting([SessionExporter.pasta])
    }

    func abrirAjustesMicrofone() { Permissions.abrirAjustesMicrofone() }
    func abrirAjustesAcessibilidade() { Permissions.abrirAjustesAcessibilidade() }
    func abrirAjustesDoSistema() {
        microfoneOK ? Permissions.abrirAjustesAcessibilidade() : Permissions.abrirAjustesMicrofone()
    }

    func atualizarContagens() {
        termosDoUsuario = Vocabulario.termosDoUsuario.count
        ditadosRegistrados = DiarioDeDitados.quantidadeDeLinhas
        microfoneOK = Permissions.microfoneAutorizado
        acessibilidadeOK = Permissions.acessibilidadeAutorizada
        sincronizandoDoSistema = true
        abreComOMac = LoginItem.ativo
        sincronizandoDoSistema = false
        gravacaoTelaOK = Permissions.gravacaoTelaAutorizada
        temChaveDaAPI = (APIKeyStore.chave?.isEmpty == false)
        temChaveDoJEV = (APIKeyStore.chaveJEV?.isEmpty == false)
        perfis = PerfisDeReuniao.listar()
        modeloLocalPronto = LocalSummaryGenerator.disponivel
        transcricoesSalvas = SessionExporter.transcricoesSalvas()
        sessoesInterrompidas = SessionExporter.sessoesInterrompidas()
        espacoDasGravacoes = SessionExporter.espacoOcupadoPelasSessoes()
        objectWillChange.send()
    }
}
