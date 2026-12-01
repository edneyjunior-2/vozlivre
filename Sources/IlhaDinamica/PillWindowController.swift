import AppKit
import SwiftUI
import Combine

/// NSPanel sem borda que nunca vira "key window" — clicar nela não tira o foco do
/// app que o usuário está usando, igual ao Dynamic Island de verdade.
final class PillPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Mantém a janela flutuante sempre no topo-centro da tela principal, com o tamanho
/// sempre batendo com o conteúdo visível (colapsada/expandida/notificação) — assim não
/// precisa lidar com clique-através de área transparente ao redor da pílula.
@MainActor
final class PillWindowController: NSWindowController {
    private var cancelaveis = Set<AnyCancellable>()

    convenience init() {
        let tamanhoInicial = NSRect(x: 0, y: 0, width: 130, height: 30)
        let panel = PillPanel(contentRect: tamanhoInicial,
                              styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered,
                              defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // .popUpMenu fica acima de apps de chamada (Zoom etc.), inclusive quando eles
        // estão em tela cheia — .statusBar sozinho não garante isso.
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovableByWindowBackground = false

        let raiz = PillView()
            .environmentObject(AppSettings.shared)
            .environmentObject(PillState.shared)
            .environmentObject(MediaController.shared)
            .environmentObject(SystemStatsController.shared)
        let hosting = NSHostingView(rootView: raiz)
        panel.contentView = hosting

        self.init(window: panel)
        posicionar(largura: tamanhoInicial.width, altura: tamanhoInicial.height)
        observarMudancasDeTamanho()
    }

    func mostrar() {
        window?.orderFrontRegardless()
    }

    private func observarMudancasDeTamanho() {
        PillState.shared.$expandida
            .combineLatest(PillState.shared.$notificacaoAtual, MediaController.shared.$titulo)
            .sink { [weak self] expandida, notificacao, titulo in
                self?.ajustarTamanho(expandida: expandida, temNotificacao: notificacao != nil, temMidia: !titulo.isEmpty)
            }
            .store(in: &cancelaveis)
    }

    private func ajustarTamanho(expandida: Bool, temNotificacao: Bool, temMidia: Bool) {
        let largura: CGFloat
        let altura: CGFloat
        if temNotificacao {
            largura = 260; altura = 44
        } else if expandida {
            largura = 300; altura = temMidia ? 130 : 100
        } else {
            largura = 130; altura = 30
        }
        posicionar(largura: largura, altura: altura)
    }

    /// Redimensiona SEM animação de janela — animar o frame da NSWindow enquanto o
    /// SwiftUI dentro dela depende de `onHover` cria um loop instável: a área de
    /// rastreamento do mouse é recalculada a cada quadro do redimensionamento, o que
    /// gera entra/sai de hover repetidamente ("tremendo"). O SwiftUI ainda anima o
    /// conteúdo interno suavemente; só a janela em si pula direto pro tamanho final.
    private func posicionar(largura: CGFloat, altura: CGFloat) {
        guard let window, let tela = NSScreen.main else { return }
        let telaFrame = tela.frame
        let x = telaFrame.midX - largura / 2
        let y = telaFrame.maxY - altura - 8
        let novoFrame = NSRect(x: x, y: y, width: largura, height: altura)
        window.setFrame(novoFrame, display: true)
    }
}
