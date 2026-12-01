import AppKit
import SwiftUI

/// Estado compartilhado entre a reunião e a janela ao vivo.
@MainActor
final class EstadoAoVivo: ObservableObject {
    @Published var falas: [TranscricaoAoVivo.Fala] = []
    @Published var dicas: [Dica] = []
    @Published var pensando = false
    @Published var assistenteLigado = true
    /// Espelha o estado da gravação, para o widget mostrar o botão certo.
    @Published var gravando = false
    @Published var pausado = false

    /// Ações da própria reunião, para não precisar abrir o painel da barra de menu.
    var onPausarRetomar: (() -> Void)?
    var onEncerrar: (() -> Void)?

    struct Dica: Identifiable, Equatable {
        let id = UUID()
        /// A pergunta que gerou a sugestão. Mostrar as duas juntas é o que torna a
        /// dica utilizável no meio de uma conversa: sem a pergunta à vista, você
        /// precisa procurar no rolo da transcrição a que ela se refere.
        let pergunta: String
        let texto: String
        let quando: Date
        /// Ainda está sendo escrita pelo modelo.
        var emAndamento: Bool = false
        /// Era pergunta para você, mas o briefing não cobria o assunto. O bloco
        /// aparece apagado, só para você saber que o assistente ouviu e não tinha
        /// como responder — silêncio aqui parece app quebrado.
        var semBase: Bool = false
    }

    /// Registra uma pergunta que ficou sem resposta por falta de material.
    func acrescentarSemBase(para pergunta: String) {
        dicas.removeAll { $0.pergunta == pergunta && $0.emAndamento }
        dicas.append(Dica(pergunta: pergunta, texto: "", quando: Date(), semBase: true))
        if dicas.count > 50 { dicas.removeFirst(dicas.count - 50) }
    }

    func acrescentar(_ fala: TranscricaoAoVivo.Fala) {
        falas.append(fala)
        // Segura a memória e o desenho: reunião longa não pode acumular mil blocos.
        if falas.count > 200 { falas.removeFirst(falas.count - 200) }
    }

    /// Mostra (ou atualiza) a sugestão que está sendo escrita agora.
    ///
    /// Enquanto o modelo responde, o mesmo bloco vai sendo preenchido em vez de
    /// aparecer de uma vez no fim — é o que faz a espera cair pela metade na
    /// percepção, sem mudar nada no tempo real da resposta.
    func emAndamento(pergunta: String, texto: String) {
        if let i = dicas.lastIndex(where: { $0.pergunta == pergunta && $0.emAndamento }) {
            dicas[i] = Dica(pergunta: pergunta, texto: texto, quando: dicas[i].quando, emAndamento: true)
        } else {
            dicas.append(Dica(pergunta: pergunta, texto: texto, quando: Date(), emAndamento: true))
        }
        if dicas.count > 50 { dicas.removeFirst(dicas.count - 50) }
    }

    /// Remove um bloco que começou a aparecer e não se confirmou.
    func descartarEmAndamento(de pergunta: String) {
        dicas.removeAll { $0.pergunta == pergunta && $0.emAndamento }
    }

    func acrescentar(dica: String, para pergunta: String) {
        if let i = dicas.lastIndex(where: { $0.pergunta == pergunta && $0.emAndamento }) {
            dicas[i] = Dica(pergunta: pergunta, texto: dica, quando: dicas[i].quando, emAndamento: false)
            return
        }
        dicas.append(Dica(pergunta: pergunta, texto: dica, quando: Date(), emAndamento: false))
        if dicas.count > 50 { dicas.removeFirst(dicas.count - 50) }
    }

    func limpar() {
        falas = []
        dicas = []
    }
}

/// Janela flutuante da reunião ao vivo: transcrição em cima, assistente embaixo.
///
/// É **móvel e redimensionável** de propósito. Num Mac com dois monitores, arrastar
/// para a tela que não está sendo compartilhada é a única forma confiável de mantê-la
/// fora da chamada — o macOS não permite mais esconder janela de captura de tela.
@MainActor
final class JanelaAoVivo {
    static let shared = JanelaAoVivo()

    let estado = EstadoAoVivo()
    private var janela: NSWindow?
    private let chaveDePosicao = "quadroAoVivoFrame"

    private init() {}

    var estaVisivel: Bool { janela?.isVisible ?? false }

    func mostrar() {
        let j = janela ?? criar()
        j.orderFrontRegardless()
    }

    func esconder() {
        guardarPosicao()
        janela?.orderOut(nil)
    }

    func alternar() {
        estaVisivel ? esconder() : mostrar()
    }

    private func criar() -> NSWindow {
        let tamanhoPadrao = NSRect(x: 0, y: 0, width: 380, height: 620)
        let j = PainelAoVivo(contentRect: tamanhoPadrao,
                             styleMask: [.titled, .closable, .resizable, .fullSizeContentView,
                                         .nonactivatingPanel],
                             backing: .buffered, defer: false)
        j.title = "Reunião ao vivo"
        j.titlebarAppearsTransparent = true
        j.titleVisibility = .hidden
        j.isMovableByWindowBackground = true      // arrasta pelo corpo, não só pela barra
        j.level = .floating
        j.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        j.hidesOnDeactivate = false
        j.isReleasedWhenClosed = false
        j.contentView = NSHostingView(rootView: VistaAoVivo(estado: estado))

        // Volta para onde o usuário deixou; na primeira vez, encosta à direita.
        if let salvo = UserDefaults.standard.string(forKey: chaveDePosicao) {
            j.setFrame(NSRectFromString(salvo), display: false)
        } else if let tela = NSScreen.main {
            let v = tela.visibleFrame
            j.setFrame(NSRect(x: v.maxX - tamanhoPadrao.width - 20,
                              y: v.midY - tamanhoPadrao.height / 2,
                              width: tamanhoPadrao.width,
                              height: tamanhoPadrao.height), display: false)
        }
        janela = j
        return j
    }

    private func guardarPosicao() {
        guard let janela else { return }
        UserDefaults.standard.set(NSStringFromRect(janela.frame), forKey: chaveDePosicao)
    }
}

/// Painel que não rouba o foco do teclado — você continua digitando na reunião.
private final class PainelAoVivo: NSPanel {
    override var canBecomeKey: Bool { true }   // precisa, para rolar e clicar
    override var canBecomeMain: Bool { false }
}

// MARK: - Interface

private struct VistaAoVivo: View {
    @ObservedObject var estado: EstadoAoVivo

    var body: some View {
        VStack(spacing: 0) {
            barra
            Divider()

            // Metade de cima: o que está sendo falado, subindo.
            ScrollViewReader { leitor in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if estado.falas.isEmpty {
                            Text("Assim que alguém falar, o texto aparece aqui.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .padding(.top, 20)
                        }
                        ForEach(estado.falas) { fala in
                            BlocoDeFala(fala: fala).id(fala.id)
                        }
                    }
                    .padding(12)
                }
                .onChange(of: estado.falas.count) { _, _ in
                    if let ultima = estado.falas.last {
                        withAnimation(.easeOut(duration: 0.2)) {
                            leitor.scrollTo(ultima.id, anchor: .bottom)
                        }
                    }
                }
            }

            Divider()

            // Metade de baixo: o que a IA está entendendo da conversa.
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles").font(.system(size: 10))
                    Text("ASSISTENTE").font(.system(size: 9, weight: .semibold)).tracking(0.6)
                    if estado.pensando {
                        ProgressView().controlSize(.small).scaleEffect(0.6)
                    }
                    Spacer()
                    Toggle("", isOn: $estado.assistenteLigado)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .labelsHidden()
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                ScrollViewReader { leitor in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            if estado.dicas.isEmpty {
                                Text(estado.assistenteLigado
                                     ? "Quando perguntarem algo a você, a sugestão aparece aqui."
                                     : "Assistente desligado.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(estado.dicas) { dica in
                                BlocoDeSugestao(dica: dica).id(dica.id)
                            }
                        }
                        .padding(12)
                    }
                    .onChange(of: estado.dicas.count) { _, _ in
                        if let ultima = estado.dicas.last {
                            withAnimation { leitor.scrollTo(ultima.id, anchor: .bottom) }
                        }
                    }
                }
            }
            .frame(minHeight: 300)
        }
        .frame(minWidth: 320, minHeight: 400)
    }

    private var barra: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.green)
            Text("Reunião ao vivo").font(.system(size: 12, weight: .semibold))
            Spacer()
            Text("\(estado.falas.count) trechos")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .contentShape(Rectangle())   // a barra inteira serve para arrastar a janela
    }
}

/// Pergunta e resposta lado a lado, no formato que se lê de relance.
private struct BlocoDeSugestao: View {
    let dica: EstadoAoVivo.Dica

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // O que perguntaram, em citação — curto, só para localizar o assunto.
            VStack(alignment: .leading, spacing: 4) {
                Text("ELES DISSERAM")
                    .font(.system(size: 8, weight: .semibold))
                    .tracking(0.7)
                    .foregroundStyle(.secondary)
                Text("“\(dica.pergunta)”")
                    .font(.system(size: 11))
                    .italic()
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)

            Divider().opacity(0.4)

            // A resposta, em destaque: é o que você vai falar.
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Circle().fill(Color.accentColor).frame(width: 5, height: 5)
                    Text("DIGA ISSO")
                        .font(.system(size: 8, weight: .bold))
                        .tracking(0.7)
                        .foregroundStyle(Color.accentColor)
                    if dica.emAndamento {
                        ProgressView().controlSize(.small).scaleEffect(0.45)
                    }
                    Spacer()
                    Text(dica.quando, style: .time)
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
                if dica.semBase {
                    Text("sem material de apoio sobre isso")
                        .font(.system(size: 13))
                        .italic()
                        .foregroundStyle(.secondary)
                } else {
                    Text(dica.texto)
                        .font(.system(size: 13, weight: .medium))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.10))
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor.opacity(0.25), lineWidth: 1))
    }
}

private struct BlocoDeFala: View {
    let fala: TranscricaoAoVivo.Fala

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Circle()
                    .fill(fala.quem == .outros ? Color.blue : Color.green)
                    .frame(width: 5, height: 5)
                Text(fala.quem.rotulo)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(fala.quando, style: .time)
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
            Text(fala.texto)
                .font(.system(size: 12))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
