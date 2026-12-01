import AVFoundation
import AppKit
import NucleoVoz

/// Confere, em poucos segundos, se o app está pronto para trabalhar.
///
/// Nasceu de dois episódios reais: uma reunião que quase começou com o app quebrado,
/// e outra em que a transcrição rodou por inteiro e só no fim descobrimos que o
/// modelo de IA do resumo tinha sido aposentado pelo fornecedor. Nos dois casos a
/// falha só apareceu quando já era tarde. Aqui ela aparece antes.
@MainActor
enum VerificacaoDeSaude {

    enum Situacao {
        case bom(String)
        case atencao(String)
        case ruim(String)

        var simbolo: String {
            switch self {
            case .bom: return "checkmark.circle.fill"
            case .atencao: return "exclamationmark.triangle.fill"
            case .ruim: return "xmark.octagon.fill"
            }
        }
        var detalhe: String {
            switch self {
            case .bom(let t), .atencao(let t), .ruim(let t): return t
            }
        }
        var ok: Bool { if case .bom = self { return true }; return false }
    }

    struct Item: Identifiable {
        let id = UUID()
        let nome: String
        let situacao: Situacao
        /// O que fazer a respeito, quando há o que fazer.
        let acao: (() -> Void)?
    }

    /// Roda tudo. Demora alguns segundos por causa do teste real de transcrição.
    static func executar(passo: @escaping (String) -> Void) async -> [Item] {
        var itens: [Item] = []

        passo("Conferindo permissões…")
        itens.append(Item(nome: "Microfone",
                          situacao: Permissions.microfoneAutorizado
                            ? .bom("autorizado")
                            : .ruim("sem permissão — o ditado não funciona"),
                          acao: Permissions.microfoneAutorizado ? nil : { Permissions.abrirAjustesMicrofone() }))

        itens.append(Item(nome: "Acessibilidade",
                          situacao: Permissions.acessibilidadeAutorizada
                            ? .bom("autorizada")
                            : .ruim("sem permissão — o texto não é escrito na tela"),
                          acao: Permissions.acessibilidadeAutorizada ? nil : { Permissions.abrirAjustesAcessibilidade() }))

        itens.append(Item(nome: "Áudio do sistema",
                          situacao: Permissions.gravacaoTelaAutorizada
                            ? .bom("autorizado — o Modo Reunião grava as outras pessoas")
                            : .atencao("sem permissão — só o Modo Reunião precisa disto"),
                          acao: Permissions.gravacaoTelaAutorizada ? nil : { Permissions.abrirAjustesGravacaoTela() }))

        passo("Testando o microfone…")
        itens.append(await testarMicrofone())

        passo("Testando o reconhecimento de voz…")
        itens.append(await testarTranscricao())

        passo("Testando a IA do resumo…")
        itens.append(await testarResumo())

        passo("Conferindo o disco…")
        itens.append(testarEspaco())

        let pendentes = SessionExporter.sessoesInterrompidas()
        if !pendentes.isEmpty {
            itens.append(Item(nome: "Gravações pendentes",
                              situacao: .atencao("\(pendentes.count) reunião(ões) gravada(s) e não transcrita(s)"),
                              acao: { NSWorkspace.shared.activateFileViewerSelecting([SessionExporter.pastaDeSessoes]) }))
        }
        return itens
    }

    // MARK: Testes individuais

    /// Abre o microfone de verdade por meio segundo e vê se chega áudio.
    ///
    /// Testar só a permissão não basta: com AirPods já aconteceu de a permissão estar
    /// concedida e mesmo assim nenhum áudio chegar.
    private static func testarMicrofone() async -> Item {
        let gravador = AudioRecorder()
        do {
            try gravador.iniciar()
            try? await Task.sleep(nanoseconds: 500_000_000)
            let coletado = try await gravador.pararEColetar()
            let quadros = coletado.buffers.reduce(0) { $0 + Int($1.frameLength) }
            let taxa = Int(coletado.format.sampleRate / 1000)
            return Item(nome: "Captura de áudio",
                        situacao: quadros > 1000
                            ? .bom("entrando a \(taxa) kHz")
                            : .ruim("o microfone não entregou áudio"),
                        acao: nil)
        } catch {
            return Item(nome: "Captura de áudio",
                        situacao: .ruim("falhou: \(error.localizedDescription)"),
                        acao: nil)
        }
    }

    /// Transcreve um trecho embutido no app e confere se o resultado bate.
    private static func testarTranscricao() async -> Item {
        guard let amostra = Bundle.main.url(forResource: "amostra-saude", withExtension: "wav") else {
            return Item(nome: "Reconhecimento de voz",
                        situacao: .atencao("sem amostra para testar"), acao: nil)
        }
        let inicio = Date()
        do {
            let texto = try await WhisperMotor.shared.transcreverArquivo(amostra)
            let ms = Int(Date().timeIntervalSince(inicio) * 1000)
            let reconheceu = texto.localizedCaseInsensitiveContains("prazo")
            return Item(nome: "Reconhecimento de voz",
                        situacao: reconheceu
                            ? .bom("funcionando — \(ms) ms")
                            : .atencao("respondeu algo inesperado: \(texto.prefix(40))"),
                        acao: nil)
        } catch {
            return Item(nome: "Reconhecimento de voz",
                        situacao: .ruim("falhou: \(error.localizedDescription)"), acao: nil)
        }
    }

    /// Pergunta de verdade à API do resumo — é o teste que teria evitado descobrir,
    /// depois de uma reunião inteira, que o modelo tinha sido aposentado.
    private static func testarResumo() async -> Item {
        guard ModoResumo(rawValue: UserDefaults.standard.string(forKey: "modoResumo") ?? "nuvem") == .nuvem else {
            return Item(nome: "IA do resumo",
                        situacao: LocalSummaryGenerator.disponivel
                            ? .bom("modelo local pronto")
                            : .atencao("modelo local ainda não está pronto neste Mac"),
                        acao: nil)
        }
        guard APIKeyStore.chave?.isEmpty == false else {
            return Item(nome: "IA do resumo", situacao: .ruim("falta a chave da API"), acao: nil)
        }
        do {
            _ = try await SummaryGenerator.gerar(transcricaoAula: "Teste de conexão.",
                                                 transcricaoVoce: "")
            return Item(nome: "IA do resumo", situacao: .bom("respondendo"), acao: nil)
        } catch {
            return Item(nome: "IA do resumo",
                        situacao: .ruim("não respondeu: \(error.localizedDescription.prefix(70))"),
                        acao: nil)
        }
    }

    private static func testarEspaco() -> Item {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let livre = (try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?
            .volumeAvailableCapacity ?? 0
        let gb = Double(livre) / 1_073_741_824
        // Uma hora de reunião grava cerca de 1,4 GB de áudio bruto.
        return Item(nome: "Espaço em disco",
                    situacao: gb > 10 ? .bom(String(format: "%.0f GB livres", gb))
                                      : .atencao(String(format: "só %.1f GB — uma reunião de 1 h usa ~1,4 GB", gb)),
                    acao: nil)
    }
}
